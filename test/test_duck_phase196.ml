(* Phase 196: batch existence / row-hash read ops
   [row_exists_many] / [lookup_many] /
   [list_key_hashes] for definition-graph style sync
   (bear):万级 key existence and hash checks in one
   frame instead of per-key [row_get] round trips or
   a whole-table [row_list].  Protocol shape:
   [row_exists_many table nkeys col... ntuples
   (cell... per tuple)] -> [ntuples; "0"/"1"...];
   [lookup_many ...same args] -> [ntuples; per tuple
   "0" | "1" hash]; [list_key_hashes table nkeys
   col... [offset limit]] -> [total; returned; nkeys;
   per row keycells... hash] in row order.  Row hash
   is the MD5 hex of the length-prefixed canonical
   cell fields (N / I<decimal> / T<text>) in column
   order (see Duck_lookup).  Absent keys never
   fabricate a row/hash; request order and duplicates
   are preserved; unknown table / column keep the
   existing classified [other] messages verbatim;
   zero key columns, bad cells, truncated frames and
   over-cap tuple/page counts are refused [other].
   All three are read ops (shared lock), batchable,
   usable inside a transaction.  Synthetic data only. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck196-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_for pred =
  let rec go n =
    if pred () then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let start_server db sock max_clients =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_for (fun () -> Sys.file_exists sock));
  result

let kind_of = function
  | Ok _ -> "ok"
  | Error (e : Duck_db.classified_error) ->
      Duck_db.error_kind_to_string e.kind

let message_of = function
  | Ok _ -> ""
  | Error (e : Duck_db.classified_error) -> e.message

let frame_bytes payload =
  String.length
    (Duck_serve.encode_frame ("1" :: "ok" :: payload))

let is_hash s =
  String.length s = 32
  && String.for_all
       (fun ch ->
         (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))
       s

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  let db_path = Filename.concat dir "store.db" in
  let duck_file =
    match Duck_backend.file_of db_path with
    | Some f -> f
    | None -> failwith "duck file"
  in
  let seed = Duck_db.open_db () in
  let must = function
    | Ok () -> ()
    | Error e -> failwith e.Duck_db.message
  in
  must (Duck_db.create_table_classified seed "t" [ "id"; "name"; "n" ]);
  must
    (Duck_db.insert_classified seed "t"
       [ Duck_db.Text "a"; Duck_db.Text "alpha"; Duck_db.Int 1L ]);
  must
    (Duck_db.insert_classified seed "t"
       [ Duck_db.Text "b"; Duck_db.Text "beta"; Duck_db.Null ]);
  must
    (Duck_db.insert_classified seed "t"
       [ Duck_db.Text "a"; Duck_db.Text "alpha2"; Duck_db.Int 2L ]);
  must (Duck_db.create_table_classified seed "pair" [ "x"; "y"; "v" ]);
  must
    (Duck_db.insert_classified seed "pair"
       [ Duck_db.Text "s1"; Duck_db.Text "k1"; Duck_db.Text "v1" ]);
  must
    (Duck_db.insert_classified seed "pair"
       [ Duck_db.Text "s1"; Duck_db.Text "k2"; Duck_db.Text "v2" ]);
  must
    (Duck_db.create_table_classified seed "big" [ "id"; "payload"; "n" ]);
  let payload64 = String.make 64 'p' in
  for i = 0 to 9999 do
    must
      (Duck_db.insert_classified seed "big"
         [ Duck_db.Text (Printf.sprintf "id-%05d" i);
           Duck_db.Text payload64; Duck_db.Int (Int64.of_int i) ])
  done;
  must (Duck_db.save_classified seed duck_file);
  let sock = Filename.concat dir "serve.sock" in
  let _server = start_server duck_file sock 64 in
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  check "hello" (call "hello" [ "1" ] = Ok [ "duck-daemon/1"; "proto=1" ]);
  (* row_exists_many *)
  check "exists_many order + missing + duplicate"
    (call "row_exists_many"
       [ "t"; "1"; "id"; "4"; "Tb"; "Tzzz"; "Ta"; "Tb" ]
     = Ok [ "4"; "1"; "0"; "1"; "1" ]);
  check "exists_many composite tuples"
    (call "row_exists_many"
       [ "pair"; "2"; "x"; "y"; "3"; "Ts1"; "Tk1"; "Ts1"; "Tk9";
         "Ts2"; "Tk1" ]
     = Ok [ "3"; "1"; "0"; "0" ]);
  check "exists_many zero tuples"
    (call "row_exists_many" [ "t"; "1"; "id"; "0" ] = Ok [ "0" ]);
  check "exists_many unknown table other + message"
    (kind_of (call "row_exists_many" [ "nope"; "1"; "id"; "1"; "Ta" ])
     = "other"
    && message_of
         (call "row_exists_many" [ "nope"; "1"; "id"; "1"; "Ta" ])
       = "no such table: nope");
  check "exists_many unknown column other + message"
    (message_of
       (call "row_exists_many" [ "t"; "1"; "nope"; "1"; "Ta" ])
     = "no such column: nope");
  check "exists_many zero keys refused"
    (kind_of (call "row_exists_many" [ "t"; "0"; "0" ]) = "other");
  check "exists_many bad cell refused"
    (kind_of (call "row_exists_many" [ "t"; "1"; "id"; "1"; "X9" ])
     = "other");
  check "exists_many truncated tuples refused"
    (kind_of (call "row_exists_many" [ "t"; "1"; "id"; "2"; "Ta" ])
     = "other");
  check "exists_many bad ntuples refused"
    (kind_of (call "row_exists_many" [ "t"; "1"; "id"; "x" ])
     = "other");
  (* lookup_many *)
  let lookup_t =
    call "lookup_many"
      [ "t"; "1"; "id"; "4"; "Tb"; "Tzzz"; "Ta"; "Tb" ]
  in
  check "lookup_many order + missing absent + duplicate same hash"
    (match lookup_t with
     | Ok [ "4"; "1"; hb; "0"; "1"; ha; "1"; hb2 ] ->
         is_hash ha && is_hash hb && hb = hb2 && ha <> hb
     | _ -> false);
  let hash_a =
    match lookup_t with
    | Ok [ "4"; "1"; _; "0"; "1"; ha; "1"; _ ] -> ha
    | _ -> ""
  in
  let hash_b =
    match lookup_t with
    | Ok [ "4"; "1"; hb; "0"; "1"; _; "1"; _ ] -> hb
    | _ -> ""
  in
  check "lookup_many composite tuples"
    (match
       call "lookup_many"
         [ "pair"; "2"; "x"; "y"; "2"; "Ts1"; "Tk2"; "Ts1"; "Tk9" ]
     with
     | Ok [ "2"; "1"; h; "0" ] -> is_hash h
     | _ -> false);
  check "lookup_many zero tuples"
    (call "lookup_many" [ "t"; "1"; "id"; "0" ] = Ok [ "0" ]);
  check "lookup_many unknown table other + message"
    (message_of (call "lookup_many" [ "nope"; "1"; "id"; "1"; "Ta" ])
     = "no such table: nope");
  check "lookup_many unknown column other + message"
    (message_of (call "lookup_many" [ "t"; "1"; "nope"; "1"; "Ta" ])
     = "no such column: nope");
  check "lookup_many zero keys refused"
    (kind_of (call "lookup_many" [ "t"; "0"; "0" ]) = "other");
  check "lookup_many bad cell refused"
    (kind_of (call "lookup_many" [ "t"; "1"; "id"; "1"; "X9" ])
     = "other");
  check "lookup_many truncated tuples refused"
    (kind_of (call "lookup_many" [ "t"; "1"; "id"; "2"; "Ta" ])
     = "other");
  (* list_key_hashes *)
  check "list_key_hashes whole table row order, dup keys kept"
    (match call "list_key_hashes" [ "t"; "1"; "id" ] with
     | Ok [ "3"; "3"; "1"; "Ta"; h1; "Tb"; h2; "Ta"; h3 ] ->
         h1 = hash_a && h2 = hash_b && is_hash h3 && h3 <> h1
     | _ -> false);
  check "list_key_hashes composite keys"
    (match call "list_key_hashes" [ "pair"; "2"; "x"; "y" ] with
     | Ok [ "2"; "2"; "2"; "Ts1"; "Tk1"; h1; "Ts1"; "Tk2"; h2 ] ->
         is_hash h1 && is_hash h2 && h1 <> h2
     | _ -> false);
  check "list_key_hashes page offset/limit"
    (match
       call "list_key_hashes" [ "t"; "1"; "id"; "1"; "1" ]
     with
     | Ok [ "3"; "1"; "1"; "Tb"; h ] -> h = hash_b
     | _ -> false);
  check "list_key_hashes offset beyond end empty page, total kept"
    (call "list_key_hashes" [ "t"; "1"; "id"; "99"; "10" ]
     = Ok [ "3"; "0"; "1" ]);
  check "list_key_hashes zero limit refused"
    (kind_of (call "list_key_hashes" [ "t"; "1"; "id"; "0"; "0" ])
     = "other");
  check "list_key_hashes negative offset refused"
    (kind_of (call "list_key_hashes" [ "t"; "1"; "id"; "-1"; "1" ])
     = "other");
  check "list_key_hashes over-cap limit refused"
    (kind_of
       (call "list_key_hashes" [ "t"; "1"; "id"; "0"; "100001" ])
     = "other");
  check "list_key_hashes unknown table other + message"
    (message_of (call "list_key_hashes" [ "nope"; "1"; "id" ])
     = "no such table: nope");
  check "list_key_hashes unknown column other + message"
    (message_of (call "list_key_hashes" [ "t"; "1"; "nope" ])
     = "no such column: nope");
  check "list_key_hashes zero keys refused"
    (kind_of (call "list_key_hashes" [ "t"; "0" ]) = "other");
  check "list_key_hashes truncated page args refused"
    (kind_of (call "list_key_hashes" [ "t"; "1"; "id"; "0" ])
     = "other");
  (* over-cap tuple count refused (100001 > cap) *)
  let over_cap =
    "t" :: "1" :: "id" :: "100001"
    :: List.init 100001 (fun _ -> "Ta")
  in
  check "lookup_many over-cap tuples refused"
    (kind_of (call "lookup_many" over_cap) = "other");
  check "exists_many over-cap tuples refused"
    (kind_of (call "row_exists_many" over_cap) = "other");
  (* batchable alongside a write *)
  check "batch exists + lookup + list + row_put"
    (match
       call "batch"
         [ "4"; "row_exists_many"; "6"; "t"; "1"; "id"; "2"; "Ta";
           "Tzz"; "lookup_many"; "5"; "t"; "1"; "id"; "1"; "Tb";
           "list_key_hashes"; "3"; "t"; "1"; "id"; "row_put"; "4";
           "t"; "Tc"; "Tgamma"; "I3" ]
     with
     | Ok
         [ "4"; "3"; "2"; "1"; "0"; "3"; "1"; "1"; h; "9"; "3";
           "3"; "1"; "Ta"; _; "Tb"; _; "Ta"; _; "0" ] ->
         h = hash_b
     | _ -> false);
  check "lookup_many sees batch-written row"
    (match call "lookup_many" [ "t"; "1"; "id"; "1"; "Tc" ] with
     | Ok [ "1"; "1"; h ] -> is_hash h
     | _ -> false);
  (* inside a daemon transaction: read-your-writes, rollback *)
  check "txn begin" (call "begin" [ "immediate" ] = Ok []);
  check "txn row_put" (call "row_put" [ "t"; "Td"; "Tdelta"; "I4" ] = Ok []);
  check "exists/lookup/list inside txn see uncommitted"
    (call "row_exists_many" [ "t"; "1"; "id"; "1"; "Td" ]
     = Ok [ "1"; "1" ]
    && (match call "lookup_many" [ "t"; "1"; "id"; "1"; "Td" ] with
        | Ok [ "1"; "1"; h ] -> is_hash h
        | _ -> false)
    && (match call "list_key_hashes" [ "t"; "1"; "id" ] with
        | Ok ("5" :: "5" :: _) -> true
        | _ -> false));
  check "txn rollback" (call "rollback" [] = Ok []);
  check "lookup absent after rollback"
    (call "lookup_many" [ "t"; "1"; "id"; "1"; "Td" ] = Ok [ "1"; "0" ]);
  (* hash changes when the row changes *)
  check "row_replace changes hash"
    (call "row_replace" [ "t"; "1"; "id"; "Tb"; "Tbeta2"; "I9" ]
     = Ok []
    && (match call "lookup_many" [ "t"; "1"; "id"; "1"; "Tb" ] with
        | Ok [ "1"; "1"; h ] -> is_hash h && h <> hash_b
        | _ -> false));
  (* ---- 万级实测: 10000-row table ---- *)
  let keys10k =
    List.init 10000 (fun i -> Printf.sprintf "Tid-%05d" i)
  in
  let timeit reps f =
    let t0 = Unix.gettimeofday () in
    let last = ref None in
    for _ = 1 to reps do
      last := Some (f ())
    done;
    let dt = Unix.gettimeofday () -. t0 in
    (dt /. float_of_int reps *. 1000.0, !last)
  in
  let list_ms, list_res = timeit 5 (fun () -> call "row_list" [ "big" ]) in
  let exists_ms, exists_res =
    timeit 20 (fun () ->
        call "row_exists_many"
          ("big" :: "1" :: "id" :: "10000" :: keys10k))
  in
  let lookup_ms, lookup_res =
    timeit 20 (fun () ->
        call "lookup_many" ("big" :: "1" :: "id" :: "10000" :: keys10k))
  in
  let lkh_ms, lkh_res =
    timeit 20 (fun () -> call "list_key_hashes" [ "big"; "1"; "id" ])
  in
  (* per-key row_get round trips, all 10000 keys once *)
  let t0 = Unix.gettimeofday () in
  let get_bytes_total = ref 0 in
  let get_hits = ref 0 in
  List.iter
    (fun k ->
      match call "row_get" [ "big"; "1"; "id"; k ] with
      | Ok ("1" :: _ as payload) ->
          incr get_hits;
          get_bytes_total := !get_bytes_total + frame_bytes payload
      | _ -> ())
    keys10k;
  let get_total_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  let bytes_of = function
    | Some (Ok payload) -> frame_bytes payload
    | _ -> -1
  in
  let list_bytes = bytes_of list_res in
  let exists_bytes = bytes_of exists_res in
  let lookup_bytes = bytes_of lookup_res in
  let lkh_bytes = bytes_of lkh_res in
  Printf.printf
    "phase196 measure big=10000 rows: row_list %d bytes %.3f ms/call; \
     row_get x10000 %d bytes %.1f ms total; row_exists_many(10000) %d \
     bytes %.3f ms/call; lookup_many(10000) %d bytes %.3f ms/call; \
     list_key_hashes %d bytes %.3f ms/call\n%!"
    list_bytes list_ms !get_bytes_total get_total_ms exists_bytes
    exists_ms lookup_bytes lookup_ms lkh_bytes lkh_ms;
  check "measure row_list whole table"
    (match list_res with
     | Some (Ok ("10000" :: "3" :: _)) -> true
     | _ -> false);
  check "measure exists_many 10000 all present"
    (match exists_res with
     | Some (Ok ("10000" :: flags)) ->
         List.length flags = 10000
         && List.for_all (fun f -> f = "1") flags
     | _ -> false);
  check "measure lookup_many 10000 hashes"
    (match lookup_res with
     | Some (Ok ("10000" :: rest)) -> List.length rest = 20000
     | _ -> false);
  check "measure list_key_hashes 10000 entries"
    (match lkh_res with
     | Some (Ok ("10000" :: "10000" :: "1" :: rest)) ->
         List.length rest = 20000
     | _ -> false);
  check "measure per-key row_get 10000 hits" (!get_hits = 10000);
  check "exists_many frame < 1/10 of row_list frame"
    (exists_bytes > 0 && exists_bytes * 10 < list_bytes);
  check "exists_many frame < 1/10 of summed row_get frames"
    (exists_bytes > 0 && exists_bytes * 10 < !get_bytes_total);
  check "lookup_many frame < row_list frame"
    (lookup_bytes > 0 && lookup_bytes < list_bytes);
  check "list_key_hashes frame < row_list frame"
    (lkh_bytes > 0 && lkh_bytes < list_bytes);
  check "close" (call "close" [] = Ok []);
  Duck_serve.close_client c;
  (* ---- hash known vector: MD5 hex of length-prefixed
     canonical cell fields, built independently here ---- *)
  let canon fields =
    let buf = Buffer.create 64 in
    List.iter
      (fun f ->
        let len = String.length f in
        Buffer.add_char buf (Char.chr ((len lsr 24) land 0xff));
        Buffer.add_char buf (Char.chr ((len lsr 16) land 0xff));
        Buffer.add_char buf (Char.chr ((len lsr 8) land 0xff));
        Buffer.add_char buf (Char.chr (len land 0xff));
        Buffer.add_string buf f)
      fields;
    Digest.to_hex (Digest.string (Buffer.contents buf))
  in
  check "row_hash known vector (text/int/null cells)"
    (Duck_lookup.row_hash
       [ Duck_db.Text "a"; Duck_db.Text "alpha"; Duck_db.Int 1L ]
     = canon [ "Ta"; "Talpha"; "I1" ]
    && Duck_lookup.row_hash
         [ Duck_db.Text "b"; Duck_db.Text "beta"; Duck_db.Null ]
       = canon [ "Tb"; "Tbeta"; "N" ]
    && Duck_lookup.row_hash
         [ Duck_db.Text "a"; Duck_db.Text "alpha"; Duck_db.Int 1L ]
       = hash_a);
  check "row_hash cell-boundary unambiguous"
    (Duck_lookup.row_hash [ Duck_db.Text "ab"; Duck_db.Text "c" ]
     <> Duck_lookup.row_hash [ Duck_db.Text "a"; Duck_db.Text "bc" ]
    && Duck_lookup.row_hash [ Duck_db.Int 1L ]
       <> Duck_lookup.row_hash [ Duck_db.Text "1" ]
    && Duck_lookup.row_hash [ Duck_db.Null ]
       <> Duck_lookup.row_hash [ Duck_db.Text "" ]);

  (* ---- client helpers + embedded twin ---- *)
  let dir2 = tmpdir "fam" in
  let store_path = Filename.concat dir2 "opencode.db" in
  let fam_duck = store_path ^ ".duck" in
  let fam_sock = Filename.concat dir2 "fam.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store196"
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws196"; ws_provider = "local";
      ws_binding = None; ws_created_at = 100L;
      ws_last_used_at = 100L };
  let _srv2 = start_server fam_duck fam_sock 64 in
  let call = Duck_client.call store_path fam_sock in
  let ws_tuples =
    [ [ Duck_db.Text "ws196" ]; [ Duck_db.Text "nope" ];
      [ Duck_db.Text "ws196" ] ]
  in
  check "client exists_many order/absent/duplicate (indexed table)"
    (Duck_client.exists_many call "workspace"
       Duck_db.workspace_columns [ "id" ] ws_tuples
     = Ok [ true; false; true ]);
  let daemon_hashes =
    Duck_client.lookup_many call "workspace"
      Duck_db.workspace_columns [ "id" ] ws_tuples
  in
  check "client lookup_many hash/absent/duplicate"
    (match daemon_hashes with
     | Ok [ Some h1; None; Some h2 ] -> is_hash h1 && h1 = h2
     | _ -> false);
  check "client list_key_hashes whole + page"
    (match
       ( Duck_client.list_key_hashes call "workspace"
           Duck_db.workspace_columns [ "id" ] (),
         Duck_client.list_key_hashes call "workspace"
           Duck_db.workspace_columns [ "id" ] ~offset:1 ~limit:10
           () )
     with
     | Ok (1, [ ([ Duck_db.Text "ws196" ], h) ]), Ok (1, []) ->
         (match daemon_hashes with
          | Ok [ Some h1; None; Some _ ] -> h = h1
          | _ -> false)
     | _ -> false);
  check "client missing table creates then all-absent/total 0"
    (Duck_client.exists_many call "fresh196" [ "id"; "v" ] [ "id" ]
       [ [ Duck_db.Text "x" ] ]
     = Ok [ false ]
    && Duck_client.lookup_many call "fresh196" [ "id"; "v" ] [ "id" ]
         [ [ Duck_db.Text "x" ] ]
       = Ok [ None ]
    && Duck_client.list_key_hashes call "fresh196" [ "id"; "v" ]
         [ "id" ] ()
       = Ok (0, []));
  check "client unknown column classified other, no creation"
    (match
       Duck_client.lookup_many call "workspace"
         Duck_db.workspace_columns [ "nope" ] ws_tuples
     with
     | Error e ->
         e.Duck_db.kind = Duck_db.Other_error
         && e.message = "no such column: nope"
     | Ok _ -> false);
  (* embedded twin on the same file, off mode *)
  let embedded =
    match Duck_db.load_classified fam_duck with
    | Ok db -> db
    | Error e -> failwith e.Duck_db.message
  in
  check "embedded exists/lookup/list = daemon results"
    (Duck_client.exists_many_embedded embedded "workspace"
       Duck_db.workspace_columns [ "id" ] ws_tuples
     = Ok [ true; false; true ]
    && Duck_client.lookup_many_embedded embedded "workspace"
         Duck_db.workspace_columns [ "id" ] ws_tuples
       = daemon_hashes
    && Duck_client.list_key_hashes_embedded embedded "workspace"
         Duck_db.workspace_columns [ "id" ] ()
       = Duck_client.list_key_hashes call "workspace"
           Duck_db.workspace_columns [ "id" ] ());
  check "embedded missing table creates then all-absent"
    (Duck_client.lookup_many_embedded embedded "fresh196e"
       [ "id"; "v" ] [ "id" ] [ [ Duck_db.Text "x" ] ]
     = Ok [ None ]
    && Duck_client.list_key_hashes_embedded embedded "fresh196e"
         [ "id"; "v" ] [ "id" ] ()
       = Ok (0, []));
  check "embedded unknown column other + message"
    (match
       Duck_client.exists_many_embedded embedded "workspace"
         Duck_db.workspace_columns [ "nope" ] ws_tuples
     with
     | Error e -> e.Duck_db.message = "no such column: nope"
     | Ok _ -> false);
  Printf.printf "phase196 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

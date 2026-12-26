(* Phase 224: memory seventh cut -- arena incremental
   flush to journal refs, first-checkpoint lazy append
   (no whole-table materialisation), batch row_put
   zero-intermediate packed insert, large batch frame
   spooling, and the lease JSON hand parser that lets
   the standalone duck binary drop the Json module.
   These fixtures pin the semantics that must not move:
   packed-insert eligibility/fallback and error order,
   overlay order across flush/keyed-replace/savepoint/
   checkpoint, large-batch atomicity through the spool,
   and lease JSONC equivalence (comments, trailing
   commas, duplicate keys, escapes, BOM, invalid
   shapes).  Synthetic data only. *)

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

let msg_of = function
  | Ok _ -> "ok"
  | Error (e : D.classified_error) -> e.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck224-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_socket sock =
  let rec go n =
    if Sys.file_exists sock then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.05;
      go (n - 1)
    end
  in
  go 100

let body = String.make 190 'x'
let key i = Printf.sprintf "k%08d" i

(* write one (id text, body text, n int) row's encoded
   cells, the zero-intermediate caller shape *)
let write_row id b n dst pos =
  let p = ref pos in
  let text s =
    Bytes.set dst !p '\002';
    Bytes.set_int32_be dst (!p + 1) (Int32.of_int (String.length s));
    Bytes.blit_string s 0 dst (!p + 5) (String.length s);
    p := !p + 5 + String.length s
  in
  text id;
  text b;
  Bytes.set dst !p '\001';
  Bytes.set_int64_be dst (!p + 1) (Int64.of_int n)

let row_cell_len id b =
  5 + String.length id + 5 + String.length b + 9

let row_journal_bytes id b =
  String.length id + 8 + String.length b + 8 + 9

let insert_packed db table i =
  D.insert_packed_classified db table ~n_cells:3
    ~cell_len:(row_cell_len (key i) body)
    ~journal_bytes:(row_journal_bytes (key i) body)
    ~over_bound:false ~write:(write_row (key i) body i)

let ids_of db table =
  diec
    (D.fold_rows_classified db table [] (fun acc row ->
         match row with
         | D.Text id :: _ -> id :: acc
         | _ -> acc))
  |> List.rev

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  (* ---- packed insert eligibility and error order ---- *)
  let path = Filename.concat dir "packed.duck" in
  let seed = D.open_db () in
  must (D.save_classified seed path);
  let db = diec (D.load_classified path) in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  check "packed insert eligible on fresh lazy table"
    (insert_packed db "t" 0 = Ok D.Packed_inserted);
  check "packed insert unknown table"
    (msg_of (insert_packed db "nope" 1) = "no such table: nope");
  check "packed insert column count"
    (msg_of
       (D.insert_packed_classified db "t" ~n_cells:2
          ~cell_len:0 ~journal_bytes:0 ~over_bound:false
          ~write:(fun _ _ -> ()))
     = "column count mismatch");
  check "packed insert cell over bound"
    (msg_of
       (D.insert_packed_classified db "t" ~n_cells:3
          ~cell_len:0 ~journal_bytes:0 ~over_bound:true
          ~write:(fun _ _ -> ()))
     = "cell over 16777216 bytes");
  check "packed errors wrote nothing"
    (D.table_row_count db "t" = 1);
  (* FK child table falls back (session_v2.project_id) *)
  must
    (D.create_table_classified db "session_v2"
       [ "id"; "project_id"; "n" ]);
  check "packed insert FK child falls back"
    (D.insert_packed_classified db "session_v2" ~n_cells:3
       ~cell_len:(row_cell_len (key 1) body)
       ~journal_bytes:(row_journal_bytes (key 1) body)
       ~over_bound:false ~write:(write_row (key 1) body 1)
     = Ok D.Packed_fallback);
  (* live (materialised) table falls back *)
  let live = D.open_db () in
  must (D.create_table_classified live "t" [ "id"; "body"; "n" ]);
  must
    (D.insert_classified live "t"
       [ D.Text (key 0); D.Text body; D.Int 0L ]);
  must
    (D.save_classified live (Filename.concat dir "live.duck"));
  check "packed insert live table falls back"
    (insert_packed live "t" 1 = Ok D.Packed_fallback);
  (* ---- arena flush to journal refs across saves ---- *)
  for i = 1 to 2999 do
    match insert_packed db "t" i with
    | Ok D.Packed_inserted -> ()
    | _ -> failwith "packed insert refused"
  done;
  must (D.save_classified db path);
  check "flushed refs fold in insertion order"
    (ids_of db "t" = List.init 3000 key);
  check "flushed ref point lookup"
    (diec (D.lookup_by_classified db "t" "id" (D.Text (key 2500)))
     = [ [ D.Text (key 2500); D.Text body; D.Int 2500L ] ]);
  (* keyed update of a flushed ref row, then more
     inserts: the replacement stays packed ahead of the
     new rows, so the next flush converts nothing past
     it and order must not move *)
  (match D.create_index db "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let updated =
    diec
      (D.update_by_key_classified db "t" "id" (D.Text (key 10))
         (fun _ -> [ D.Text (key 10); D.Text "replaced"; D.Int 10L ]))
  in
  check "keyed update of flushed ref" (updated = 1);
  check "cached index makes packed insert fall back"
    (insert_packed db "t" 3000 = Ok D.Packed_fallback);
  for i = 3000 to 3099 do
    must
      (D.insert_classified db "t"
         [ D.Text (key i); D.Text body; D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db path);
  check "order preserved past keyed replacement"
    (ids_of db "t" = List.init 3100 key);
  check "replacement body survives flush"
    (match
       diec (D.lookup_by_classified db "t" "id" (D.Text (key 10)))
     with
     | [ [ _; D.Text "replaced"; _ ] ] -> true
     | _ -> false);
  (* savepoint rollback after flush *)
  must (D.savepoint_classified db "sp");
  must
    (D.insert_classified db "t"
       [ D.Text (key 9999); D.Text body; D.Int 9999L ]);
  must (D.rollback_to_classified db "sp");
  must (D.release_classified db "sp");
  check "savepoint rollback drops packed row"
    (D.table_row_count db "t" = 3100
     && diec (D.lookup_by_classified db "t" "id" (D.Text (key 9999)))
        = []);
  (* checkpoint folds refs; reads keep working, inserts
     keep packing, second checkpoint too *)
  check "checkpoint evict runs"
    (diec
       (D.checkpoint_evict_classified db path
          ~threshold_bytes:0));
  check "rows survive checkpoint" (ids_of db "t" = List.init 3100 key);
  for i = 3100 to 6199 do
    match insert_packed db "t" i with
    | Ok D.Packed_inserted -> ()
    | _ -> failwith "packed insert after checkpoint refused"
  done;
  must (D.save_classified db path);
  check "second checkpoint runs"
    (diec
       (D.checkpoint_evict_classified db path
          ~threshold_bytes:0));
  check "rows survive second checkpoint"
    (ids_of db "t" = List.init 6200 key);
  (* reload: journal/snapshot state identical *)
  let db2 = diec (D.load_classified path) in
  check "reload after checkpoints"
    (ids_of db2 "t" = List.init 6200 key);
  (* keyed delete of a snapshot row after checkpoint *)
  let deleted =
    diec
      (D.delete_by_key_classified db2 "t" "id" (D.Text (key 42)))
  in
  check "keyed delete after checkpoint"
    (deleted = 1 && D.table_row_count db2 "t" = 6199);
  (* ---- daemon: large batch spool + lease JSON ---- *)
  let dpath = Filename.concat dir "daemon.duck" in
  let sock = Filename.concat dir "daemon.sock" in
  let server_result = ref None in
  let server =
    Thread.create
      (fun () ->
        server_result :=
          Some
            (Duck_serve.serve ~db_path:dpath ~socket_path:sock
               ~busy_timeout_ms:0 ~max_clients:2 ()))
      ()
  in
  check "daemon socket appears" (wait_socket sock);
  let c = Duck_serve.connect sock in
  ignore (Duck_serve.call c "hello" [ "1" ]);
  ignore
    (Duck_serve.call c "create_table" [ "t"; "id"; "body"; "n" ]);
  let batch ops = Duck_serve.call c "batch" ops in
  let row_put i =
    [ "row_put"; "4"; "t"; "T" ^ key i; "T" ^ body;
      "I" ^ string_of_int i ]
  in
  (* 2000 rows x ~210B frame fields: well past the
     128 KiB spool threshold *)
  let big_batch first count =
    string_of_int count
    :: List.concat_map row_put
         (List.init count (fun k -> first + k))
  in
  check "large spooled batch import"
    (match batch (big_batch 0 2000) with
     | Ok ("2000" :: _) -> true
     | _ -> false);
  let count_rows () =
    match Duck_serve.call c "row_list" [ "t" ] with
    | Ok (n :: _) -> int_of_string n
    | _ -> -1
  in
  check "spooled batch row count" (count_rows () = 2000);
  check "spooled batch point read"
    (match
       Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key 1999 ]
     with
     | Ok [ "1"; "3"; _; _; "I1999" ] -> true
     | _ -> false);
  check "large spooled batch atomic on failure"
    (msg_of
       (batch
          (big_batch 2000 1000
           @ [ "row_put"; "4"; "nope"; "Tk"; "Tb"; "I1" ]
           |> fun ops -> "1001" :: List.tl ops))
     = "no such table: nope"
     && count_rows () = 2000);
  check "large spooled batch bad cell message"
    (msg_of
       (batch
          (big_batch 2000 1000
           @ [ "row_put"; "4"; "t"; "Tk"; "Tb"; "I12x" ]
           |> fun ops -> "1001" :: List.tl ops))
     = "bad int cell: I12x"
     && count_rows () = 2000);
  check "second large spooled batch"
    (match batch (big_batch 2000 2000) with
     | Ok ("2000" :: _) -> count_rows () = 4000
     | _ -> false);
  (* lease JSON equivalence through kv + lease ops *)
  let kv_set k v =
    ignore (Duck_serve.call c "kv_set" [ k; v; "1000" ])
  in
  let lease_get k = Duck_serve.call c "lease_get" [ k ] in
  kv_set "l1" "{\"owner\":\"alice\",\"until\":5000}";
  check "lease plain json" (lease_get "l1" = Ok [ "1"; "alice"; "5000" ]);
  kv_set "l2"
    "/*c*/ { // x\n \"owner\" : \"bob\" , \"until\" : 6000 , }";
  check "lease jsonc comments trailing comma"
    (lease_get "l2" = Ok [ "1"; "bob"; "6000" ]);
  kv_set "l3"
    "{\"owner\":\"first\",\"owner\":\"second\",\"until\":7000}";
  check "lease duplicate key last wins"
    (lease_get "l3" = Ok [ "1"; "second"; "7000" ]);
  kv_set "l4" "{\"own\\u0065r\":\"a\\u0062c\",\"until\":8000}";
  check "lease escaped key and owner"
    (lease_get "l4" = Ok [ "1"; "abc"; "8000" ]);
  kv_set "l5" "\xef\xbb\xbf{\"owner\":\"bom\",\"until\":9000}";
  check "lease bom" (lease_get "l5" = Ok [ "1"; "bom"; "9000" ]);
  kv_set "l6" "{\"owner\":\"x\",\"until\":1.5}";
  check "lease non-integer until invalid"
    (lease_get "l6" = Ok [ "0" ]);
  kv_set "l7" "{\"owner\":\"x\",\"until\":5000} garbage";
  check "lease trailing content invalid"
    (lease_get "l7" = Ok [ "0" ]);
  kv_set "l8" "{\"owner\":42,\"until\":5000}";
  check "lease owner wrong type invalid"
    (lease_get "l8" = Ok [ "0" ]);
  kv_set "l9" "[1,2,{\"owner\":\"x\",\"until\":5000}]";
  check "lease non-object invalid" (lease_get "l9" = Ok [ "0" ]);
  kv_set "l10" "{\"owner\":\"x\",\"until\":5000,\"extra\":[1,{\"a\":true},null]}";
  check "lease extra fields validated and ignored"
    (lease_get "l10" = Ok [ "1"; "x"; "5000" ]);
  kv_set "l11" "{\"owner\":\"x\",\"until\":5000,\"extra\":[1,]}";
  check "lease nested trailing comma ok"
    (lease_get "l11" = Ok [ "1"; "x"; "5000" ]);
  kv_set "l12" "{\"owner\":\"x\",\"until\":01}";
  check "lease bad number invalid" (lease_get "l12" = Ok [ "0" ]);
  (* lease write byte shape with escapes *)
  check "lease acquire special owner"
    (Duck_serve.call c "lease_acquire"
       [ "lw"; "a\"b\\c\nd"; "1000"; "10000" ]
     = Ok [ "1" ]);
  check "lease write bytes"
    (Duck_serve.call c "kv_get" [ "lw" ]
     = Ok [ "1"; "{\"owner\":\"a\\\"b\\\\c\\nd\",\"until\":11000}" ]);
  check "lease written value reads back"
    (lease_get "lw" = Ok [ "1"; "a\"b\\c\nd"; "11000" ]);
  ignore (Duck_serve.call c "close" []);
  Duck_serve.close_client c;
  let c2 = Duck_serve.connect sock in
  ignore (Duck_serve.call c2 "hello" [ "1" ]);
  check "spooled writes persisted"
    (match Duck_serve.call c2 "row_list" [ "t" ] with
     | Ok ("4000" :: _) -> true
     | _ -> false);
  ignore (Duck_serve.call c2 "close" []);
  Duck_serve.close_client c2;
  Thread.join server;
  check "daemon server returns ok" (!server_result = Some (Ok ()));
  Printf.printf "phase224 %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

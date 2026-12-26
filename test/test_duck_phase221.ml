(* Phase 221: memory -- import and point-query net
   residency.  Batch frames execute straight out of
   the payload bytes (row_put cells built from their
   slice, one copy; frame buffer reused per
   connection) and single-key segment scans compare
   the key cell in place without allocating it.
   These fixtures pin the semantics that must not
   move: batch error order and messages, atomicity,
   transaction rollback, duplicate keys, insertion
   order, null/int/long-text keys, overlay folding,
   and an allocation bound on a point-query miss
   over a multi-segment snapshot.  Synthetic data
   only. *)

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

let msg_of = function
  | Ok _ -> "ok"
  | Error (e : D.classified_error) -> e.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck221-%s-%d" label (Unix.getpid ()))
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

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  (* ---- point scan over a multi-segment snapshot ---- *)
  let path = Filename.concat dir "point.duck" in
  let seed = D.open_db () in
  must (D.create_table_classified seed "t" [ "id"; "body"; "n" ]);
  for i = 0 to 19999 do
    let id =
      if i = 10 || i = 15000 then D.Text (key 10)
      else if i = 19999 then D.Null
      else D.Text (key i)
    in
    let b =
      if i = 12345 then String.make 20000 'y' else body
    in
    must
      (D.insert_classified seed "t"
         [ id; D.Text b; D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified seed path);
  let db = diec (D.load_classified path) in
  check "snapshot starts unmaterialized"
    (not (D.table_materialized db "t"));
  check "point hit"
    (diec (D.lookup_by_classified db "t" "id" (D.Text (key 5000)))
     = [ [ D.Text (key 5000); D.Text body; D.Int 5000L ] ]);
  check "point absent fabricates nothing"
    (diec (D.lookup_by_classified db "t" "id" (D.Text "nope"))
     = []);
  check "point duplicate keys in insertion order"
    (List.map
       (fun r -> List.nth r 2)
       (diec (D.lookup_by_classified db "t" "id" (D.Text (key 10))))
     = [ D.Int 10L; D.Int 15000L ]);
  check "point null key"
    (List.length (diec (D.lookup_by_classified db "t" "id" D.Null))
     = 1);
  check "point int key non-first column"
    (List.length
       (diec (D.lookup_by_classified db "t" "n" (D.Int 19998L)))
     = 1);
  check "point int key absent"
    (diec (D.lookup_by_classified db "t" "n" (D.Int (-1L))) = []);
  check "point long text key across stream buffers"
    (match
       diec
         (D.lookup_by_classified db "t" "body"
            (D.Text (String.make 20000 'y')))
     with
     | [ r ] -> List.nth r 2 = D.Int 12345L
     | _ -> false);
  check "point long text key near-miss absent"
    (diec
       (D.lookup_by_classified db "t" "body"
          (D.Text (String.make 19999 'y' ^ "z")))
     = []);
  check "lookup_many still buckets in order"
    (List.map List.length
       (diec
          (D.lookup_many_by_classified db "t" "id"
             [ D.Text (key 10); D.Text "nope"; D.Text (key 10) ]))
     = [ 2; 0; 2 ]);
  (* allocation bound: a miss over 20000 rows must not
     allocate a key cell per row (the phase-218 scan
     allocated roughly 8 words/row here) *)
  Gc.full_major ();
  let minor0, promoted0, major0 = Gc.counters () in
  let miss =
    diec (D.lookup_by_classified db "t" "id" (D.Text "zzzzzzzz"))
  in
  let minor1, promoted1, major1 = Gc.counters () in
  let allocated =
    (minor1 -. minor0) +. (major1 -. major0)
    -. (promoted1 -. promoted0)
  in
  check "point miss allocation under 2 words/row"
    (miss = [] && allocated < 40000.0);
  Printf.printf "info point miss allocated %.0f words\n%!"
    allocated;
  check "table still unmaterialized after point scans"
    (not (D.table_materialized db "t"));
  (* overlay folding over the snapshot *)
  must
    (D.insert_classified db "t"
       [ D.Text "fresh"; D.Text body; D.Int 20000L ]);
  check "overlay insert visible to point scan"
    (List.length
       (diec (D.lookup_by_classified db "t" "id" (D.Text "fresh")))
     = 1);
  let deleted =
    diec
      (D.delete_where_classified db "t" (fun row ->
           List.nth_opt row 0 = Some (D.Text (key 20))))
  in
  check "overlay delete hides snapshot row"
    (deleted = 1
     && diec (D.lookup_by_classified db "t" "id" (D.Text (key 20)))
        = []);
  (* ---- daemon batch raw path ---- *)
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
  check "batch row_put import reply shape"
    (batch
       ("3" :: row_put 0 @ row_put 1 @ row_put 2)
     = Ok [ "3"; "0"; "0"; "0" ]);
  check "batch mixed cells null/empty/negative int"
    (batch
       [ "2"; "row_put"; "4"; "t"; "N"; "T"; "I-7";
         "row_put"; "4"; "t"; "Tdup"; "T" ^ body; "I1" ]
     = Ok [ "2"; "0"; "0" ]);
  check "batch duplicate key second row"
    (batch
       [ "1"; "row_put"; "4"; "t"; "Tdup"; "T" ^ body; "I2" ]
     = Ok [ "1"; "0" ]);
  check "batch mixed sub-ops keep order and payloads"
    (match
       batch
         ([ "3"; "kv_set"; "2"; "k1"; "v1" ]
          @ row_put 3
          @ [ "row_get"; "4"; "t"; "1"; "id"; "T" ^ key 3 ])
     with
     | Ok ("3" :: "0" :: "0" :: "5" :: "1" :: _) -> true
     | _ -> false);
  let count_rows () =
    match Duck_serve.call c "row_list" [ "t" ] with
    | Ok (n :: _) -> int_of_string n
    | _ -> -1
  in
  check "row count after batches" (count_rows () = 7);
  (* error order and messages, historical shapes *)
  check "batch empty frame refused"
    (msg_of (batch []) = "empty batch frame");
  check "batch bad count refused"
    (msg_of (batch [ "x" ]) = "bad batch count: x");
  check "batch count mismatch refused"
    (msg_of (batch ("2" :: row_put 9))
     = "batch count mismatch");
  check "batch truncated refused"
    (msg_of (batch [ "1"; "row_put" ])
     = "truncated batch frame");
  check "batch not-batchable refused"
    (msg_of (batch [ "1"; "shutdown"; "0" ])
     = "batch sub-op not allowed (lifecycle/batch)");
  check "batch structural error beats count mismatch"
    (msg_of (batch [ "5"; "row_put"; "x" ])
     = "bad batch count: x");
  check "batch bad int cell message"
    (msg_of
       (batch
          [ "1"; "row_put"; "4"; "t"; "Tk"; "Tb"; "I12x" ])
     = "bad int cell: I12x");
  check "batch bad cell field message"
    (msg_of
       (batch [ "1"; "row_put"; "4"; "t"; "Tk"; "Tb"; "Q9" ])
     = "bad cell field: Q9");
  check "batch row_put no args unknown op"
    (msg_of (batch [ "1"; "row_put"; "0" ])
     = "unknown op or wrong arguments: row_put");
  check "batch unknown table classified other"
    (kind_of
       (batch
          [ "1"; "row_put"; "4"; "nope"; "Tk"; "Tb"; "I1" ])
     = "other");
  check "batch column count mismatch refused"
    (msg_of
       (batch [ "1"; "row_put"; "3"; "t"; "Tk"; "Tb" ])
     = "column count mismatch");
  check "failed batches wrote nothing" (count_rows () = 7);
  (* atomicity: good row then failing row in one batch *)
  check "batch atomic on mid-batch failure"
    (kind_of
       (batch
          (("2" :: row_put 100)
           @ [ "row_put"; "4"; "nope"; "Tk"; "Tb"; "I1" ]))
     = "other"
     && count_rows () = 7
     && Duck_serve.call c "row_get"
          [ "t"; "1"; "id"; "T" ^ key 100 ]
        = Ok [ "0" ]);
  (* insertion order preserved across raw batches *)
  check "batch insertion order"
    (match Duck_serve.call c "row_list" [ "t" ] with
     | Ok (_ :: _ :: f0 :: _ :: _ :: f1 :: _) ->
         f0 = "T" ^ key 0 && f1 = "T" ^ key 1
     | _ -> false);
  (* batch inside a transaction rolls back with it *)
  ignore (Duck_serve.call c "begin" []);
  ignore (batch ("1" :: row_put 200));
  ignore (Duck_serve.call c "rollback" []);
  check "batch in transaction rolled back"
    (count_rows () = 7
     && Duck_serve.call c "row_get"
          [ "t"; "1"; "id"; "T" ^ key 200 ]
        = Ok [ "0" ]);
  ignore (Duck_serve.call c "begin" []);
  ignore (batch ("1" :: row_put 201));
  ignore (Duck_serve.call c "commit" []);
  check "batch in transaction committed"
    (count_rows () = 8);
  (* qualified row_put through attach *)
  let aux_path = Filename.concat dir "aux.duck" in
  let aux = D.open_db () in
  must (D.create_table_classified aux "t" [ "id"; "body"; "n" ]);
  must (D.save_classified aux aux_path);
  ignore (Duck_serve.call c "attach" [ "aux"; aux_path; "rw" ]);
  check "batch row_put_qualified"
    (batch
       [ "1"; "row_put_qualified"; "4"; "aux.t"; "Tq1";
         "T" ^ body; "I5" ]
     = Ok [ "1"; "0" ]);
  check "qualified row readable"
    (match Duck_serve.call c "row_list_qualified" [ "aux.t" ] with
     | Ok [ "1"; "3"; "Tq1"; _; "I5" ] -> true
     | _ -> false);
  ignore (Duck_serve.call c "close" []);
  Duck_serve.close_client c;
  (* second connection: state persisted across reconnect *)
  let c2 = Duck_serve.connect sock in
  ignore (Duck_serve.call c2 "hello" [ "1" ]);
  check "batch writes persisted"
    (match Duck_serve.call c2 "row_list" [ "t" ] with
     | Ok ("8" :: _) -> true
     | _ -> false);
  ignore (Duck_serve.call c2 "close" []);
  Duck_serve.close_client c2;
  Thread.join server;
  check "daemon server returns ok" (!server_result = Some (Ok ()));
  Printf.printf "phase221 %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

(* Phase 211: qualified get / replace / delete ops.

   Phase 210 documented the bound: qualified daemon ops
   stopped at create/put/list (no qualified row_get /
   delete / FTS / kv), and sealed attached files refuse.
   This phase completes the row face -- [row_get_qualified],
   [row_replace_qualified], [row_delete_keys_qualified]
   and [row_delete_qualified] (the single-key keyed
   delete, declared-index requirement and all) -- over
   the daemon, in the thin client, and as embedded
   [Duck_db] qualified entries with [*_embedded] twins,
   all sharing one implementation so error messages are
   byte-identical on both paths.  Sealed attached files
   still refuse (documented, not silently extended).

   Sqlite 3.45.1 probed test-side: qualified SELECT /
   DELETE / INSERT OR REPLACE on aux.notes work; an
   unknown table is "no such table: aux.nope" and an
   unmounted schema "no such table: nope.notes" there,
   where duck's established qualified face (phase 165)
   says "no such schema: nope" / "no such table: nope"
   -- kept consistent with create/put/list rather than
   forked per op; unknown column is "no such column:
   nope" on both.  Readonly writes refuse with
   "attempt to write a readonly database".  Synthetic
   data only. *)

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

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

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

let msg_is needle = function
  | Error e -> e.D.message = needle
  | Ok _ -> false

let is_err = function Error _ -> true | Ok _ -> false

let row id body grp = [ D.Int (Int64.of_int id); D.Text body; D.Text grp ]

let seed_aux path =
  let db = D.open_db () in
  die (D.create_table db "notes" [ "id"; "body"; "grp" ]);
  List.iter
    (fun r -> die (D.insert db "notes" r))
    [ row 1 "a" "x"; row 2 "b" "x"; row 3 "c" "y"; row 2 "b2" "y" ];
  die (D.create_table db "extra" [ "id"; "body" ]);
  die (D.insert db "extra" [ D.Int 1L; D.Text "e1" ]);
  die (D.create_index db "notes" "id");
  die (D.save db path)

let file_rows path table =
  let db = die (D.load path) in
  die (D.select_all db table)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let dir = temp_dir "duck_phase211" in

  (* ---- embedded qualified get/replace/delete ---- *)
  let aux_path = Filename.concat dir "aux.duck" in
  seed_aux aux_path;
  let db = D.open_db () in
  die (D.create_table db "notes" [ "id"; "body"; "grp" ]);
  die (D.insert db "notes" (row 1 "main" "x"));
  check "embedded attach"
    (D.attach_db_classified db ~name:"aux" ~path:aux_path () = Ok ());
  check "get qualified composite key"
    (D.get_row_qualified_classified db "aux.notes"
       [ ("id", D.Int 2L); ("grp", D.Text "y") ]
     = Ok (Some (row 2 "b2" "y")));
  check "get qualified absent is None, not fabricated"
    (D.get_row_qualified_classified db "aux.notes"
       [ ("id", D.Int 99L) ]
     = Ok None);
  check "get main-qualified and bare address main"
    (D.get_row_qualified_classified db "main.notes"
       [ ("id", D.Int 1L) ]
     = Ok (Some (row 1 "main" "x"))
    && D.get_row_qualified_classified db "notes"
         [ ("id", D.Int 1L) ]
       = Ok (Some (row 1 "main" "x")));
  check "get unknown schema refused"
    (msg_is "no such schema: nope"
       (D.get_row_qualified_classified db "nope.notes"
          [ ("id", D.Int 1L) ]));
  check "get unknown table refused"
    (msg_is "no such table: nope"
       (D.get_row_qualified_classified db "aux.nope"
          [ ("id", D.Int 1L) ]));
  check "get unknown column refused (sqlite message)"
    (msg_is "no such column: nope"
       (D.get_row_qualified_classified db "aux.notes"
          [ ("nope", D.Int 1L) ]));
  check "get with no key pairs refused"
    (msg_is "row_get_qualified needs nkeys col/cell pairs"
       (D.get_row_qualified_classified db "aux.notes" []));
  check "replace qualified by composite key"
    (D.replace_qualified_classified db "aux.notes" [ "id"; "grp" ]
       (row 2 "B2" "y")
     = Ok ()
    && D.get_row_qualified_classified db "aux.notes"
         [ ("id", D.Int 2L); ("grp", D.Text "y") ]
       = Ok (Some (row 2 "B2" "y"))
    && D.get_row_qualified_classified db "aux.notes"
         [ ("id", D.Int 2L); ("grp", D.Text "x") ]
       = Ok (Some (row 2 "b" "x")));
  check "replace qualified inserts when absent"
    (D.replace_qualified_classified db "aux.notes" [ "id"; "grp" ]
       (row 9 "z" "x")
     = Ok ()
    && (match D.select_all_qualified_classified db "aux.notes" with
        | Ok rows -> List.length rows = 5
        | Error _ -> false));
  check "replace unknown schema/table/column refused"
    (msg_is "no such schema: nope"
       (D.replace_qualified_classified db "nope.notes" [ "id" ]
          (row 1 "q" "x"))
    && msg_is "no such table: nope"
         (D.replace_qualified_classified db "aux.nope" [ "id" ]
            (row 1 "q" "x"))
    && msg_is "no such column: nope"
         (D.replace_qualified_classified db "aux.notes" [ "nope" ]
            (row 1 "q" "x")));
  check "replace empty keys / column count refused, no write"
    (msg_is "row_replace_qualified needs at least one key column"
       (D.replace_qualified_classified db "aux.notes" [] (row 1 "q" "x"))
    && msg_is "column count mismatch"
         (D.replace_qualified_classified db "aux.notes" [ "id" ]
            [ D.Int 1L ])
    && (match D.select_all_qualified_classified db "aux.notes" with
        | Ok rows -> List.length rows = 5
        | Error _ -> false));
  check "delete_keys qualified composite count"
    (D.delete_keys_qualified_classified db "aux.notes"
       [ ("grp", D.Text "x") ]
     = Ok 3
    && (match D.select_all_qualified_classified db "aux.notes" with
        | Ok rows -> rows = [ row 3 "c" "y"; row 2 "B2" "y" ]
        | Error _ -> false));
  check "delete_keys absent is zero"
    (D.delete_keys_qualified_classified db "aux.notes"
       [ ("grp", D.Text "absent") ]
     = Ok 0);
  check "delete_keys unknown schema/table/column/empty refused"
    (msg_is "no such schema: nope"
       (D.delete_keys_qualified_classified db "nope.notes"
          [ ("id", D.Int 1L) ])
    && msg_is "no such table: nope"
         (D.delete_keys_qualified_classified db "aux.nope"
            [ ("id", D.Int 1L) ])
    && msg_is "no such column: nope"
         (D.delete_keys_qualified_classified db "aux.notes"
            [ ("nope", D.Int 1L) ])
    && msg_is "row_delete_keys_qualified needs nkeys col/cell pairs"
         (D.delete_keys_qualified_classified db "aux.notes" []));
  check "delete qualified single key (indexed)"
    (D.delete_by_key_qualified_classified db "aux.notes" "id"
       (D.Int 3L)
     = Ok 1
    && D.get_row_qualified_classified db "aux.notes"
         [ ("id", D.Int 3L) ]
       = Ok None);
  check "delete qualified without index refused as unqualified"
    (msg_is
       "no declared index on extra.id (create_index first; keyed \
        update never scans)"
       (D.delete_by_key_qualified_classified db "aux.extra" "id"
          (D.Int 1L)));
  check "delete qualified unknown schema/table/column refused"
    (msg_is "no such schema: nope"
       (D.delete_by_key_qualified_classified db "nope.notes" "id"
          (D.Int 1L))
    && msg_is "no such table: nope"
         (D.delete_by_key_qualified_classified db "aux.nope" "id"
            (D.Int 1L))
    && msg_is "no such column: notes.nope"
         (D.delete_by_key_qualified_classified db "aux.notes" "nope"
            (D.Int 1L)));
  check "embedded qualified writes not in aux file before save"
    (List.length (file_rows aux_path "notes") = 4);
  check "save_schema persists qualified writes"
    (D.save_schema_classified db ~name:"aux" = Ok ()
    && file_rows aux_path "notes" = [ row 2 "B2" "y" ]);
  check "detach embedded" (D.detach_db_classified db ~name:"aux" = Ok ());

  (* readonly mount: get works, every write refuses *)
  check "attach readonly"
    (D.attach_db_classified db ~name:"ro" ~path:aux_path
       ~read_only:true ()
     = Ok ());
  check "readonly get qualified works"
    (D.get_row_qualified_classified db "ro.notes" [ ("id", D.Int 2L) ]
     = Ok (Some (row 2 "B2" "y")));
  check "readonly replace/delete/delete_keys refused (sqlite message)"
    (msg_is "attempt to write a readonly database"
       (D.replace_qualified_classified db "ro.notes" [ "id" ]
          (row 2 "q" "y"))
    && msg_is "attempt to write a readonly database"
         (D.delete_keys_qualified_classified db "ro.notes"
            [ ("id", D.Int 2L) ])
    && msg_is "attempt to write a readonly database"
         (D.delete_by_key_qualified_classified db "ro.notes" "id"
            (D.Int 2L))
    && file_rows aux_path "notes" = [ row 2 "B2" "y" ]);
  check "detach readonly" (D.detach_db_classified db ~name:"ro" = Ok ());

  (* ---- daemon ops + thin client + embedded twins ---- *)
  let main_path = Filename.concat dir "main.duck" in
  let daux_path = Filename.concat dir "daux.duck" in
  seed_aux daux_path;
  let sock = Filename.concat dir "main.sock" in
  let result = ref None in
  let _server =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:main_path ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients:64 ()
             with exn ->
               Error
                 (D.classified D.Other_error (Printexc.to_string exn))))
      ()
  in
  ignore (wait_socket sock);
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  let ok op args = match call op args with Ok _ -> true | _ -> false in
  check "hello" (ok "hello" [ "1" ]);
  check "hello wrong version refused, no downgrade"
    (let c2 = Duck_serve.connect sock in
     let r = Duck_serve.call c2 "hello" [ "2" ] in
     Duck_serve.close_client c2;
     match r with
     | Error e -> e.D.kind = D.Unsupported_file
     | Ok _ -> false);
  check "daemon attach" (ok "attach" [ "aux"; daux_path ]);
  check "daemon row_get_qualified hit"
    (call "row_get_qualified"
       [ "aux.notes"; "2"; "id"; "I2"; "grp"; "Ty" ]
     = Ok [ "1"; "3"; "I2"; "Tb2"; "Ty" ]);
  check "daemon row_get_qualified absent"
    (call "row_get_qualified" [ "aux.notes"; "1"; "id"; "I99" ]
     = Ok [ "0" ]);
  check "daemon row_get_qualified errors verbatim"
    (msg_is "no such schema: nope"
       (call "row_get_qualified" [ "nope.notes"; "1"; "id"; "I1" ])
    && msg_is "no such table: nope"
         (call "row_get_qualified" [ "aux.nope"; "1"; "id"; "I1" ])
    && msg_is "no such column: nope"
         (call "row_get_qualified" [ "aux.notes"; "1"; "nope"; "I1" ])
    && msg_is "row_get_qualified needs nkeys col/cell pairs"
         (call "row_get_qualified" [ "aux.notes"; "0" ])
    && msg_is "bad row_get_qualified nkeys: x"
         (call "row_get_qualified" [ "aux.notes"; "x" ]));
  check "daemon row_replace_qualified replaces and saves before ack"
    (ok "row_replace_qualified"
       [ "aux.notes"; "2"; "id"; "grp"; "I2"; "TB2"; "Ty" ]
    && file_rows daux_path "notes"
       = [ row 1 "a" "x"; row 2 "b" "x"; row 3 "c" "y"; row 2 "B2" "y" ]);
  check "daemon row_replace_qualified inserts when absent"
    (ok "row_replace_qualified"
       [ "aux.notes"; "1"; "id"; "I9"; "Tz"; "Tx" ]
    && List.length (file_rows daux_path "notes") = 5);
  check "daemon row_replace_qualified errors verbatim, no write"
    (msg_is "no such column: nope"
       (call "row_replace_qualified"
          [ "aux.notes"; "1"; "nope"; "I1"; "Tq"; "Tx" ])
    && msg_is "column count mismatch"
         (call "row_replace_qualified" [ "aux.notes"; "1"; "id"; "I1" ])
    && msg_is "row_replace_qualified needs at least one key column"
         (call "row_replace_qualified" [ "aux.notes"; "0" ])
    && List.length (file_rows daux_path "notes") = 5);
  check "daemon row_delete_keys_qualified count and save before ack"
    (call "row_delete_keys_qualified"
       [ "aux.notes"; "1"; "grp"; "Tx" ]
     = Ok [ "3" ]
    && file_rows daux_path "notes" = [ row 3 "c" "y"; row 2 "B2" "y" ]);
  check "daemon row_delete_qualified single key"
    (call "row_delete_qualified" [ "aux.notes"; "id"; "I3" ]
     = Ok [ "1" ]
    && file_rows daux_path "notes" = [ row 2 "B2" "y" ]);
  check "daemon row_delete_qualified no-index refused"
    (is_err (call "row_delete_qualified" [ "aux.extra"; "id"; "I1" ]));

  (* batch + idem over the new qualified writes *)
  check "batch qualified replace+delete_keys atomic"
    (ok "batch"
       [ "2"; "row_replace_qualified"; "6"; "aux.notes"; "1"; "id";
         "I7"; "Tbatch"; "Tx"; "row_delete_keys_qualified"; "4";
         "aux.notes"; "1"; "grp"; "Ty" ]
    && file_rows daux_path "notes" = [ row 7 "batch" "x" ]);
  check "failing batch with qualified delete rolls back"
    (is_err
       (call "batch"
          [ "2"; "row_delete_keys_qualified"; "4"; "aux.notes"; "1";
            "id"; "I7"; "row_put"; "3"; "nosuch"; "I1"; "Tx" ])
    && file_rows daux_path "notes" = [ row 7 "batch" "x" ]
    && call "row_get_qualified" [ "aux.notes"; "1"; "id"; "I7" ]
       = Ok [ "1"; "3"; "I7"; "Tbatch"; "Tx" ]);
  let idem_args =
    [ "k211"; "row_replace_qualified"; "aux.notes"; "1"; "id"; "I8";
      "Tidem"; "Tx" ]
  in
  check "idem qualified replace replays without duplicating"
    (ok "idem" idem_args && ok "idem" idem_args
    && file_rows daux_path "notes"
       = [ row 7 "batch" "x"; row 8 "idem" "x" ]);

  (* transaction rollback covers qualified replace/delete *)
  check "txn qualified writes roll back"
    (ok "begin" []
    && ok "row_replace_qualified"
         [ "aux.notes"; "1"; "id"; "I7"; "Ttx"; "Tx" ]
    && ok "row_delete_keys_qualified" [ "aux.notes"; "1"; "id"; "I8" ]
    && ok "rollback" []
    && file_rows daux_path "notes"
       = [ row 7 "batch" "x"; row 8 "idem" "x" ]
    && call "row_get_qualified" [ "aux.notes"; "1"; "id"; "I7" ]
       = Ok [ "1"; "3"; "I7"; "Tbatch"; "Tx" ]);

  (* thin-client helpers *)
  let store = Filename.concat dir "main" in
  let ccall = Duck_client.call store sock in
  check "client get_row_qualified"
    (Duck_client.get_row_qualified ccall "aux.notes"
       [ ("id", D.Int 8L) ]
     = Ok (Some (row 8 "idem" "x"))
    && Duck_client.get_row_qualified ccall "aux.notes"
         [ ("id", D.Int 42L) ]
       = Ok None);
  check "client row_replace_qualified + delete_keys + delete"
    (Duck_client.row_replace_qualified ccall "aux.notes" [ "id" ]
       (row 8 "client" "x")
     = Ok ()
    && Duck_client.row_delete_keys_qualified ccall "aux.notes"
         [ ("id", D.Int 7L) ]
       = Ok 1
    && Duck_client.row_delete_qualified ccall "aux.notes" "id"
         (D.Int 8L)
       = Ok 1
    && file_rows daux_path "notes" = []);
  check "client qualified error message matches embedded"
    (msg_is "no such schema: nope"
       (Duck_client.get_row_qualified ccall "nope.notes"
          [ ("id", D.Int 1L) ])
    && msg_is "attempt to write a readonly database"
         (let ro_path = Filename.concat dir "ro.duck" in
          seed_aux ro_path;
          ignore
            (Duck_client.attach ccall ~name:"ro" ~path:ro_path
               ~read_only:true ());
          let r =
            Duck_client.row_replace_qualified ccall "ro.notes" [ "id" ]
              (row 1 "q" "x")
          in
          ignore (Duck_client.detach ccall ~name:"ro");
          r));
  check "client op constructors ride batch"
    (Duck_client.apply ccall
       [ Duck_client.replace_qualified_op "aux.notes" [ "id" ]
           (row 5 "via-batch" "x");
         Duck_client.delete_keys_qualified_op "aux.notes"
           [ ("id", D.Int 5L) ] ]
     = Ok ()
    && file_rows daux_path "notes" = []);
  Duck_client.disconnect ();

  (* embedded twins share the semantics *)
  let e_path = Filename.concat dir "e.duck" in
  seed_aux e_path;
  let edb = D.open_db () in
  check "embedded twin attach"
    (Duck_client.attach_embedded edb ~name:"e" ~path:e_path () = Ok ());
  check "embedded twin get/replace/delete_keys/delete"
    (Duck_client.get_row_qualified_embedded edb "e.notes"
       [ ("id", D.Int 2L); ("grp", D.Text "y") ]
     = Ok (Some (row 2 "b2" "y"))
    && Duck_client.row_replace_qualified_embedded edb "e.notes"
         [ "id"; "grp" ] (row 2 "B2" "y")
       = Ok ()
    && Duck_client.row_delete_keys_qualified_embedded edb "e.notes"
         [ ("grp", D.Text "x") ]
       = Ok 2
    && Duck_client.row_delete_qualified_embedded edb "e.notes" "id"
         (D.Int 3L)
       = Ok 1);
  check "embedded twin error messages identical"
    (msg_is "no such column: nope"
       (Duck_client.get_row_qualified_embedded edb "e.notes"
          [ ("nope", D.Int 1L) ])
    && msg_is "row_delete_keys_qualified needs nkeys col/cell pairs"
         (Duck_client.row_delete_keys_qualified_embedded edb "e.notes"
            []));
  check "embedded twin save_schema persists"
    (Duck_client.save_schema_embedded edb ~name:"e" = Ok ()
    && file_rows e_path "notes" = [ row 2 "B2" "y" ]
    && Duck_client.detach_embedded edb ~name:"e" = Ok ());

  ignore (call "close" []);
  Printf.printf "phase211: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

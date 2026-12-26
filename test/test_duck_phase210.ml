(* Phase 210: daemon attach/detach ops + cross-schema
   transactions over the daemon path.

   Phase 209 closed cross-schema atomic transactions
   on the embedded API and documented the gap: the
   daemon had no attach op, so the cross-schema face
   existed only embedded.  This phase adds daemon
   [attach]/[detach]/[attached]/[save_schema] plus
   qualified row ops ([create_table_qualified],
   [row_put_qualified], [row_list_qualified]) as thin
   calls into the phase-165/209 embedded entries, so
   error shapes are sqlite's verbatim (duplicate name
   "database <name> is already in use", detach of an
   unmounted name "no such database: <name>", detach
   of a schema written in the transaction "database
   <name> is locked", readonly writes "attempt to
   write a readonly database" -- all probed on sqlite
   3.45.1 test-side).  Save-before-ack and commit now
   save every mounted writable schema file as well
   as main, so a cross-schema transaction over the
   daemon is durable at the commit ack, and rollback
   (explicit or disconnect) restores every schema.
   Thin-client helpers in Duck_client (attach/detach/
   attached/save_schema/qualified row ops) with
   embedded twins sharing the semantics.  Synthetic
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

let ids_of_payload = function
  | Ok (_n :: _ncols :: rest) ->
      let rec go acc = function
        | id :: _body :: tl ->
            let n =
              if String.length id > 1 && id.[0] = 'I' then
                int_of_string
                  (String.sub id 1 (String.length id - 1))
              else -1
            in
            go (n :: acc) tl
        | _ -> List.rev acc
      in
      go [] rest
  | _ -> [ -999 ]

let seed_file path table rows =
  let db = D.open_db () in
  die (D.create_table db table [ "id"; "body" ]);
  List.iter
    (fun n ->
      die
        (D.insert db table
           [ D.Int (Int64.of_int n);
             D.Text ("seed" ^ string_of_int n) ]))
    rows;
  die (D.save db path)

let file_ids path table =
  let db = die (D.load path) in
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    (die (D.select_all db table))

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let dir = temp_dir "duck_phase210" in
  let main_path = Filename.concat dir "main.duck" in
  let aux_path = Filename.concat dir "aux.duck" in
  let aux2_path = Filename.concat dir "aux2.duck" in
  let sock = Filename.concat dir "main.sock" in
  seed_file aux_path "notes" [ 1 ];
  seed_file aux2_path "items" [ 10 ];
  let result = ref None in
  let _server =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:main_path
                 ~socket_path:sock ~busy_timeout_ms:0
                 ~max_clients:64 ()
             with exn ->
               Error
                 (D.classified D.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_socket sock);
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  let ok op args = match call op args with Ok _ -> true | _ -> false in
  check "hello" (ok "hello" [ "1" ]);
  check "create main table" (ok "create_table" [ "t"; "id"; "body" ]);
  check "put main seed" (ok "row_put" [ "t"; "I1"; "Tmain-seed" ]);

  (* ---- attach / detach error shapes (sqlite) ---- *)
  check "attach aux" (ok "attach" [ "aux"; aux_path ]);
  check "attached lists aux rw"
    (call "attached" [] = Ok [ "1"; "aux"; aux_path; "0" ]);
  check "duplicate attach name refused (sqlite message)"
    (msg_is "database aux is already in use"
       (call "attach" [ "aux"; aux2_path ]));
  check "attach as main refused (sqlite message)"
    (msg_is "database main is already in use"
       (call "attach" [ "main"; aux2_path ]));
  check "same file twice refused"
    (msg_is ("database file already attached: " ^ aux_path)
       (call "attach" [ "again"; aux_path ]));
  check "attach of the served main file refused"
    (msg_is ("database file already attached: " ^ main_path)
       (call "attach" [ "self"; main_path ]));
  check "detach unmounted refused (sqlite message)"
    (msg_is "no such database: nope" (call "detach" [ "nope" ]));
  check "detach main refused (sqlite message)"
    (msg_is "cannot detach database main" (call "detach" [ "main" ]));
  check "attach bad flag refused"
    (is_err (call "attach" [ "x"; aux2_path; "bogus" ]));
  check "attach in batch refused (lifecycle)"
    (is_err
       (call "batch"
          [ "1"; "attach"; "2"; "bx"; aux2_path ])
    && call "attached" [] = Ok [ "1"; "aux"; aux_path; "0" ]);

  (* ---- qualified ops + save-before-ack on aux file ---- *)
  check "qualified list reads attached rows"
    (ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
     = [ 1 ]);
  check "qualified unknown schema refused"
    (msg_is "no such schema: nope"
       (call "row_list_qualified" [ "nope.t" ]));
  check "qualified unknown table refused"
    (is_err (call "row_list_qualified" [ "aux.nope" ]));
  check "qualified put acked"
    (ok "row_put_qualified" [ "aux.notes"; "I2"; "Taux-two" ]);
  check "qualified put saved to aux file before ack"
    (file_ids aux_path "notes" = [ 1; 2 ]);
  check "qualified create table"
    (ok "create_table_qualified" [ "aux.extra"; "id"; "body" ]
    && ok "row_put_qualified" [ "aux.extra"; "I5"; "Tx" ]
    && file_ids aux_path "extra" = [ 5 ]);

  (* ---- readonly mount ---- *)
  check "attach readonly"
    (ok "attach" [ "aux2"; aux2_path; "ro" ]);
  check "readonly qualified write refused (sqlite message)"
    (msg_is "attempt to write a readonly database"
       (call "row_put_qualified" [ "aux2.items"; "I11"; "Tx" ]));
  check "readonly save_schema refused (sqlite message)"
    (msg_is "attempt to write a readonly database"
       (call "save_schema" [ "aux2" ]));
  check "detach readonly ok" (ok "detach" [ "aux2" ]);
  check "detached schema no longer resolves"
    (msg_is "no such schema: aux2"
       (call "row_list_qualified" [ "aux2.items" ]));

  (* ---- attach creates a missing file; corrupt/dir refuse ---- *)
  let fresh_path = Filename.concat dir "fresh.duck" in
  check "attach missing file creates it"
    (ok "attach" [ "fresh"; fresh_path ]
    && Sys.file_exists fresh_path);
  check "detach fresh flushes" (ok "detach" [ "fresh" ]);
  let corrupt_path = Filename.concat dir "corrupt.duck" in
  let oc = open_out_bin corrupt_path in
  output_string oc "DUCKDB8\nnot-a-real-sealed-file";
  close_out oc;
  check "attach of sealed-magic garbage refused, not mounted"
    (is_err (call "attach" [ "bad"; corrupt_path ])
    && (match call "attached" [] with
        | Ok ("1" :: _) -> true
        | _ -> false));
  check "attach of a directory is io error"
    (match call "attach" [ "d"; dir ] with
     | Error e ->
         e.D.kind = D.Io_error
         && e.D.message = "attach: " ^ dir ^ " is a directory"
     | Ok _ -> false);

  (* ---- cross-schema transaction: rollback ---- *)
  check "begin" (ok "begin" [ "immediate" ]);
  ignore (call "row_put" [ "t"; "I2"; "Tmain-tx" ]);
  ignore (call "row_put_qualified" [ "aux.notes"; "I3"; "Taux-tx" ]);
  check "txn writes visible in both schemas"
    (ids_of_payload (call "row_list" [ "t" ]) = [ 1; 2 ]
    && ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2; 3 ]);
  check "txn writes on neither disk file yet"
    (file_ids main_path "t" = [ 1 ]
    && file_ids aux_path "notes" = [ 1; 2 ]);
  check "save_schema refused mid-transaction"
    (is_err (call "save_schema" [ "aux" ]));
  check "save_schema main refused mid-transaction"
    (is_err (call "save_schema" [ "main" ]));
  check "detach written schema in txn locked (sqlite message)"
    (msg_is "database aux is locked" (call "detach" [ "aux" ]));
  check "rollback" (ok "rollback" []);
  check "rollback restores both schemas in memory"
    (ids_of_payload (call "row_list" [ "t" ]) = [ 1 ]
    && ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2 ]);
  check "rollback leaves both files at pre-txn state"
    (file_ids main_path "t" = [ 1 ]
    && file_ids aux_path "notes" = [ 1; 2 ]);

  (* ---- cross-schema transaction: commit saves each file ---- *)
  check "begin for commit" (ok "begin" []);
  ignore (call "row_put" [ "t"; "I2"; "Tmain-commit" ]);
  ignore
    (call "row_put_qualified" [ "aux.notes"; "I3"; "Taux-commit" ]);
  check "commit" (ok "commit" []);
  check "commit saved main file" (file_ids main_path "t" = [ 1; 2 ]);
  check "commit saved attached file"
    (file_ids aux_path "notes" = [ 1; 2; 3 ]);

  (* ---- savepoint-opened cross-schema txn ---- *)
  check "savepoint" (ok "savepoint" [ "s" ]);
  ignore (call "row_put_qualified" [ "aux.notes"; "I4"; "Tsp" ]);
  check "rollback_to undoes attached write"
    (ok "rollback_to" [ "s" ]
    && ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2; 3 ]);
  ignore (call "row_put_qualified" [ "aux.notes"; "I4"; "Tsp2" ]);
  check "release outermost commits and saves attached file"
    (ok "release" [ "s" ] && file_ids aux_path "notes" = [ 1; 2; 3; 4 ]);

  (* ---- attach / detach inside a transaction ---- *)
  let aux3_path = Filename.concat dir "aux3.duck" in
  check "begin for attach-in-txn" (ok "begin" []);
  check "attach inside txn" (ok "attach" [ "aux3"; aux3_path ]);
  ignore (call "create_table_qualified" [ "aux3.w"; "id"; "body" ]);
  ignore (call "row_put_qualified" [ "aux3.w"; "I7"; "Ttx" ]);
  check "rollback after attach-in-txn" (ok "rollback" []);
  check "attach-in-txn mount survives rollback"
    (match call "attached" [] with
     | Ok (_ :: rest) -> List.mem "aux3" rest
     | _ -> false);
  check "attach-in-txn writes rolled back to attach state"
    (is_err (call "row_list_qualified" [ "aux3.w" ]));
  check "detach untouched-in-txn schema inside txn"
    (ok "begin" [] && ok "detach" [ "aux3" ] && ok "rollback" []);
  check "rollback does not reattach detached schema"
    (msg_is "no such database: aux3" (call "detach" [ "aux3" ]));
  check "attach-in-txn then commit saves attached file"
    (ok "begin" [] && ok "attach" [ "aux3"; aux3_path ]
    && ok "create_table_qualified" [ "aux3.w"; "id"; "body" ]
    && ok "row_put_qualified" [ "aux3.w"; "I7"; "Tcommitted" ]
    && ok "commit" [] && file_ids aux3_path "w" = [ 7 ]);
  check "detach aux3 after commit" (ok "detach" [ "aux3" ]);
  check "main-qualified put/list address main schema"
    (ok "row_put_qualified" [ "main.t"; "I9"; "Tmain-qual" ]
    && ids_of_payload (call "row_list_qualified" [ "main.t" ])
       = [ 1; 2; 9 ]);

  (* ---- batch with qualified writes: atomic both files ---- *)
  check "batch main+qualified ok"
    (ok "batch"
       [ "2"; "row_put"; "3"; "t"; "I3"; "Tbatch-main";
         "row_put_qualified"; "3"; "aux.notes"; "I5"; "Tbatch-aux" ]);
  check "batch saved both files"
    (file_ids main_path "t" = [ 1; 2; 9; 3 ]
    && file_ids aux_path "notes" = [ 1; 2; 3; 4; 5 ]);
  check "failing batch refused"
    (is_err
       (call "batch"
          [ "2"; "row_put_qualified"; "3"; "aux.notes"; "I99";
            "Tbad"; "row_put"; "3"; "nosuch"; "I1"; "Tx" ]));
  check "failing batch left both files untouched"
    (file_ids main_path "t" = [ 1; 2; 9; 3 ]
    && file_ids aux_path "notes" = [ 1; 2; 3; 4; 5 ]);
  check "failing batch kept the mount (reload preserves attach)"
    (ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
     = [ 1; 2; 3; 4; 5 ]);

  (* ---- idem qualified write replays without duplicating ---- *)
  let idem_args =
    [ "k210"; "row_put_qualified"; "aux.notes"; "I6"; "Tidem" ]
  in
  check "idem qualified put" (ok "idem" idem_args);
  check "idem replay ok" (ok "idem" idem_args);
  check "idem replay did not duplicate"
    (file_ids aux_path "notes" = [ 1; 2; 3; 4; 5; 6 ]);

  (* ---- disconnect mid-transaction rolls back both schemas ---- *)
  let c2 = Duck_serve.connect sock in
  ignore (Duck_serve.call c2 "hello" [ "1" ]);
  check "mount is daemon-global (second client sees aux)"
    (match Duck_serve.call c2 "attached" [] with
     | Ok (_ :: rest) -> List.mem "aux" rest
     | _ -> false);
  ignore (Duck_serve.call c2 "begin" []);
  ignore (Duck_serve.call c2 "row_put" [ "t"; "I50"; "Tgone" ]);
  ignore
    (Duck_serve.call c2 "row_put_qualified"
       [ "aux.notes"; "I50"; "Tgone" ]);
  Duck_serve.close_client c2;
  Unix.sleepf 0.5;
  check "disconnect rollback restored main"
    (ids_of_payload (call "row_list" [ "t" ]) = [ 1; 2; 9; 3 ]);
  check "disconnect rollback restored attached"
    (ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
     = [ 1; 2; 3; 4; 5; 6 ]
    && file_ids aux_path "notes" = [ 1; 2; 3; 4; 5; 6 ]);

  (* ---- thin-client helpers + relative path ---- *)
  let store = Filename.concat dir "main" in
  let ccall = Duck_client.call store sock in
  let cwd = Sys.getcwd () in
  Sys.chdir dir;
  let rel_attach =
    Duck_client.attach ccall ~name:"caux" ~path:"caux.duck" ()
  in
  Sys.chdir cwd;
  check "client attach absolutizes relative path"
    (rel_attach = Ok ()
    && Sys.file_exists (Filename.concat dir "caux.duck"));
  check "client attached lists mounts"
    (match Duck_client.attached ccall with
     | Ok mounts ->
         List.exists
           (fun (n, p, ro) ->
             n = "caux" && p = Filename.concat dir "caux.duck"
             && not ro)
           mounts
         && List.exists (fun (n, _, _) -> n = "aux") mounts
     | Error _ -> false);
  check "client qualified create+put+list"
    (Duck_client.create_table_qualified ccall "caux.w"
       [ "id"; "body" ]
     = Ok ()
    && Duck_client.row_put_qualified ccall "caux.w"
         [ D.Int 1L; D.Text "via-client" ]
       = Ok ()
    && (match Duck_client.list_rows_qualified ccall "caux.w" with
        | Ok [ [ D.Int 1L; D.Text "via-client" ] ] -> true
        | _ -> false));
  check "client save_schema + detach"
    (Duck_client.save_schema ccall ~name:"caux" = Ok ()
    && Duck_client.detach ccall ~name:"caux" = Ok ()
    && file_ids (Filename.concat dir "caux.duck") "w" = [ 1 ]);
  check "client duplicate attach message matches embedded"
    (msg_is "database aux is already in use"
       (Duck_client.attach ccall ~name:"aux" ~path:aux2_path ()));
  Duck_client.disconnect ();

  (* ---- embedded twins share the semantics ---- *)
  let e_path = Filename.concat dir "e.duck" in
  seed_file e_path "notes" [ 1 ];
  let edb = D.open_db () in
  die (D.create_table edb "t" [ "id"; "body" ]);
  check "embedded twin attach"
    (Duck_client.attach_embedded edb ~name:"e" ~path:e_path ()
     = Ok ());
  check "embedded twin duplicate message identical"
    (msg_is "database e is already in use"
       (Duck_client.attach_embedded edb ~name:"e" ~path:aux2_path
          ()));
  check "embedded twin qualified put+list"
    (Duck_client.row_put_qualified_embedded edb "e.notes"
       [ D.Int 2L; D.Text "emb" ]
     = Ok ()
    && (match
          Duck_client.list_rows_qualified_embedded edb "e.notes"
        with
        | Ok rows -> List.length rows = 2
        | Error _ -> false));
  check "embedded twin save_schema persists"
    (Duck_client.save_schema_embedded edb ~name:"e" = Ok ()
    && file_ids e_path "notes" = [ 1; 2 ]);
  check "embedded twin attached+detach"
    (Duck_client.attached_embedded edb
     = [ ("e", e_path, false) ]
    && Duck_client.detach_embedded edb ~name:"e" = Ok ());

  (* ---- attach cap (sqlite SQLITE_MAX_ATTACHED default) ---- *)
  check "detach aux before cap test" (ok "detach" [ "aux" ]);
  let cap_ok = ref true in
  for i = 1 to 10 do
    let p =
      Filename.concat dir ("cap" ^ string_of_int i ^ ".duck")
    in
    if not (ok "attach" [ "cap" ^ string_of_int i; p ]) then
      cap_ok := false
  done;
  check "ten schemas attach" !cap_ok;
  check "eleventh attach refused"
    (msg_is "too many attached databases"
       (call "attach"
          [ "cap11"; Filename.concat dir "cap11.duck" ]));
  for i = 1 to 10 do
    ignore (call "detach" [ "cap" ^ string_of_int i ])
  done;
  check "all cap mounts detached" (call "attached" [] = Ok [ "0" ]);

  ignore (call "close" []);
  Printf.printf "phase210: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

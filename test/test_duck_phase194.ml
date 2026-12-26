(* Phase 194: keyed read ops [row_get] / [row_get_many]
   replace whole-table [row_list] for single-row and
   few-key thin-client reads.  Protocol shape:
   [row_get table nkeys (col cell)...] ->
   ["0"] absent (never a fabricated row) or
   ["1"; ncols; cells...] first matching row in row
   order; [row_get_many table nkeys col... ntuples
   (cell... per tuple)] -> [ntuples; ncols; per tuple
   "0" | "1" cells...], request order and duplicates
   preserved.  Unknown table / column and malformed
   frames are classified [other] with the existing
   messages; both ops are read ops and batchable.
   Synthetic data only. *)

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
      (Printf.sprintf "duck194-%s-%d" label (Unix.getpid ()))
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

(* response frame bytes for a payload: [id; ok; payload]
   length-prefixed fields plus the 4-byte frame header *)
let frame_bytes payload =
  String.length
    (Duck_serve.encode_frame ("1" :: "ok" :: payload))

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  let db_path = Filename.concat dir "store.db" in
  let duck_file =
    match Duck_backend.file_of db_path with
    | Some f -> f
    | None -> failwith "duck file"
  in
  (* seed embedded: small table + composite table +
     10000-row big table, then serve the same file *)
  let seed = Duck_db.open_db () in
  let must = function Ok () -> () | Error e -> failwith e.Duck_db.message in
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
  must
    (Duck_db.create_table_classified seed "pair"
       [ "x"; "y"; "v" ]);
  must
    (Duck_db.insert_classified seed "pair"
       [ Duck_db.Text "s1"; Duck_db.Text "k1"; Duck_db.Text "v1" ]);
  must
    (Duck_db.insert_classified seed "pair"
       [ Duck_db.Text "s1"; Duck_db.Text "k2"; Duck_db.Text "v2" ]);
  must
    (Duck_db.create_table_classified seed "big"
       [ "id"; "payload"; "n" ]);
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
  (* row_get basics *)
  check "row_get hit first match in row order"
    (call "row_get" [ "t"; "1"; "id"; "Ta" ]
     = Ok [ "1"; "3"; "Ta"; "Talpha"; "I1" ]);
  check "row_get typed/null cells"
    (call "row_get" [ "t"; "1"; "id"; "Tb" ]
     = Ok [ "1"; "3"; "Tb"; "Tbeta"; "N" ]);
  check "row_get missing key absent, no fabricated row"
    (call "row_get" [ "t"; "1"; "id"; "Tzzz" ] = Ok [ "0" ]);
  check "row_get composite key"
    (call "row_get" [ "pair"; "2"; "x"; "Ts1"; "y"; "Tk2" ]
     = Ok [ "1"; "3"; "Ts1"; "Tk2"; "Tv2" ]);
  check "row_get composite partial mismatch absent"
    (call "row_get" [ "pair"; "2"; "x"; "Ts1"; "y"; "Tk9" ]
     = Ok [ "0" ]);
  check "row_get unknown table other + message"
    (kind_of (call "row_get" [ "nope"; "1"; "id"; "Ta" ]) = "other"
    && message_of (call "row_get" [ "nope"; "1"; "id"; "Ta" ])
       = "no such table: nope");
  check "row_get unknown column other + message"
    (kind_of (call "row_get" [ "t"; "1"; "nope"; "Ta" ]) = "other"
    && message_of (call "row_get" [ "t"; "1"; "nope"; "Ta" ])
       = "no such column: nope");
  check "row_get zero keys refused"
    (kind_of (call "row_get" [ "t"; "0" ]) = "other");
  check "row_get bad cell refused"
    (kind_of (call "row_get" [ "t"; "1"; "id"; "X9" ]) = "other");
  check "row_get truncated pairs refused"
    (kind_of (call "row_get" [ "t"; "2"; "id"; "Ta" ]) = "other");
  check "row_get bad nkeys refused"
    (kind_of (call "row_get" [ "t"; "x"; "id"; "Ta" ]) = "other");
  (* row_get_many *)
  check "row_get_many order + missing + duplicate"
    (call "row_get_many"
       [ "t"; "1"; "id"; "4"; "Tb"; "Tzzz"; "Ta"; "Tb" ]
     = Ok
         [ "4"; "3"; "1"; "Tb"; "Tbeta"; "N"; "0"; "1"; "Ta";
           "Talpha"; "I1"; "1"; "Tb"; "Tbeta"; "N" ]);
  check "row_get_many composite tuples"
    (call "row_get_many"
       [ "pair"; "2"; "x"; "y"; "3"; "Ts1"; "Tk1"; "Ts1"; "Tk9";
         "Ts2"; "Tk1" ]
     = Ok
         [ "3"; "3"; "1"; "Ts1"; "Tk1"; "Tv1"; "0"; "0" ]);
  check "row_get_many zero tuples"
    (call "row_get_many" [ "t"; "1"; "id"; "0" ] = Ok [ "0"; "3" ]);
  check "row_get_many unknown table other + message"
    (message_of
       (call "row_get_many" [ "nope"; "1"; "id"; "1"; "Ta" ])
     = "no such table: nope");
  check "row_get_many unknown column other + message"
    (message_of
       (call "row_get_many" [ "t"; "1"; "nope"; "1"; "Ta" ])
     = "no such column: nope");
  check "row_get_many truncated tuples refused"
    (kind_of
       (call "row_get_many" [ "t"; "1"; "id"; "2"; "Ta" ])
     = "other");
  check "row_get_many bad cell refused"
    (kind_of
       (call "row_get_many" [ "t"; "1"; "id"; "1"; "X9" ])
     = "other");
  check "row_get_many zero keys refused"
    (kind_of (call "row_get_many" [ "t"; "0"; "0" ]) = "other");
  (* batchable: reads ride one batch frame with a write *)
  check "batch row_get + row_get_many + row_put"
    (match
       call "batch"
         [ "3"; "row_get"; "4"; "t"; "1"; "id"; "Ta";
           "row_get_many"; "6"; "t"; "1"; "id"; "2"; "Tb"; "Tzz";
           "row_put"; "4"; "t"; "Tc"; "Tgamma"; "I3" ]
     with
     | Ok [ "3"; "5"; "1"; "3"; "Ta"; "Talpha"; "I1"; "7"; "2";
            "3"; "1"; "Tb"; "Tbeta"; "N"; "0"; "0" ] ->
         true
     | _ -> false);
  check "row_get sees batch-written row"
    (call "row_get" [ "t"; "1"; "id"; "Tc" ]
     = Ok [ "1"; "3"; "Tc"; "Tgamma"; "I3" ]);
  (* inside a daemon transaction *)
  check "txn begin" (call "begin" [ "immediate" ] = Ok []);
  check "row_get inside txn"
    (call "row_get" [ "t"; "1"; "id"; "Ta" ]
     = Ok [ "1"; "3"; "Ta"; "Talpha"; "I1" ]);
  check "txn rollback" (call "rollback" [] = Ok []);
  (* ---- read amplification: 10000-row table ---- *)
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
  let get_ms, get_res =
    timeit 50 (fun () ->
        call "row_get" [ "big"; "1"; "id"; "Tid-09999" ])
  in
  let many_keys =
    List.init 100 (fun i -> Printf.sprintf "Tid-%05d" (i * 100))
  in
  let many_ms, many_res =
    timeit 20 (fun () ->
        call "row_get_many"
          ("big" :: "1" :: "id" :: "100" :: many_keys))
  in
  let bytes_of = function
    | Some (Ok payload) -> frame_bytes payload
    | _ -> -1
  in
  let list_bytes = bytes_of list_res in
  let get_bytes = bytes_of get_res in
  let many_bytes = bytes_of many_res in
  Printf.printf
    "phase194 measure big=10000 rows: row_list %d bytes %.3f ms/call; \
     row_get %d bytes %.3f ms/call; row_get_many(100) %d bytes %.3f \
     ms/call\n%!"
    list_bytes list_ms get_bytes get_ms many_bytes many_ms;
  check "measure row_list is whole table"
    (match list_res with
     | Some (Ok ("10000" :: "3" :: _)) -> true
     | _ -> false);
  check "measure row_get hit last row"
    (match get_res with
     | Some
         (Ok [ "1"; "3"; "Tid-09999"; _; "I9999" ]) ->
         true
     | _ -> false);
  check "measure row_get_many 100 hits"
    (match many_res with
     | Some (Ok ("100" :: "3" :: _)) -> true
     | _ -> false);
  check "row_get frame < 1/100 of row_list frame"
    (get_bytes > 0 && get_bytes * 100 < list_bytes);
  check "row_get_many(100) frame < 1/10 of row_list frame"
    (many_bytes > 0 && many_bytes * 10 < list_bytes);
  check "close" (call "close" [] = Ok []);
  Duck_serve.close_client c;

  (* ---- client helpers + family differential ---- *)
  let dir2 = tmpdir "fam" in
  let store_path = Filename.concat dir2 "opencode.db" in
  let fam_duck = store_path ^ ".duck" in
  let fam_sock = Filename.concat dir2 "fam.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store194"
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws194"; ws_provider = "local";
      ws_binding = None; ws_created_at = 100L;
      ws_last_used_at = 100L };
  check "embedded seed project/workspace/epoch/claim"
    (Sqlite_store.upsert_project db ~id:"prj194" ~worktree:dir2 ()
     = Ok ()
    && Space_store.epoch_claim db "epoch194a" = Some "epoch194a"
    && Event_sequence.claim_owner db "agg194" "ownerA");
  let _srv2 = start_server fam_duck fam_sock 64 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" fam_sock;
  check "daemon workspace get = embedded row"
    (match Workspace_store.get db "ws194" with
     | Some r ->
         r.Duck_domain.ws_provider = "local" && r.ws_created_at = 100L
     | None -> false);
  check "daemon workspace get missing absent"
    (Workspace_store.get db "ws_missing" = None);
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws194"; ws_provider = "remote";
      ws_binding = Some "bind194"; ws_created_at = 999L;
      ws_last_used_at = 200L };
  check "daemon workspace upsert preserves created (keyed read)"
    (match Workspace_store.get db "ws194" with
     | Some r ->
         r.Duck_domain.ws_provider = "remote" && r.ws_created_at = 100L
     | None -> false);
  check "daemon space epoch_claim stored wins (composite key)"
    (Space_store.epoch_claim db "epoch194b" = Some "epoch194a");
  check "daemon event_sequence owner/latest keyed"
    (Event_sequence.owner db "agg194" = Some "ownerA"
    && Event_sequence.latest_seq db "agg194" = None
    && Sqlite_store.event_latest_seq db "agg194" = None);
  check "daemon exists probes keyed"
    (Sqlite_store.exists db "project" "prj194" = Ok true
    && Sqlite_store.exists db "project" "prj_missing" = Ok false
    && Sqlite_store.exists db "workspace" "ws194" = Ok true
    && Sqlite_store.exists db "session_v2" "ses_missing"
       = Ok false);
  check "daemon fk refusal via row_get (worktree missing project)"
    (match
       Sqlite_store.worktree_create db ~project_id:"prj_missing"
         ~directory:"/tmp/wt194" ()
     with
     | Error _ -> true
     | Ok _ -> false);
  check "daemon credential_get missing absent"
    (Sqlite_store.credential_get db "cred_missing" = Ok None);
  check "daemon get_project keyed"
    (match Sqlite_store.get_project db "prj194" with
     | Ok (Some p) -> p.Sqlite_store.worktree = dir2
     | _ -> false);
  (* client helpers directly *)
  let call = Duck_client.call store_path fam_sock in
  check "client get_row hit/absent"
    (Duck_client.get_row call "workspace"
       Duck_db.workspace_columns [ ("id", Duck_db.Text "ws194") ]
     = Ok
         (Some
            [ Duck_db.Text "ws194"; Duck_db.Text "remote";
              Duck_db.Text "bind194"; Duck_db.Int 100L;
              Duck_db.Int 200L ])
    && Duck_client.get_row call "workspace"
         Duck_db.workspace_columns
         [ ("id", Duck_db.Text "nope") ]
       = Ok None);
  check "client get_many order/absent"
    (match
       Duck_client.get_many call "workspace"
         Duck_db.workspace_columns [ "id" ]
         [ [ Duck_db.Text "ws194" ]; [ Duck_db.Text "nope" ];
           [ Duck_db.Text "ws194" ] ]
         Duck_domain.workspace_row_of_cells
     with
     | Ok [ Some a; None; Some b ] -> a = b
     | _ -> false);
  check "client get missing table creates then absent"
    (Duck_client.get_row call "fresh194" [ "id"; "v" ]
       [ ("id", Duck_db.Text "x") ]
     = Ok None
    && Duck_client.get_rows_many call "fresh194" [ "id"; "v" ]
         [ "id" ] [ [ Duck_db.Text "x" ] ]
       = Ok [ None ]);
  check "client fk hit/miss"
    (Duck_client.fk call ~table:"worktree" ~column:"project_id"
       ~parent:"project" ~parent_columns:Duck_db.project_columns
       "prj194"
     = Ok ()
    && (match
          Duck_client.fk call ~table:"worktree"
            ~column:"project_id" ~parent:"project"
            ~parent_columns:Duck_db.project_columns "prj_missing"
        with
        | Error e -> e.Duck_db.kind = Duck_db.Other_error
        | Ok () -> false));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded reread after daemon writes"
    (match Workspace_store.get db "ws194" with
     | Some r -> r.Duck_domain.ws_provider = "remote"
     | None -> false);
  Printf.printf "phase194 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

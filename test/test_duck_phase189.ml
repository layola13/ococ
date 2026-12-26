(* Phase 189: ococ thin-client unnamed-family tail audit:
   space_store, permission_saved, machine_link persistence
   (machine rows + kv invitations), Mcp_resilience.prune and
   Video_generation.finish (direct kv touches), plus
   Sqlite_store.transaction / open_store legacy import.
   OPENCODE_DUCK_DAEMON=<socket> routes them through the
   frame protocol; unset (or empty) keeps the embedded
   path.  A set-but-unreachable or wrong-db daemon is an
   explicit stderr error with the embedded shapes kept
   and NO silent fallback to the embedded file.
   Synthetic data only (synthetic keys, no real secrets). *)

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
      (Printf.sprintf "duck189-%s-%d" label (Unix.getpid ()))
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

let raw_call sock op args =
  let client = Duck_serve.connect sock in
  ignore (Duck_serve.call client "hello" [ "1" ]);
  let r = Duck_serve.call client op args in
  (try ignore (Duck_serve.call client "close" [])
   with Unix.Unix_error _ -> ());
  (try Duck_serve.close_client client with Unix.Unix_error _ -> ());
  r

let raw_rows sock table =
  match raw_call sock "row_list" [ table ] with
  | Ok (n :: ncols :: rest) -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols when List.length rest = n * ncols ->
          let rec take k acc = function
            | [] -> (List.rev acc, [])
            | x :: xs ->
                if k = 0 then (List.rev acc, x :: xs)
                else take (k - 1) (x :: acc) xs
          in
          let rec rows acc fields =
            if fields = [] then List.rev acc
            else
              let row, rest = take ncols [] fields in
              rows (row :: acc) rest
          in
          rows [] rest
      | _ -> [])
  | _ -> []

let raw_has sock table col_idx value =
  List.exists
    (fun row -> List.nth_opt row col_idx = Some ("T" ^ value))
    (raw_rows sock table)

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in ic)
    (fun () -> really_input_string ic (in_channel_length ic))

let is_error = function Error _ -> true | Ok _ -> false

let space_row space key value revision =
  { Duck_domain.sp_space = space; sp_key = key; sp_value = value;
    sp_revision = revision }

let perm_row id project created =
  { Duck_domain.p_id = id; p_project_id = project;
    p_action = "allow"; p_resource = "synthetic";
    p_created = created; p_updated = created }

let () =
  let dir = tmpdir "main" in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let sock = Filename.concat dir "duck.sock" in
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  check "default embedded project seed"
    (Sqlite_store.upsert_project db ~id:"prj189" ~worktree:dir ()
     = Ok ());
  check "default embedded space epoch/write/meta/data"
    (Space_store.epoch_claim db "epoch189a" = Some "epoch189a"
    && Space_store.epoch_claim db "epoch189b" = Some "epoch189a"
    && (Space_store.write_batch db
          [ space_row "sp189" "k1" (Some "v1") 1L;
            space_row "sp189" "k2" None 2L ];
        List.map
          (fun r -> r.Duck_domain.sp_key)
          (Space_store.data_rows db)
        = [ "k1"; "k2" ]
        && List.assoc_opt "epoch" (Space_store.meta_rows db)
           = Some (Some "epoch189a")));
  Permission_saved.insert_ignore db (perm_row "perm189a" "prj189" 100L);
  check "default embedded permission insert/list"
    (List.map
       (fun r -> r.Duck_domain.p_id)
       (Permission_saved.list db "prj189")
     = [ "perm189a" ]);
  (* daemon up: the unnamed families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon space epoch claim stored wins + persist"
    (Space_store.epoch_claim db "epoch189c" = Some "epoch189a"
    && (Space_store.persist_epoch db "epoch189d";
        Space_store.epoch_claim db "epoch189e" = Some "epoch189d"
        && raw_has sock "space" 1 "epoch"));
  Space_store.write_batch db
    [ space_row "sp189" "k1" (Some "v1b") 3L;
      space_row "sp189" "k3" None 5L;
      space_row "sp189" "k4" None 7L;
      space_row "sp189b" "k1" (Some "other") 1L ];
  check "daemon space write_batch/data order/meta"
    (List.map
       (fun r ->
         (r.Duck_domain.sp_space, r.sp_key, r.sp_value))
       (Space_store.data_rows db)
     = [ ("sp189", "k2", None); ("sp189", "k1", Some "v1b");
         ("sp189", "k3", None); ("sp189", "k4", None);
         ("sp189b", "k1", Some "other") ]
    && raw_has sock "space" 2 "v1b");
  Space_store.purge db ~space:"sp189" ~highest:5;
  check "daemon space purge tombstones + floor meta"
    (List.map
       (fun r -> (r.Duck_domain.sp_space, r.sp_key))
       (Space_store.data_rows db)
     = [ ("sp189", "k1"); ("sp189", "k4"); ("sp189b", "k1") ]
    && List.assoc_opt "floor:sp189" (Space_store.meta_rows db)
       = Some (Some "5"));
  Permission_saved.insert_ignore db (perm_row "perm189b" "prj189" 200L);
  Permission_saved.insert_ignore db
    { (perm_row "perm189b" "prj189" 300L) with
      Duck_domain.p_action = "deny" };
  Permission_saved.insert_ignore db
    (perm_row "perm189bad" "prj_missing" 400L);
  check "daemon permission insert-ignore order + fk dropped"
    (List.map
       (fun r -> (r.Duck_domain.p_id, r.p_action))
       (Permission_saved.list db "prj189")
     = [ ("perm189a", "allow"); ("perm189b", "allow") ]
    && raw_has sock "permission" 0 "perm189b"
    && not (raw_has sock "permission" 0 "perm189bad"));
  Permission_saved.update db ~id:"perm189b" ~action:"deny"
    ~resource:"synthetic2";
  check "daemon permission update preserves created"
    (match Permission_saved.list db "prj189" with
     | [ _; r ] ->
         r.Duck_domain.p_action = "deny"
         && r.p_resource = "synthetic2" && r.p_created = 200L
         && r.p_updated > 200L
     | _ -> false);
  Permission_saved.remove db "perm189a";
  check "daemon permission remove"
    (List.map
       (fun r -> r.Duck_domain.p_id)
       (Permission_saved.list db "prj189")
     = [ "perm189b" ]
    && not (raw_has sock "permission" 0 "perm189a"));
  (* machine: invite/join/remove + attach reload, all daemon *)
  let identity = Option.get (Machine_link.identity_generate ()) in
  let registry = Machine_link.make_registry identity in
  Machine_link.attach_db registry db;
  let join_text, _expires =
    match
      Machine_link.invite registry ~name:"box189"
        ~reach:[ Json.Object [ ("type", Json.String "iroh") ] ]
        ~replace:false
    with
    | Ok value -> value
    | Error _ -> failwith "invite"
  in
  let decoded = Option.get (Machine_link.Join.decode join_text) in
  check "daemon machine invite row + kv invitation landed"
    (raw_has sock "machine" 0 "box189"
    && raw_has sock "kv" 0 "machine.invite:box189");
  let registry2 = Machine_link.make_registry identity in
  Machine_link.attach_db registry2 db;
  check "daemon machine attach reloads known + invitation"
    (Machine_link.known registry2 "box189"
    && not (Machine_link.is_paired registry2 "box189"));
  let synthetic_key = String.make 32 'K' in
  check "daemon machine join spends invite + persists key"
    (Machine_link.join registry2 ~secret:decoded.secret
       ~key:synthetic_key
     = Some "box189"
    && Machine_link.is_paired registry2 "box189"
    && not (raw_has sock "kv" 0 "machine.invite:box189")
    && List.exists
         (fun row ->
           List.nth_opt row 0 = Some "Tbox189"
           && List.nth_opt row 1
              = Some
                  ("T" ^ Machine_link.base64url_encode synthetic_key))
         (raw_rows sock "machine"));
  let registry3 = Machine_link.make_registry identity in
  Machine_link.attach_db registry3 db;
  check "daemon machine attach reloads paired key"
    (Machine_link.is_paired registry3 "box189"
    && Machine_link.identify registry3 synthetic_key
       = Some "box189");
  check "daemon machine remove deletes row"
    (Machine_link.remove registry3 "box189"
    && not (raw_has sock "machine" 0 "box189"));
  (* mcp prune: direct kv touch *)
  Kv.set db "mcp/tools/stale189"
    (Json.Object [ ("tools", Json.Array []) ]);
  Kv.set db "mcp/tools/fresh189"
    (Json.Object
       [ ("updated", Json.Number "9999999999999");
         ("tools", Json.Array []) ]);
  Mcp_resilience.prune db;
  check "daemon mcp prune drops unstamped, keeps fresh"
    (Kv.get db "mcp/tools/stale189" = None
    && Kv.get db "mcp/tools/fresh189" <> None
    && not (raw_has sock "kv" 0 "mcp/tools/stale189"));
  (* video finish: conditional kv update *)
  let service =
    Video_generation.make_service ~db
      ~blob_dir:(Filename.concat dir "blobs")
  in
  let running =
    Video_generation.Running
      { remote = "remote189"; session_id = None; name = None;
        model = Json.Object []; location = Json.Object [];
        created = 1000 }
  in
  Kv.set db "video:vid189" (Video_generation.encode running);
  check "daemon video finish running -> completed once"
    (Video_generation.finish service "vid189" running
       (Video_generation.Completed_outcome []) 2000
    && not
         (Video_generation.finish service "vid189" running
            (Video_generation.Completed_outcome []) 3000)
    && raw_has sock "kv" 0 "video:vid189");
  (* transaction wrapper: inner ops daemon, no embedded hold *)
  check "daemon transaction runs inner family ops"
    (Sqlite_store.transaction db (fun () ->
         Space_store.write_batch db
           [ space_row "sp189" "ktx" (Some "tx") 9L ];
         42)
     = Ok 42
    && raw_has sock "space" 1 "ktx");
  (* concurrency: shared connection serialises the families *)
  let errors = ref 0 in
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            for j = 1 to 5 do
              Space_store.write_batch db
                [ space_row
                    ("spt189-" ^ string_of_int i)
                    ("k" ^ string_of_int j) (Some "v")
                    (Int64.of_int j) ];
              if Permission_saved.list db "prj189" = [] then
                incr errors;
              if Space_store.meta_rows db = [] then incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "daemon 8-thread space/permission"
    (!errors = 0
    && List.length
         (List.filter
            (fun r ->
              String.length r.Duck_domain.sp_space >= 6
              && String.sub r.sp_space 0 6 = "spt189")
            (Space_store.data_rows db))
       = 40);
  (* unreachable: explicit shapes, no embedded fallback *)
  Kv.daemon_disconnect ();
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable space shapes"
    (Space_store.epoch_claim db "epoch189evil" = None
    && Space_store.meta_rows db = []
    && Space_store.data_rows db = []);
  Space_store.persist_epoch db "epoch189evil";
  Space_store.write_batch db
    [ space_row "sp189" "kevil" (Some "evil") 99L ];
  Space_store.purge db ~space:"sp189" ~highest:99;
  Permission_saved.insert_ignore db
    (perm_row "perm189evil" "prj189" 500L);
  Permission_saved.update db ~id:"perm189b" ~action:"evil"
    ~resource:"evil";
  Permission_saved.remove db "perm189b";
  check "unreachable permission list empty"
    (Permission_saved.list db "prj189" = []);
  let registry_evil = Machine_link.make_registry identity in
  Machine_link.attach_db registry_evil db;
  let _ =
    Machine_link.invite registry_evil ~name:"box189evil"
      ~reach:[ Json.Object [ ("type", Json.String "iroh") ] ]
      ~replace:false
  in
  check "unreachable machine attach empty, invite not persisted"
    (not (Machine_link.known registry_evil "box189"));
  Mcp_resilience.prune db;
  check "unreachable video finish refused"
    (not
       (Video_generation.finish service "vid189" running
          (Video_generation.Completed_outcome []) 4000));
  let ran = ref false in
  check "unreachable transaction refused, callback not run"
    (is_error
       (Sqlite_store.transaction db (fun () ->
            ran := true;
            1))
    && not !ran);
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable"
    (Space_store.epoch_claim db "epoch189x" = Some "epoch189d"
    && List.map
         (fun r -> (r.Duck_domain.p_id, r.p_action))
         (Permission_saved.list db "prj189")
       = [ ("perm189b", "deny") ]
    && Kv.get db "mcp/tools/fresh189" <> None
    && (match Kv.get db "video:vid189" with
        | Some json ->
            Json.find "status" json = Some (Json.String "completed")
        | None -> false));
  let registry_embedded = Machine_link.make_registry identity in
  Machine_link.attach_db registry_embedded db;
  check "embedded machine has no evil invite"
    (not (Machine_link.known registry_embedded "box189evil"));
  (* open_store under daemon: no legacy import into duck file *)
  let legacy_path = Filename.concat dir "legacy.db" in
  let oc = open_out_bin legacy_path in
  output_string oc "synthetic not a sqlite file";
  close_out oc;
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "daemon open_store skips legacy import"
    (match Sqlite_store.open_store legacy_path with
     | Ok _ -> not (Sys.file_exists (legacy_path ^ ".duck"))
     | Error _ -> false);
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  Space_store.write_batch db
    [ space_row "sp189" "kwrong" (Some "wrong") 100L ];
  Permission_saved.insert_ignore db
    (perm_row "perm189wrong" "prj189" 600L);
  let registry_wrong = Machine_link.make_registry identity in
  Machine_link.attach_db registry_wrong db;
  let _ =
    Machine_link.invite registry_wrong ~name:"box189wrong"
      ~reach:[ Json.Object [ ("type", Json.String "iroh") ] ]
      ~replace:false
  in
  Mcp_resilience.prune db;
  check "wrong-db unnamed families refused"
    (Space_store.epoch_claim db "epoch189wrong" = None
    && Space_store.data_rows db = []
    && Permission_saved.list db "prj189" = []
    && not (Machine_link.known registry_wrong "box189")
    && not
         (Video_generation.finish service "vid189" running
            (Video_generation.Completed_outcome []) 5000)
    && is_error (Sqlite_store.transaction db (fun () -> 1)));
  check "wrong-db writes never landed"
    (not (raw_has wrong_sock "space" 1 "kwrong")
    && not (raw_has wrong_sock "permission" 0 "perm189wrong")
    && not (raw_has wrong_sock "machine" 0 "box189wrong")
    && not (raw_has wrong_sock "kv" 0 "machine.invite:box189wrong"));
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db"
    (Space_store.epoch_claim db "epoch189y" = Some "epoch189d"
    && Kv.get db "mcp/tools/fresh189" <> None);
  (* restart reconnect on a fresh store *)
  let store3_path = Filename.concat dir "three.db" in
  let duck3_path = store3_path ^ ".duck" in
  let sock3 = Filename.concat dir "duck3.sock" in
  let db3 =
    match Sqlite_store.open_store store3_path with
    | Ok db -> db
    | Error _ -> failwith "open_store3"
  in
  ignore
    (Sqlite_store.upsert_project db3 ~id:"prj189" ~worktree:dir ());
  let _srv3 = start_server duck3_path sock3 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock3;
  Space_store.write_batch db3
    [ space_row "sp189" "kthree" (Some "three") 1L ];
  Permission_saved.insert_ignore db3
    (perm_row "perm189three" "prj189" 100L);
  check "second daemon space+permission write"
    (List.map
       (fun r -> r.Duck_domain.sp_key)
       (Space_store.data_rows db3)
     = [ "kthree" ]
    && List.length (Permission_saved.list db3 "prj189") = 1);
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock3)));
  let _srv4 = start_server duck3_path sock3 max_int in
  check "reconnect to restarted daemon"
    (List.map
       (fun r -> r.Duck_domain.sp_key)
       (Space_store.data_rows db3)
     = [ "kthree" ]
    && List.length (Permission_saved.list db3 "prj189") = 1);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

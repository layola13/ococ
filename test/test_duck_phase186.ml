(* Phase 186: ococ thin-client codemode, project and
   save_session journal batch over the daemon.
   OPENCODE_DUCK_DAEMON=<socket> routes Codemode_repl_store
   (session/blob/blob_ref rows plus delete_persisted/fork/
   release_from), the project family (Sqlite_store
   upsert/get_project + exists, Project_store
   ensure/ensure_global/ensure_owner/insert_ignore_full/
   all_id_worktree/get/commands/remove cascade,
   Project_directory_store) and Sqlite_store.save_session
   (session row + message/part/asset/blob_ref journal batch
   in one daemon transaction) through the frame protocol;
   unset (or empty) keeps the embedded path.  A
   set-but-unreachable or wrong-db daemon is an explicit
   stderr error with the embedded shapes kept and NO silent
   fallback to the embedded file.  Synthetic data only. *)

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

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck186-%d" (Unix.getpid ()))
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

let location dir =
  { Sqlite_store.project_id = "prj186"; directory = dir;
    slug = "p186"; version = "2.5.1"; workspace_id = None;
    path = None }

let cm_session session_id seq =
  { Duck_domain.crs_session_id = session_id;
    crs_visible_seq = Int64.of_int seq;
    crs_root_blob = "root-" ^ session_id;
    crs_bytes = 7L; crs_metadata = Some "{}";
    crs_updated = 100L }

let cm_blob hash =
  { Duck_domain.crb_hash = hash; crb_bytes = 4L;
    crb_data = "data-" ^ hash }

let cm_ref session_id hash =
  { Duck_domain.crr_session_id = session_id; crr_hash = hash }

let pd_row project_id directory created =
  { Duck_domain.pd_project_id = project_id; pd_directory = directory;
    pd_type = Some "worktree"; pd_strategy = Some "git";
    pd_created = created }

let texts db session_id =
  match Sqlite_store.get_session db session_id with
  | Ok (Some s) -> List.map Message.text_of (Session.history s)
  | _ -> []

let () =
  let dir = tmpdir () in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let sock = Filename.concat dir "duck.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "default embedded project"
    (Sqlite_store.upsert_project db ~id:"prj186" ~worktree:dir ()
     = Ok ());
  check "default embedded create_session seed"
    (match
       Sqlite_store.create_session db ~id:"ses_seed"
         ~title:"seed" ~location:(location dir) ()
     with
     | Ok s -> s.Session.id = "ses_seed"
     | Error _ -> false);
  check "default embedded codemode commit/blob/ref"
    (Codemode_repl_store.session_commit db (cm_session "ses_seed" 3)
     = Ok ()
    && Codemode_repl_store.blob_put db (cm_blob "hash_seed") = Ok ()
    && Codemode_repl_store.blob_ref_put db
         (cm_ref "ses_seed" "hash_seed")
       = Ok ());
  Project_directory_store.upsert db (pd_row "prj186" "/tmp/pd_seed" 100L);
  check "default embedded project_directory list"
    (List.map
       (fun r -> r.Duck_domain.pd_directory)
       (Project_directory_store.list db "prj186")
     = [ "/tmp/pd_seed" ]);
  let save_seed = Session.create ~title:"seed save" "ses_save" in
  Session.add_user save_seed ~id:"msg_s1" "seed one";
  Session.add_assistant save_seed "seed two";
  check "default embedded save_session"
    (match
       Sqlite_store.save_session db ~location:(location dir)
         save_seed
     with
     | Ok _ -> texts db "ses_save" = [ "seed one"; "seed two" ]
     | Error _ -> false);
  (* daemon up: three families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  (* codemode family *)
  check "daemon codemode sees embedded seed"
    ((match Codemode_repl_store.session_get db "ses_seed" with
      | Some r -> r.Duck_domain.crs_visible_seq = 3L
      | None -> false)
    && List.length (Codemode_repl_store.session_list db) = 1
    && Codemode_repl_store.blob_get db "hash_seed" <> None
    && List.map
         (fun r -> r.Duck_domain.crr_hash)
         (Codemode_repl_store.blob_ref_list_session db "ses_seed")
       = [ "hash_seed" ]);
  check "daemon codemode commit monotonic + put"
    (Codemode_repl_store.session_commit db (cm_session "ses_seed" 2)
     = Ok ()
    && (match Codemode_repl_store.session_get db "ses_seed" with
        | Some r -> r.Duck_domain.crs_visible_seq = 3L
        | None -> false)
    && Codemode_repl_store.session_commit db (cm_session "ses_seed" 5)
       = Ok ()
    && (match Codemode_repl_store.session_get db "ses_seed" with
        | Some r -> r.Duck_domain.crs_visible_seq = 5L
        | None -> false)
    && raw_has sock "codemode_repl_session" 0 "ses_seed");
  check "daemon codemode blob put/list/delete"
    (Codemode_repl_store.blob_put db (cm_blob "hash_a") = Ok ()
    && Codemode_repl_store.blob_put db
         { (cm_blob "hash_a") with Duck_domain.crb_data = "v2" }
       = Ok ()
    && (match Codemode_repl_store.blob_get db "hash_a" with
        | Some r -> r.Duck_domain.crb_data = "v2"
        | None -> false)
    && List.map
         (fun r -> r.Duck_domain.crb_hash)
         (Codemode_repl_store.blob_list db)
       = [ "hash_a"; "hash_seed" ]
    && (match Codemode_repl_store.blob_delete db "hash_a" with Ok _ -> true | Error _ -> false)
    && Codemode_repl_store.blob_get db "hash_a" = None);
  check "daemon codemode blob_ref ignore-dup + FK ghost"
    (Codemode_repl_store.blob_ref_put db (cm_ref "ses_seed" "hash_seed")
     = Ok ()
    && List.length
         (Codemode_repl_store.blob_ref_list_session db "ses_seed")
       = 1
    && (match
          Codemode_repl_store.blob_ref_put db
            (cm_ref "ses_ghost" "hash_seed")
        with
        | Error _ -> true
        | Ok () -> false)
    && (match
          Codemode_repl_store.session_commit db
            (cm_session "ses_ghost" 1)
        with
        | Error _ -> true
        | Ok () -> false)
    && not (raw_has sock "codemode_repl_session" 0 "ses_ghost"));
  check "daemon codemode fork shares snapshot+refs"
    (ignore
       (Sqlite_store.create_session db ~id:"ses_fork"
          ~location:(location dir) ());
     Codemode_repl_store.fork db ~source_id:"ses_seed"
       ~target_id:"ses_fork" ~through_seq:5;
     (match Codemode_repl_store.session_get db "ses_fork" with
      | Some r -> r.Duck_domain.crs_visible_seq = 5L
      | None -> false)
     && List.map
          (fun r -> r.Duck_domain.crr_hash)
          (Codemode_repl_store.blob_ref_list_session db "ses_fork")
        = [ "hash_seed" ]);
  check "daemon codemode release_from drops at/after seq"
    (not
       (Codemode_repl_store.release_from db ~session_id:"ses_fork"
          ~seq:6)
    && Codemode_repl_store.session_get db "ses_fork" <> None
    && Codemode_repl_store.release_from db ~session_id:"ses_fork"
         ~seq:5
    && Codemode_repl_store.session_get db "ses_fork" = None
    && Codemode_repl_store.blob_ref_list_session db "ses_fork" = []
    && Codemode_repl_store.blob_get db "hash_seed" <> None);
  check "daemon codemode delete_persisted GCs unreferenced"
    (ignore (Codemode_repl_store.blob_put db (cm_blob "hash_orphan"));
     Codemode_repl_store.delete_persisted db ~session_id:"ses_seed";
     Codemode_repl_store.session_get db "ses_seed" = None
     && Codemode_repl_store.blob_ref_list_session db "ses_seed" = []
     && Codemode_repl_store.blob_get db "hash_seed" = None
     && Codemode_repl_store.blob_get db "hash_orphan" = None);
  check "daemon codemode session_delete"
    (Codemode_repl_store.session_put db (cm_session "ses_seed" 1)
     = Ok ()
    && (match Codemode_repl_store.session_delete db "ses_seed" with Ok _ -> true | Error _ -> false)
    && Codemode_repl_store.session_get db "ses_seed" = None);
  (* project family *)
  check "daemon project upsert/get + conflict keeps worktree"
    (Sqlite_store.upsert_project db ~id:"prj_a" ~worktree:"/tmp/a"
       ~vcs:"git" ~name:"A" ()
     = Ok ()
    && Sqlite_store.upsert_project db ~id:"prj_a"
         ~worktree:"/tmp/other" ~vcs:"hg" ()
       = Ok ()
    && (match Sqlite_store.get_project db "prj_a" with
        | Ok (Some p) ->
            p.Sqlite_store.worktree = "/tmp/a" && p.vcs = Some "hg"
            && p.name = Some "A"
        | _ -> false)
    && raw_has sock "project" 0 "prj_a"
    && Sqlite_store.exists db "project" "prj_a" = Ok true
    && Sqlite_store.exists db "project" "prj_nope" = Ok false);
  check "daemon project ensure/global/owner/insert_ignore_full"
    (Project_store.ensure_result db ~id:"prj_b" ~worktree:"/tmp/b"
     = Ok ()
    && Project_store.ensure_result db ~id:"prj_b"
         ~worktree:"/tmp/changed"
       = Ok ()
    && (match Project_store.get db "prj_b" with
        | Some r -> r.Duck_domain.pr_worktree = "/tmp/b"
        | None -> false)
    && (match
          Project_store.ensure_global db ~id:"prj_g"
            ~worktree:"/tmp/g" ~now:4242
        with
        | Ok () -> (
            match Project_store.get db "prj_g" with
            | Some r -> r.Duck_domain.pr_active = 4242L
            | None -> false)
        | Error _ -> false)
    && (match
          Project_store.ensure_owner db ~id:"prj_o"
            ~worktree:"/tmp/o" ~vcs:(Some "git")
            ~time_active:"777"
        with
        | Ok () -> (
            match Project_store.get db "prj_o" with
            | Some r ->
                r.Duck_domain.pr_vcs = Some "git"
                && r.pr_active = 777L
            | None -> false)
        | Error _ -> false)
    && (match
          Project_store.insert_ignore_full db ~id:(Some "prj_f")
            ~worktree:(Some "/tmp/f") ~vcs:None ~name:(Some "F")
            ~icon_url:None ~icon_url_override:None
            ~icon_color:None ~time_created:(Some "10")
            ~time_updated:(Some "11") ~time_initialized:None
            ~time_active:(Some "12") ~sandboxes:None
            ~commands:(Some "{\"start\":\"run\"}")
        with
        | Ok () ->
            Project_store.commands db "prj_f"
            = Some "{\"start\":\"run\"}"
        | Error _ -> false)
    && List.mem ("prj_f", "/tmp/f")
         (Project_store.all_id_worktree db));
  check "daemon project_directory upsert/list/get/remove + FK"
    (Project_directory_store.upsert db (pd_row "prj_a" "/tmp/pd1" 200L);
     Project_directory_store.upsert db
       { (pd_row "prj_a" "/tmp/pd1" 999L) with
         Duck_domain.pd_strategy = Some "copy" };
     Project_directory_store.insert_ignore db
       (pd_row "prj_a" "/tmp/pd2" 300L);
     Project_directory_store.insert_ignore db
       (pd_row "prj_a" "/tmp/pd2" 888L);
     Project_directory_store.upsert db
       (pd_row "prj_ghost" "/tmp/pd_ghost" 1L);
     List.map
       (fun r -> r.Duck_domain.pd_directory)
       (Project_directory_store.list db "prj_a")
     = [ "/tmp/pd2"; "/tmp/pd1" ]
     && (match Project_directory_store.get db "prj_a" "/tmp/pd1" with
         | Some r ->
             r.Duck_domain.pd_created = 200L
             && r.pd_strategy = Some "copy"
         | None -> false)
     && (match Project_directory_store.get db "prj_a" "/tmp/pd2" with
         | Some r -> r.Duck_domain.pd_created = 300L
         | None -> false)
     && not (raw_has sock "project_directory" 1 "/tmp/pd_ghost")
     && Project_directory_store.remove db "prj_a" "/tmp/pd2"
     && not (Project_directory_store.remove db "prj_a" "/tmp/pd2"));
  check "daemon project remove cascades session/env/pd"
    (ignore
       (Sqlite_store.upsert_project db ~id:"prj_del"
          ~worktree:"/tmp/del" ());
     ignore
       (Sqlite_store.create_session db ~id:"ses_del"
          ~location:
            { (location dir) with
              Sqlite_store.project_id = "prj_del" }
          ());
     ignore
       (Env_secret_store.set_preserving db
          { Duck_domain.es_id = "es_del"; es_name = "FAKE_DEL";
            es_scope = "project"; es_scope_key = "prj_del";
            es_project_id = Some "prj_del";
            es_value = "fake-val-del"; es_created = 1L;
            es_updated = 1L });
     Project_directory_store.upsert db (pd_row "prj_del" "/tmp/pd_del" 1L);
     Project_store.remove db "prj_del";
     Project_store.get db "prj_del" = None
     && not (raw_has sock "session_v2" 0 "ses_del")
     && not (raw_has sock "env_secret" 0 "es_del")
     && not (raw_has sock "project_directory" 1 "/tmp/pd_del")
     && Project_store.get db "prj186" <> None);
  (* save_session journal batch *)
  let dsave = Session.create ~title:"daemon save" "ses_dsave" in
  Session.add_user dsave ~id:"msg_d1" "daemon one";
  Session.add_assistant dsave "daemon two";
  Session.add_user dsave ~id:"msg_d3" "daemon three";
  check "daemon save_session lands session+history batch"
    (match
       Sqlite_store.save_session db ~location:(location dir) dsave
     with
     | Ok _ ->
         raw_has sock "session_v2" 0 "ses_dsave"
         && raw_has sock "session_message" 0 "msg_d1"
         && texts db "ses_dsave"
            = [ "daemon one"; "daemon two"; "daemon three" ]
     | Error _ -> false);
  Session.add_user dsave ~id:"msg_d4" "daemon four";
  check "daemon save_session append-one sync"
    (match Sqlite_store.save_session db dsave with
     | Ok _ ->
         texts db "ses_dsave"
         = [ "daemon one"; "daemon two"; "daemon three";
             "daemon four" ]
         && Sqlite_store.message_seq db "ses_dsave" "msg_d4" = Some 3
     | Error _ -> false);
  let history = Session.history dsave in
  let mid = List.nth history 1 in
  dsave.Session.messages_rev <-
    List.rev
      (List.map
         (fun m ->
           if Message.id m = Message.id mid then
             Message.assistant ~id:(Message.id mid) ~agent:"build"
               ~model:
                 { Message.id = "model186"; providerID = "prov186";
                   variant = None }
               [ Message.Text
                   { text = "daemon two edited"; native = None } ]
           else m)
         history);
  check "daemon save_session edit-one sync + parts"
    (match Sqlite_store.save_session db dsave with
     | Ok _ ->
         texts db "ses_dsave"
         = [ "daemon one"; "daemon two edited"; "daemon three";
             "daemon four" ]
         && List.length
              (Session_part_store.list_message db (Message.id mid))
            = 1
     | Error _ -> false);
  dsave.Session.messages_rev <-
    List.rev
      (List.filter
         (fun m -> Message.id m <> "msg_d3")
         (Session.history dsave));
  check "daemon save_session delete-one sync"
    (match Sqlite_store.save_session db dsave with
     | Ok _ ->
         texts db "ses_dsave"
         = [ "daemon one"; "daemon two edited"; "daemon four" ]
         && Sqlite_store.message_seq db "ses_dsave" "msg_d4"
            = Some 2
         && not (raw_has sock "session_message" 0 "msg_d3")
     | Error _ -> false);
  let dup = Session.create ~title:"dup" "ses_dup" in
  dup.Session.messages_rev <-
    [ Message.user ~id:"msg_dup" "second";
      Message.user ~id:"msg_dup" "first" ];
  check "daemon save_session duplicate ids refused atomically"
    ((match
        Sqlite_store.save_session db ~location:(location dir) dup
      with
      | Error _ -> true
      | Ok _ -> false)
    && not (raw_has sock "session_message" 0 "msg_dup")
    && not (raw_has sock "session_v2" 0 "ses_dup"));
  let foreign = Session.create ~title:"foreign" "ses_foreign" in
  Session.add_user foreign ~id:"msg_d1" "foreign copy";
  Session.add_user foreign ~id:"msg_f2" "foreign own";
  check "daemon save_session foreign id wholesale, owner intact"
    (match
       Sqlite_store.save_session db ~location:(location dir) foreign
     with
     | Ok _ ->
         texts db "ses_foreign" = [ "foreign copy"; "foreign own" ]
         && List.mem "daemon one" (texts db "ses_dsave")
     | Error _ -> false);
  (* media save: blob_ref/asset second phase in the batch *)
  let blob_dir = Filename.concat dir "blobs" in
  Sqlite_store.set_media_blob db ~enabled:true
    ~blob_dir:(Some blob_dir);
  let png_b64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="
  in
  let media = Session.create ~title:"media" "ses_media" in
  media.Session.messages_rev <-
    [ Message.User
        { base = Message.base ~id:"msg_media" (); text = "look";
          files =
            Some
              [ Message.Object
                  [ ("data", Message.String png_b64);
                    ("mime", Message.String "image/png");
                    ("name", Message.String "pic.png") ] ];
          agents = None; skills = None } ];
  check "daemon save_session media lands blob_ref + asset"
    (match
       Sqlite_store.save_session db ~location:(location dir) media
     with
     | Ok _ ->
         raw_has sock "blob_ref_v2" 1 "msg_media"
         && raw_has sock "session_asset" 2 "msg_media"
     | Error _ -> false);
  media.Session.messages_rev <- [];
  check "daemon save_session media truncate releases refs/assets"
    (match Sqlite_store.save_session db media with
     | Ok _ ->
         not (raw_has sock "session_message" 0 "msg_media")
         && not (raw_has sock "blob_ref_v2" 1 "msg_media")
         && not (raw_has sock "session_asset" 2 "msg_media")
     | Error _ -> false);
  let big = Session.create ~title:"big" "ses_big" in
  big.Session.messages_rev <-
    [ Message.user ~id:"msg_big"
        (String.make (17 * 1024 * 1024) 'x') ];
  check "daemon save_session over-cell refused, nothing lands"
    ((match
        Sqlite_store.save_session db ~location:(location dir) big
      with
      | Error _ -> true
      | Ok _ -> false)
    && not (raw_has sock "session_message" 0 "msg_big")
    && not (raw_has sock "session_v2" 0 "ses_big"));
  (* concurrent writers: codemode blobs + projects + saves *)
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            ignore
              (Codemode_repl_store.blob_put db
                 (cm_blob (Printf.sprintf "hash_t%d" i)));
            ignore
              (Project_store.ensure_result db
                 ~id:(Printf.sprintf "prj_t%d" i)
                 ~worktree:"/tmp/t");
            let s =
              Session.create
                (Printf.sprintf "ses_t%d" i)
            in
            Session.add_user s
              ~id:(Printf.sprintf "msg_t%d" i)
              "concurrent save";
            ignore
              (Sqlite_store.save_session db
                 ~location:(location dir) s))
          ())
  in
  List.iter Thread.join threads;
  check "daemon concurrent codemode/project/save all land"
    (List.for_all
       (fun i ->
         Codemode_repl_store.blob_get db
           (Printf.sprintf "hash_t%d" i)
         <> None
         && Project_store.get db (Printf.sprintf "prj_t%d" i) <> None
         && texts db (Printf.sprintf "ses_t%d" i)
            = [ "concurrent save" ])
       (List.init 8 Fun.id));
  (* unreachable daemon: shapes kept, no silent fallback *)
  Kv.daemon_disconnect ();
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable codemode shapes"
    (Codemode_repl_store.session_get db "ses_seed" = None
    && Codemode_repl_store.session_list db = []
    && Codemode_repl_store.blob_get db "hash_t0" = None
    && Codemode_repl_store.blob_list db = []
    && Codemode_repl_store.blob_ref_list_session db "ses_seed" = []
    && (match
          Codemode_repl_store.session_commit db
            (cm_session "ses_seed" 9)
        with
        | Error _ -> true
        | Ok () -> false)
    && (match
          Codemode_repl_store.blob_put db (cm_blob "hash_unreach")
        with
        | Error _ -> true
        | Ok () -> false)
    && (match Codemode_repl_store.blob_delete db "hash_t0" with
        | Error _ -> true
        | Ok _ -> false)
    && (match
          Codemode_repl_store.blob_ref_put db
            (cm_ref "ses_seed" "hash_t0")
        with
        | Error _ -> true
        | Ok () -> false)
    && (match Codemode_repl_store.session_delete db "ses_seed" with
        | Error _ -> true
        | Ok _ -> false));
  Codemode_repl_store.delete_persisted db ~session_id:"ses_seed";
  Codemode_repl_store.fork db ~source_id:"ses_seed"
    ~target_id:"ses_fork" ~through_seq:99;
  check "unreachable codemode unit shapes"
    (not
       (Codemode_repl_store.release_from db ~session_id:"ses_seed"
          ~seq:0));
  check "unreachable project shapes"
    ((match
        Sqlite_store.upsert_project db ~id:"prj_unreach"
          ~worktree:"/tmp/u" ()
      with
      | Error _ -> true
      | Ok () -> false)
    && Sqlite_store.get_project db "prj186" = Ok None
    && Sqlite_store.exists db "project" "prj186" = Ok false
    && (match
          Project_store.ensure_result db ~id:"prj_unreach2"
            ~worktree:"/tmp/u"
        with
        | Error _ -> true
        | Ok () -> false)
    && (match
          Project_store.ensure_global db ~id:"prj_unreach3"
            ~worktree:"/tmp/u" ~now:1
        with
        | Error _ -> true
        | Ok () -> false)
    && Project_store.get db "prj186" = None
    && Project_store.all_id_worktree db = []
    && Project_store.commands db "prj_f" = None
    && Project_directory_store.list db "prj186" = []
    && Project_directory_store.get db "prj186" "/tmp/pd_seed" = None
    && not (Project_directory_store.remove db "prj186" "/tmp/pd_seed"));
  Project_directory_store.upsert db (pd_row "prj186" "/tmp/pd_unreach" 1L);
  Project_store.ensure db ~id:"prj_unreach4" ~worktree:"/tmp/u";
  Project_store.remove db "prj186";
  let usave = Session.create ~title:"unreach" "ses_usave" in
  Session.add_user usave ~id:"msg_usave" "never lands";
  check "unreachable save_session refused"
    (match
       Sqlite_store.save_session db ~location:(location dir) usave
     with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable, no ghost rows"
    (Project_store.get db "prj186" <> None
    && Project_store.get db "prj_unreach" = None
    && Project_directory_store.get db "prj186" "/tmp/pd_seed" <> None
    && Project_directory_store.get db "prj186" "/tmp/pd_unreach"
       = None
    && Codemode_repl_store.blob_get db "hash_unreach" = None
    && Codemode_repl_store.blob_get db "hash_t0" <> None
    && texts db "ses_usave" = []
    && texts db "ses_dsave"
       = [ "daemon one"; "daemon two edited"; "daemon four" ]);
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  check "wrong-db codemode/project/save refused"
    (Codemode_repl_store.blob_get db "hash_t0" = None
    && Project_store.get db "prj186" = None
    && (match
          Codemode_repl_store.blob_put db (cm_blob "hash_wrong")
        with
        | Error _ -> true
        | Ok () -> false)
    && (match
          Sqlite_store.upsert_project db ~id:"prj_wrong"
            ~worktree:"/tmp/w" ()
        with
        | Error _ -> true
        | Ok () -> false)
    && (match
          Sqlite_store.save_session db ~location:(location dir)
            usave
        with
        | Error _ -> true
        | Ok _ -> false));
  check "wrong-db writes never landed"
    (not (raw_has wrong_sock "codemode_repl_blob" 0 "hash_wrong")
    && not (raw_has wrong_sock "project" 0 "prj_wrong")
    && not (raw_has wrong_sock "session_message" 0 "msg_usave"));
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db"
    (Codemode_repl_store.blob_get db "hash_wrong" = None
    && Project_store.get db "prj_wrong" = None);
  (* restart reconnect on a second store *)
  let store2_path = Filename.concat dir "two.db" in
  let duck2_path = store2_path ^ ".duck" in
  let sock2 = Filename.concat dir "duck2.sock" in
  let db2 =
    match Sqlite_store.open_store store2_path with
    | Ok db -> db
    | Error _ -> failwith "open_store2"
  in
  ignore
    (Sqlite_store.upsert_project db2 ~id:"prj186" ~worktree:dir ());
  let two = Session.create ~title:"two" "ses_two" in
  Session.add_user two ~id:"msg_two" "two";
  ignore
    (Sqlite_store.save_session db2 ~location:(location dir) two);
  let _srv2 = start_server duck2_path sock2 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock2;
  check "second daemon codemode/project/save"
    (Codemode_repl_store.blob_put db2 (cm_blob "hash_two") = Ok ()
    && Project_store.get db2 "prj186" <> None
    && (Session.add_user two ~id:"msg_two2" "two again";
        match Sqlite_store.save_session db2 two with
        | Ok _ -> texts db2 "ses_two" = [ "two"; "two again" ]
        | Error _ -> false));
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock2)));
  let _srv3 = start_server duck2_path sock2 max_int in
  check "reconnect to restarted daemon"
    (Codemode_repl_store.blob_get db2 "hash_two" <> None
    && texts db2 "ses_two" = [ "two"; "two again" ]);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

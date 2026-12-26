(* Phase 185: ococ thin-client session child-table and
   job families over the daemon.  OPENCODE_DUCK_DAEMON=
   <socket> routes session_message (append/messages/
   get_message/update_message/delete_message/message_seq,
   get_session history, catch_up/unchecked asset sync),
   session_part, session_asset (store rows plus
   list/all_session_assets), session_inbox and job through
   the frame protocol (generic row ops + daemon
   transactions); unset (or empty) keeps the embedded
   path.  A set-but-unreachable or wrong-db daemon is an
   explicit stderr error with the embedded shapes kept
   and NO silent fallback to the embedded file.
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

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck185-%d" (Unix.getpid ()))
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
  { Sqlite_store.project_id = "prj185"; directory = dir;
    slug = "p185"; version = "2.5.1"; workspace_id = None;
    path = None }

let model =
  { Message.id = "model185"; providerID = "prov185"; variant = None }

let part_row message_id session_id ordinal data =
  { Duck_domain.sp_message_id = message_id; sp_session_id = session_id;
    sp_ordinal = ordinal; sp_type = "text"; sp_call_id = None;
    sp_created = 100L; sp_updated = 100L; sp_data = data }

let asset_row id session_id message_id =
  { Duck_domain.sa_id = id; sa_session_id = session_id;
    sa_message_id = message_id; sa_seq = 0L; sa_position = 0L;
    sa_call_id = None; sa_source = "user"; sa_type = "image";
    sa_mime = "image/png"; sa_name = Some "pic.png";
    sa_key = "sha256:deadbeef"; sa_blob_id = None; sa_path = None;
    sa_environment_id = None; sa_bytes = Some 3L; sa_width = None;
    sa_height = None; sa_duration_ms = None; sa_text = None;
    sa_created = 100L; sa_updated = 100L }

let inbox_row id session_id type_ seq =
  { Duck_domain.si_id = id; si_session_id = session_id; si_type = type_;
    si_payload = "{}"; si_delivery = "queue"; si_wake = false;
    si_enqueued_seq = seq; si_created = 100L }

let job_row notification_id session_id created =
  { Duck_domain.jb_notification_id = notification_id;
    jb_id = "job_" ^ notification_id; jb_session_id = session_id;
    jb_child_session_id = None; jb_kind = "bash";
    jb_title = Some "t"; jb_status = "running"; jb_output = None;
    jb_error = None; jb_recovery = "none"; jb_created = created;
    jb_updated = created }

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
    (Sqlite_store.upsert_project db ~id:"prj185" ~worktree:dir ()
     = Ok ());
  check "default embedded create_session seed"
    (match
       Sqlite_store.create_session db ~id:"ses_seed"
         ~title:"seed" ~location:(location dir) ()
     with
     | Ok s -> s.Session.id = "ses_seed"
     | Error _ -> false);
  check "default embedded append user seed"
    (Sqlite_store.append_message db "ses_seed"
       (Message.user ~id:"msg_seed" "seed hello")
     = Ok 0);
  check "default embedded part insert"
    (Session_part_store.insert db
       (part_row "msg_seed" "ses_seed" 7 "{\"type\":\"text\",\"text\":\"seed part\"}")
     = Ok ());
  check "default embedded asset put"
    (Session_asset_store.put db
       (asset_row "asset_seed" "ses_seed" "msg_seed")
     = Ok ());
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_seed" "ses_seed" "user" 1);
  check "default embedded inbox list"
    (List.map
       (fun r -> r.Duck_domain.si_id)
       (Session_inbox_store.list_all db)
     = [ "inbox_seed" ]);
  check "default embedded job insert"
    (Job_store.insert db (job_row "notif_seed" "ses_seed" 100L)
     = Ok ());
  (* daemon up: five families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon messages sees embedded seed"
    (match
       Sqlite_store.messages db "ses_seed"
         ~order:Session_store.Asc ()
     with
     | Ok [ m ] -> Message.id m = "msg_seed"
     | _ -> false);
  check "daemon get_message + message_seq seed"
    ((match Sqlite_store.get_message db "msg_seed" with
     | Ok (Some (sid, m)) ->
         sid = "ses_seed" && Message.text_of m = "seed hello"
     | _ -> false)
    && Sqlite_store.message_seq db "ses_seed" "msg_seed" = Some 0
    && Sqlite_store.message_seq db "ses_seed" "msg_nope" = None);
  check "daemon append user lands in daemon"
    (Sqlite_store.append_message db "ses_seed"
       (Message.user ~id:"msg_u1" "hello daemon")
     = Ok 1
    && raw_has sock "session_message" 0 "msg_u1");
  check "daemon append assistant splits parts in daemon"
    (match
       Sqlite_store.append_message db "ses_seed"
         (Message.assistant ~id:"msg_a1" ~agent:"build" ~model
            [ Message.Text { text = "part one"; native = None };
              Message.Text { text = "part two"; native = None } ])
     with
     | Ok 2 ->
         raw_has sock "session_part" 0 "msg_a1"
         && List.length
              (Session_part_store.list_message db "msg_a1")
            = 2
     | _ -> false);
  check "daemon messages order/limit/type filters"
    ((match
       Sqlite_store.messages db "ses_seed"
         ~order:Session_store.Asc ()
     with
     | Ok ms ->
         List.map Message.id ms = [ "msg_seed"; "msg_u1"; "msg_a1" ]
     | _ -> false)
    && (match
          Sqlite_store.messages db "ses_seed" ~limit:1 ()
        with
        | Ok [ m ] -> Message.id m = "msg_a1"
        | _ -> false)
    && (match
          Sqlite_store.messages db "ses_seed" ~type_:"user" ()
        with
        | Ok ms -> List.length ms = 2
        | _ -> false));
  check "daemon get_message merges part rows"
    (match Sqlite_store.get_message db "msg_a1" with
     | Ok (Some (_, m)) -> Message.text_of m = "part onepart two"
     | _ -> false);
  check "daemon append duplicate id refused"
    (match
       Sqlite_store.append_message db "ses_seed"
         (Message.user ~id:"msg_u1" "again")
     with
     | Error _ -> true
     | Ok _ -> false);
  check "daemon append missing session is Not_found"
    (match
       Sqlite_store.append_message db "ses_ghost"
         (Message.user ~id:"msg_ghost" "boo")
     with
     | Error (Sqlite_store.Not_found _) -> true
     | _ -> false);
  check "daemon update_message rewrites text and parts"
    (Sqlite_store.update_message db "ses_seed"
       (Message.assistant ~id:"msg_a1" ~agent:"build" ~model
          [ Message.Text { text = "edited"; native = None } ])
     = Ok true
    && (match Sqlite_store.get_message db "msg_a1" with
        | Ok (Some (_, m)) -> Message.text_of m = "edited"
        | _ -> false)
    && List.length (Session_part_store.list_message db "msg_a1")
       = 1);
  check "daemon update missing message is Ok false"
    (Sqlite_store.update_message db "ses_seed"
       (Message.user ~id:"msg_nope" "x")
     = Ok false);
  check "daemon get_session history over daemon"
    (match Sqlite_store.get_session db "ses_seed" with
     | Ok (Some s) -> List.length s.Session.messages_rev = 3
     | _ -> false);
  (* media blob append: blob_ref/asset second phase *)
  let blob_dir = Filename.concat dir "blobs" in
  Sqlite_store.set_media_blob db ~enabled:true
    ~blob_dir:(Some blob_dir);
  let png_b64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="
  in
  let media_msg =
    Message.User
      { base = Message.base ~id:"msg_media" (); text = "look";
        files =
          Some
            [ Message.Object
                [ ("data", Message.String png_b64);
                  ("mime", Message.String "image/png");
                  ("name", Message.String "pic.png") ] ];
        agents = None; skills = None }
  in
  check "daemon append media lands blob_ref + asset in daemon"
    (match Sqlite_store.append_message db "ses_seed" media_msg with
     | Ok 3 ->
         raw_has sock "blob_ref_v2" 1 "msg_media"
         && raw_has sock "session_asset" 2 "msg_media"
         && (match Sqlite_store.list_session_assets db "ses_seed" with
             | Ok rows ->
                 List.exists
                   (fun r ->
                     r.Sqlite_store.asset_message_id = "msg_media")
                   rows
             | Error _ -> false)
         && List.exists
              (fun r ->
                r.Sqlite_store.asset_message_id = "msg_media")
              (Sqlite_store.all_session_assets db "ses_seed")
     | _ -> false);
  check "daemon catch_up + unchecked over daemon"
    (match Sqlite_store.catch_up_session_assets db "ses_seed" with
     | Ok _ ->
         Sqlite_store.session_unchecked_message_ids db "ses_seed"
         = []
     | Error _ -> false);
  check "daemon delete_message cascades parts/assets/refs"
    (Sqlite_store.delete_message db "msg_media" = Ok true
    && not (raw_has sock "session_message" 0 "msg_media")
    && not (raw_has sock "session_asset" 2 "msg_media")
    && not (raw_has sock "blob_ref_v2" 1 "msg_media")
    && Sqlite_store.delete_message db "msg_media" = Ok false);
  (* session_part store family *)
  check "daemon part insert/get/list"
    (Session_part_store.insert db
       (part_row "msg_u1" "ses_seed" 0 "{\"type\":\"text\",\"text\":\"a1\"}")
     = Ok ()
    && (match Session_part_store.get db "msg_u1" 0 with
        | Some r -> r.Duck_domain.sp_data = "{\"type\":\"text\",\"text\":\"a1\"}"
        | None -> false)
    && List.length (Session_part_store.list_session db "ses_seed")
       >= 2
    && List.length (Session_part_store.list db) >= 2);
  check "daemon part duplicate insert refused"
    (match
       Session_part_store.insert db
         (part_row "msg_u1" "ses_seed" 0 "{}")
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon part put replaces"
    (Session_part_store.put db
       (part_row "msg_u1" "ses_seed" 0 "{\"type\":\"text\",\"text\":\"a2\"}")
     = Ok ()
    && (match Session_part_store.get db "msg_u1" 0 with
        | Some r -> r.Duck_domain.sp_data = "{\"type\":\"text\",\"text\":\"a2\"}"
        | None -> false));
  check "daemon part FK missing message/session refused"
    ((match
       Session_part_store.insert db
         (part_row "msg_ghost" "ses_seed" 0 "{}")
     with
     | Error _ -> true
     | Ok () -> false)
    && (match
          Session_part_store.insert db
            (part_row "msg_u1" "ses_ghost" 9 "{}")
        with
        | Error _ -> true
        | Ok () -> false));
  check "daemon part replace_message atomic"
    (Session_part_store.replace_message db ~message_id:"msg_u1"
       [ part_row "msg_u1" "ses_seed" 0 "{\"type\":\"text\",\"text\":\"b1\"}";
         part_row "msg_u1" "ses_seed" 1 "{\"type\":\"text\",\"text\":\"b2\"}" ]
     = Ok ()
    && List.length (Session_part_store.list_message db "msg_u1")
       = 2
    && (match
          Session_part_store.replace_message db
            ~message_id:"msg_u1"
            [ part_row "msg_u1" "ses_seed" 0 "{}";
              part_row "msg_u1" "ses_seed" 0 "{}" ]
        with
        | Error _ ->
            List.length
              (Session_part_store.list_message db "msg_u1")
            = 2
        | Ok () -> false));
  check "daemon part delete/delete_message/delete_session"
    (Session_part_store.delete db "msg_u1" 1 = Ok true
    && Session_part_store.delete db "msg_u1" 1 = Ok false
    && Session_part_store.delete_message db "msg_u1" = Ok 1
    && Session_part_store.delete_session db "ses_nope" = Ok 0);
  (* session_asset store family *)
  check "daemon asset put/get/list_by_session"
    (Session_asset_store.put db
       (asset_row "asset_a" "ses_seed" "msg_u1")
     = Ok ()
    && raw_has sock "session_asset" 0 "asset_a"
    && (match Session_asset_store.get db "asset_a" with
        | Some r -> r.Duck_domain.sa_message_id = "msg_u1"
        | None -> false)
    && List.exists
         (fun r -> r.Duck_domain.sa_id = "asset_a")
         (Session_asset_store.list_by_session db "ses_seed"));
  check "daemon asset FK missing session/blob refused"
    ((match
       Session_asset_store.put db
         (asset_row "asset_ghost" "ses_ghost" "msg_u1")
     with
     | Error _ -> true
     | Ok () -> false)
    && (match
          Session_asset_store.put db
            { (asset_row "asset_blob" "ses_seed" "msg_u1") with
              Duck_domain.sa_blob_id = Some "blob_ghost" }
        with
        | Error _ -> true
        | Ok () -> false));
  check "daemon asset delete/delete_message/delete_session"
    (Session_asset_store.delete db "asset_a" = Ok true
    && Session_asset_store.delete db "asset_a" = Ok false
    && Session_asset_store.delete_message db "msg_nope" = Ok 0
    && Session_asset_store.delete_session db "ses_nope" = Ok 0);
  (* session_inbox family *)
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_a" "ses_seed" "synthetic" 2);
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_a" "ses_seed" "synthetic" 3);
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_dup_seq" "ses_seed" "user" 2);
  check "daemon inbox insert_ignore dedups id and seq"
    (List.map
       (fun r -> r.Duck_domain.si_id)
       (Session_inbox_store.list_all db)
     = [ "inbox_seed"; "inbox_a" ]
    && raw_has sock "session_inbox" 0 "inbox_a");
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_ghost" "ses_ghost" "user" 9);
  check "daemon inbox FK missing session dropped"
    (not (raw_has sock "session_inbox" 0 "inbox_ghost"));
  Session_inbox_store.set_delivery db "inbox_a" "steer";
  Session_inbox_store.set_wake db ~session_id:"ses_seed"
    ~id:"inbox_a";
  Session_inbox_store.set_wake db ~session_id:"ses_seed"
    ~id:"inbox_seed";
  check "daemon inbox set_delivery/set_wake synthetic only"
    (match Session_inbox_store.list_all db with
     | [ seed; a ] ->
         a.Duck_domain.si_delivery = "steer" && a.si_wake
         && not seed.si_wake
     | _ -> false);
  Session_inbox_store.delete db "inbox_a";
  check "daemon inbox delete"
    (List.map
       (fun r -> r.Duck_domain.si_id)
       (Session_inbox_store.list_all db)
     = [ "inbox_seed" ]);
  (* job family *)
  check "daemon job insert/get/list order"
    (Job_store.insert db (job_row "notif_b" "ses_seed" 200L)
     = Ok ()
    && raw_has sock "job" 0 "notif_b"
    && (match Job_store.get db "notif_b" with
        | Some r -> r.Duck_domain.jb_status = "running"
        | None -> false)
    && List.map
         (fun r -> r.Duck_domain.jb_notification_id)
         (Job_store.list_by_session db "ses_seed")
       = [ "notif_seed"; "notif_b" ]);
  check "daemon job duplicate insert refused"
    (match Job_store.insert db (job_row "notif_b" "ses_seed" 300L) with
     | Error _ -> true
     | Ok () -> false);
  check "daemon job upsert keeps time_created"
    (Job_store.upsert db
       { (job_row "notif_b" "ses_seed" 999L) with
         Duck_domain.jb_status = "done" }
     = Ok ()
    && (match Job_store.get db "notif_b" with
        | Some r ->
            r.Duck_domain.jb_status = "done" && r.jb_created = 200L
        | None -> false));
  check "daemon job update matched/unmatched"
    (Job_store.update db "notif_b" ~status:"failed"
       ~output:(Some "out") ~error:None
     = Ok true
    && Job_store.update db "notif_nope" ~status:"x" ~output:None
         ~error:None
       = Ok false
    && (match Job_store.get db "notif_b" with
        | Some r ->
            r.Duck_domain.jb_status = "failed"
            && r.jb_output = Some "out"
        | None -> false));
  check "daemon job delete"
    (Job_store.delete db "notif_b" = Ok true
    && Job_store.delete db "notif_b" = Ok false
    && Job_store.get db "notif_b" = None);
  (* concurrent writers: appends + jobs *)
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            ignore
              (Sqlite_store.append_message db "ses_seed"
                 (Message.user
                    ~id:(Printf.sprintf "msg_t%d" i)
                    "concurrent"));
            ignore
              (Job_store.insert db
                 (job_row
                    (Printf.sprintf "notif_t%d" i)
                    "ses_seed"
                    (Int64.of_int (1000 + i)))))
          ())
  in
  List.iter Thread.join threads;
  check "daemon concurrent appends all land, seqs unique"
    (match
       Sqlite_store.messages db "ses_seed"
         ~order:Session_store.Asc ()
     with
     | Ok ms ->
         List.length ms = 11
         && List.length
              (List.sort_uniq compare
                 (List.filter_map
                    (fun m ->
                      Sqlite_store.message_seq db "ses_seed"
                        (Message.id m))
                    ms))
            = 11
     | Error _ -> false);
  check "daemon concurrent job inserts all land"
    (List.length (Job_store.list_by_session db "ses_seed") = 9);
  (* unreachable daemon: shapes kept, no silent fallback *)
  Kv.daemon_disconnect ();
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable messages is Error"
    (match Sqlite_store.messages db "ses_seed" () with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable get_message/message_seq shapes"
    ((match Sqlite_store.get_message db "msg_seed" with
     | Error _ -> true
     | Ok _ -> false)
    && Sqlite_store.message_seq db "ses_seed" "msg_seed" = None);
  check "unreachable append/update/delete refused"
    ((match
       Sqlite_store.append_message db "ses_seed"
         (Message.user ~id:"msg_unreach" "x")
     with
     | Error _ -> true
     | Ok _ -> false)
    && (match
          Sqlite_store.update_message db "ses_seed"
            (Message.user ~id:"msg_seed" "x")
        with
        | Error _ -> true
        | Ok _ -> false)
    && (match Sqlite_store.delete_message db "msg_seed" with
        | Error _ -> true
        | Ok _ -> false));
  check "unreachable part shapes"
    (Session_part_store.get db "msg_seed" 7 = None
    && Session_part_store.list_message db "msg_seed" = []
    && Session_part_store.list db = []
    && (match
          Session_part_store.insert db
            (part_row "msg_seed" "ses_seed" 8 "{}")
        with
        | Error _ -> true
        | Ok () -> false)
    && (match Session_part_store.delete db "msg_seed" 7 with
        | Error _ -> true
        | Ok _ -> false));
  check "unreachable asset shapes"
    (Session_asset_store.get db "asset_seed" = None
    && Session_asset_store.list_by_session db "ses_seed" = []
    && (match
          Session_asset_store.put db
            (asset_row "asset_unreach" "ses_seed" "msg_seed")
        with
        | Error _ -> true
        | Ok () -> false)
    && (match Sqlite_store.list_session_assets db "ses_seed" with
        | Error _ -> true
        | Ok _ -> false)
    && Sqlite_store.all_session_assets db "ses_seed" = []
    && (match Sqlite_store.catch_up_session_assets db "ses_seed" with
        | Error _ -> true
        | Ok _ -> false));
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_unreach" "ses_seed" "user" 50);
  Session_inbox_store.delete db "inbox_seed";
  check "unreachable inbox shapes"
    (Session_inbox_store.list_all db = []);
  check "unreachable job shapes"
    (Job_store.get db "notif_seed" = None
    && Job_store.list_by_session db "ses_seed" = []
    && (match
          Job_store.insert db (job_row "notif_unreach" "ses_seed" 1L)
        with
        | Error _ -> true
        | Ok () -> false)
    && (match
          Job_store.update db "notif_seed" ~status:"x"
            ~output:None ~error:None
        with
        | Error _ -> true
        | Ok _ -> false)
    && (match Job_store.delete db "notif_seed" with
        | Error _ -> true
        | Ok _ -> false));
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable, no ghost rows"
    (Sqlite_store.message_seq db "ses_seed" "msg_unreach" = None
    && Session_part_store.get db "msg_seed" 7 <> None
    && Session_asset_store.get db "asset_unreach" = None
    && Job_store.get db "notif_seed" <> None
    && List.map
         (fun r -> r.Duck_domain.si_id)
         (Session_inbox_store.list_all db)
       = [ "inbox_seed" ]);
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  check "wrong-db messages/get refused"
    ((match Sqlite_store.messages db "ses_seed" () with
     | Error _ -> true
     | Ok _ -> false)
    && Job_store.get db "notif_seed" = None
    && Session_inbox_store.list_all db = []);
  ignore
    (Sqlite_store.append_message db "ses_seed"
       (Message.user ~id:"msg_wrong" "x"));
  ignore (Job_store.insert db (job_row "notif_wrong" "ses_seed" 1L));
  Session_inbox_store.insert_ignore db
    (inbox_row "inbox_wrong" "ses_seed" "user" 1);
  check "wrong-db writes never landed"
    (not (raw_has wrong_sock "session_message" 0 "msg_wrong")
    && not (raw_has wrong_sock "job" 0 "notif_wrong")
    && not (raw_has wrong_sock "session_inbox" 0 "inbox_wrong"));
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db"
    (Sqlite_store.message_seq db "ses_seed" "msg_wrong" = None
    && Job_store.get db "notif_wrong" = None);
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
    (Sqlite_store.upsert_project db2 ~id:"prj185" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session db2 ~id:"ses_two"
       ~location:(location dir) ());
  let _srv2 = start_server duck2_path sock2 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock2;
  check "second daemon append + job"
    (Sqlite_store.append_message db2 "ses_two"
       (Message.user ~id:"msg_two" "two")
     = Ok 0
    && Job_store.insert db2 (job_row "notif_two" "ses_two" 1L)
       = Ok ());
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock2)));
  let _srv3 = start_server duck2_path sock2 max_int in
  check "reconnect to restarted daemon"
    (Sqlite_store.message_seq db2 "ses_two" "msg_two" = Some 0
    && Job_store.get db2 "notif_two" <> None);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Differential oracle for the job_recovery crate. Runs the
   original lib/job_recovery.ml + lib/json.ml (extracted
   verbatim from git e5af7620 by the runner) against stub
   faces for Message (scripted now_ms clock queue),
   Background_jobs (in-memory registry, same shapes),
   Sqlite_store (sql literal helpers verbatim; exec/query
   scripted queues logging every script, default Error --
   the s14pre stub behaviour when unscripted) and
   Video_generation (video_path verbatim). The harness
   mirrors every row with the same scripts injected into
   JrWorld/JrTrackOps/JrSweepOps. All credential-shaped
   values are fake. *)

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let b = Char.code c in
      if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if b < 32 || b >= 127 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" b)
      else Buffer.add_char buf c)
    s;
  Buffer.contents buf

let line label value = Printf.printf "%s=%s\n" label (esc value)
let b v = if v then "1" else "0"
let opt_s = function Some s -> s | None -> "-"
let join sep items = String.concat sep items

open Job_recovery

let recovery_s r = Json.to_string (recovery_to_json r)

let record_s (r : record) =
  join "|"
    [ r.notification_id; r.id; r.session_id; opt_s r.title;
      status_to_string r.status; opt_s r.output; opt_s r.error;
      recovery_s r.recovery; Int64.to_string r.time_created;
      Int64.to_string r.time_updated ]

let pending_s db = join ";" (List.map record_s (pending db))

let target_full : target =
  { base_directory = "/work"; cwd = Some "/work/sub";
    agent = Some "build"; message_id = "msg_1"; call_id = "call_1";
    authorized_external = [ "/ext/a"; "/ext/b" ] }

let recovery_full : recovery =
  { session_id = "ses_1"; path = "/v/a.mp4"; video_id = "vid_1";
    target = Some target_full }

let recovery_plain : recovery =
  { session_id = "ses_2"; path = "/v/b.mp4"; video_id = "vid_2";
    target = None }

let mk_record notification_id recovery status created updated : record =
  { notification_id; id = recovery.video_id;
    session_id = recovery.session_id; title = Some "T"; status;
    output = None; error = None; recovery;
    time_created = created; time_updated = updated }

let bytes_of_list xs =
  String.init (List.length xs) (fun i -> Char.chr (List.nth xs i))

(* ---------- pure rows ---------- *)

let pure_rows () =
  line "status_to"
    (join ","
       (List.map status_to_string
          [ Running; Completed; Error_status; Cancelled ]));
  line "status_of"
    (join ","
       (List.map
          (fun s ->
            match status_of_string s with
            | Some st -> status_to_string st
            | None -> "-")
          [ "running"; "completed"; "error"; "cancelled"; "Running";
            ""; "error " ]));
  Message.set_clock [ 1000L; 2000L; 3000L ];
  line "make_title_none"
    (record_s (make_record ~notification_id:"n1" ~recovery:recovery_full ()));
  line "make_title_empty"
    (record_s
       (make_record ~notification_id:"n2" ~recovery:recovery_plain
          ~title:"" ()));
  line "make_title_some"
    (record_s
       (make_record ~notification_id:"n3" ~recovery:recovery_plain
          ~title:"Hello" ()));
  line "recovery_json_full" (recovery_s recovery_full);
  line "recovery_json_plain" (recovery_s recovery_plain);
  line "recovery_json_target_min"
    (recovery_s
       { recovery_plain with
         target =
           Some
             { base_directory = "/base"; cwd = None; agent = None;
               message_id = ""; call_id = "";
               authorized_external = [] } });
  let of_string label raw =
    line label
      (match recovery_of_string raw with
       | Some r -> recovery_s r
       | None -> "-")
  in
  of_string "of_string_roundtrip" (recovery_s recovery_full);
  of_string "of_string_bare_places"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\",\"target\":{\"base\":\"/b\",\"cwd\":\"/c\",\"agent\":\"a\",\"messageID\":\"m\",\"callID\":\"c\",\"authorizedExternal\":[\"x\",1,true,\"y\",null]}}";
  of_string "of_string_no_target"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\"}";
  of_string "of_string_wrong_kind"
    "{\"kind\":\"image\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\"}";
  of_string "of_string_missing_path"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"videoID\":\"v\"}";
  of_string "of_string_session_number"
    "{\"kind\":\"video\",\"sessionID\":7,\"path\":\"p\",\"videoID\":\"v\"}";
  of_string "of_string_target_no_base"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\",\"target\":{\"cwd\":\"/c\"}}";
  of_string "of_string_target_string"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\",\"target\":\"/b\"}";
  of_string "of_string_target_null"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\",\"target\":null}";
  of_string "of_string_ext_nonarray"
    "{\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\",\"target\":{\"base\":\"/b\",\"authorizedExternal\":\"x\",\"agent\":3}}";
  of_string "of_string_dup_keys"
    "{\"kind\":\"image\",\"kind\":\"video\",\"sessionID\":\"s1\",\"sessionID\":\"s2\",\"path\":\"p\",\"videoID\":\"v\"}";
  of_string "of_string_jsonc"
    "{// note\n\"kind\":\"video\",\"sessionID\":\"s\",\"path\":\"p\",\"videoID\":\"v\",}";
  of_string "of_string_invalid" "{kind:video}";
  of_string "of_string_top_array" "[1,2]";
  of_string "of_string_top_string" "\"video\"";
  of_string "of_string_empty" "";
  let place label raw =
    line label
      (match Json.parse raw with
       | Ok json -> opt_s (place_of_json json)
       | Error _ -> "parse-error")
  in
  place "place_string" "\"/dir\"";
  place "place_object" "{\"absolute\":\"/dir\",\"environment\":{\"id\":\"local\"}}";
  place "place_object_no_absolute" "{\"environment\":{\"id\":\"local\"}}";
  place "place_object_number" "{\"absolute\":5}";
  place "place_array" "[\"/dir\"]";
  place "place_null" "null";
  place "place_number" "5";
  let target label raw =
    line label
      (match Json.parse raw with
       | Ok json -> (
           match target_of_json json with
           | Some t -> Json.to_string (target_to_json t)
           | None -> "-")
       | Error _ -> "parse-error")
  in
  target "target_full"
    "{\"base\":{\"absolute\":\"/b\"},\"cwd\":{\"absolute\":\"/c\"},\"agent\":\"a\",\"messageID\":\"m\",\"callID\":\"c\",\"authorizedExternal\":[\"x\",\"y\"]}";
  target "target_min" "{\"base\":\"/b\"}";
  target "target_base_number" "{\"base\":5}";
  target "target_not_object" "\"/b\"";
  line "finished"
    (join "|"
       [ finished_output []; finished_output [ "/a.mp4" ];
         finished_output [ "/a.mp4"; "/b.mp4"; "/c.mp4" ] ]);
  line "failed_cancelled"
    (failed_output ~path:"/a.mp4" "boom" ^ "|"
    ^ cancelled_output ~path:"/a.mp4");
  line "failure_text"
    (join "|"
       (List.map failure_text [ Session_gone; Project_gone; Unexpected ]));
  line "unrecoverable"
    (join "|"
       (List.map
          (unrecoverable_output ~path:"/a.mp4")
          [ Session_gone; Project_gone; Unexpected ]));
  let body_record status output error =
    { (mk_record "nb" recovery_plain status 10L 20L) with output; error }
  in
  line "body_running"
    (join "|"
       [ body_of_record (body_record Running None None);
         body_of_record ~failure:Session_gone
           (body_record Running (Some "o") (Some "e"));
         body_of_record ~failure:Unexpected
           (body_record Running None None) ]);
  line "body_terminal"
    (join "|"
       [ body_of_record (body_record Completed (Some "done") None);
         body_of_record (body_record Completed None None);
         body_of_record (body_record Error_status None (Some "bad"));
         body_of_record (body_record Error_status (Some "o") None);
         body_of_record
           (body_record Cancelled (Some "o") (Some "e")) ]);
  line "state_of"
    (join ","
       (List.map
          (fun st -> state_of_record (body_record st None None))
          [ Running; Completed; Error_status; Cancelled ]));
  line "notice" (notice_text ~id:"vid_1" ~state:"completed" "done");
  line "synthetic"
    (Json.to_string
       (synthetic_payload ~id:"vid_\"1" ~state:"error" ~path:"/a.mp4"
          "line1\nline2"));
  (* JSON escape face through the codec *)
  let weird =
    "q\"bs\\nl\ntab\tcr\r" ^ bytes_of_list [ 1; 8; 12; 31 ]
    ^ bytes_of_list [ 255; 254; 97; 195; 40; 226; 130 ]
    ^ bytes_of_list [ 237; 160; 128; 120; 237; 191; 191 ]
    ^ "\xc3\xa9\xe4\xb8\xad"
  in
  line "recovery_json_weird"
    (recovery_s { recovery_plain with path = weird });
  line "upsert_weird"
    (upsert_sql
       { (mk_record "n'w" { recovery_plain with path = weird }
            Completed (-5L) 9223372036854775807L) with
         title = Some weird; output = Some "out"; error = None });
  line "upsert_plain"
    (upsert_sql (mk_record "n1" recovery_full Running 100L 200L));
  line "upsert_none_fields"
    (upsert_sql
       { (mk_record "n2" recovery_plain Cancelled 0L 0L) with
         title = None });
  line "sql_text"
    (join "|"
       [ Sqlite_store.sql_text ""; Sqlite_store.sql_text "a'b";
         Sqlite_store.sql_text (bytes_of_list [ 0; 255; 65 ]);
         Sqlite_store.sql_text_opt None;
         Sqlite_store.sql_text_opt (Some "x");
         Sqlite_store.sql_int64 (-9223372036854775807L);
         Sqlite_store.sql_int64 0L ]);
  line "int64_of_string"
    (join ","
       (List.map
          (fun s ->
            match Int64.of_string_opt s with
            | Some v -> Int64.to_string v
            | None -> "-")
          [ "0"; "+5"; "-5"; " 5"; "5 "; "1_000"; "1__2"; "_1"; "1_";
            "0x10"; "0X1f"; "0x_1"; "0x1_0"; "-0x10"; "+0o17"; "0b101";
            "0b102"; "08"; "9223372036854775807"; "9223372036854775808";
            "-9223372036854775808"; "-9223372036854775809";
            "0xffffffffffffffff"; "0x8000000000000000";
            "-0x8000000000000000"; ""; "+"; "0x"; "1e3" ]));
  line "video_path"
    (join "|"
       (List.map
          (fun (f, i) -> Video_generation.video_path f i)
          [ ("/v/a.mp4", 0); ("/v/a.mp4", 1); ("/v/a.mp4", 12);
            ("/v/a", 1); ("/v/.mp4", 1); ("/v/a.tar.mp4", 2);
            ("/v.d/a", 1); ("C:\\v\\a.mp4", 1); ("C:/v/a.mp4", 1);
            ("\\\\srv\\share\\a.mp4", 1); ("//srv/a.mp4", 1);
            ("/v/a.", 1); (".", 1); ("..", 1); ("a/.mp4", 1);
            ("/v/a.mp4", -1); ("C:\\v.d\\a", 1); ("rel.mp4", 3) ]));
  let row cells = cells in
  let recovery_raw = recovery_s recovery_full in
  let valid_row =
    row
      [ Some "n1"; Some "vid_1"; Some "ses_1"; None; Some "video";
        Some "T"; Some "completed"; Some "out"; None;
        Some recovery_raw; Some "100"; Some "0x10" ]
  in
  let record_of label cells =
    line label
      (match record_of_row cells with
       | Some r -> record_s r
       | None -> "-")
  in
  record_of "row_valid" valid_row;
  record_of "row_child_and_none_fields"
    (row
       [ Some "n2"; Some "other_id"; Some "other_ses";
         Some "child_1"; Some "video"; None; Some "running"; None;
         Some "err"; Some recovery_raw; Some "1_000"; Some "-5" ]);
  record_of "row_wrong_kind"
    (row
       [ Some "n1"; Some "vid_1"; Some "ses_1"; None; Some "image";
         Some "T"; Some "completed"; Some "out"; None;
         Some recovery_raw; Some "100"; Some "200" ]);
  record_of "row_kind_none"
    (row
       [ Some "n1"; Some "vid_1"; Some "ses_1"; None; None; Some "T";
         Some "completed"; Some "out"; None; Some recovery_raw;
         Some "100"; Some "200" ]);
  record_of "row_bad_status"
    (row
       [ Some "n1"; Some "vid_1"; Some "ses_1"; None; Some "video";
         Some "T"; Some "done"; Some "out"; None; Some recovery_raw;
         Some "100"; Some "200" ]);
  record_of "row_bad_recovery"
    (row
       [ Some "n1"; Some "vid_1"; Some "ses_1"; None; Some "video";
         Some "T"; Some "completed"; Some "out"; None;
         Some "{\"kind\":\"image\"}"; Some "100"; Some "200" ]);
  record_of "row_bad_times"
    (row
       [ Some "n1"; Some "vid_1"; Some "ses_1"; None; Some "video";
         Some "T"; Some "completed"; Some "out"; None;
         Some recovery_raw; Some "9223372036854775808"; Some "200" ]);
  record_of "row_short" [ Some "n1"; Some "vid_1" ];
  record_of "row_long" (valid_row @ [ Some "extra" ]);
  record_of "row_id_none"
    (row
       [ None; Some "vid_1"; Some "ses_1"; None; Some "video";
         Some "T"; Some "completed"; Some "out"; None;
         Some recovery_raw; Some "100"; Some "200" ])

(* ---------- persistence rows ---------- *)

let db = Some { Sqlite_store.path = "fake.db" }

let exec_log_s () =
  let s = join ";" (List.rev !Sqlite_store.exec_log) in
  Sqlite_store.exec_log := [];
  s

let query_log_s () =
  let s = join ";" (List.rev !Sqlite_store.query_log) in
  Sqlite_store.query_log := [];
  s

let persistence_rows () =
  line "pending_empty" (pending_s None);
  let a =
    { (mk_record "pa" recovery_full Completed 300L 300L) with
      output = Some "o"; error = Some "e" }
  in
  line "persist_running_a" (b (persist_running None a));
  let b_rec = mk_record "pb" recovery_plain Running 100L 100L in
  line "persist_b" (b (persist None b_rec));
  let c_rec = mk_record "pc" recovery_plain Running 100L 100L in
  line "persist_c" (b (persist None c_rec));
  line "pending_order" (pending_s None);
  line "persist_replace_a"
    (b
       (persist None
          { (mk_record "pa" recovery_plain Error_status 50L 60L) with
            error = Some "bad" }));
  line "pending_replaced" (pending_s None);
  Message.set_clock [ 5000L; 6000L; 7000L ];
  line "persist_settled_completed"
    (b
       (persist_settled None b_rec ~status:Completed
          ~output:(Some "done") ~error:None));
  line "persist_settled_error"
    (b
       (persist_settled None c_rec ~status:Error_status ~output:None
          ~error:(Some "bad")));
  line "persist_settled_running"
    (b
       (persist_settled None b_rec ~status:Running ~output:None
          ~error:None));
  line "persist_settled_cancelled"
    (b
       (persist_settled None b_rec ~status:Cancelled ~output:None
          ~error:None));
  line "persist_cancelled_a" (b (persist_cancelled None a));
  line "pending_settled" (pending_s None);
  line "clock_after_settled"
    (Int64.to_string
       (make_record ~notification_id:"nx" ~recovery:recovery_plain ())
         .time_created);
  line "delete_pb" (b (delete None "pb"));
  line "delete_missing" (b (delete None "nope"));
  line "pending_after_delete" (pending_s None);
  (* db Some: scripted exec/query *)
  Sqlite_store.exec_script := [ true; false; true; true; false ];
  line "db_persist_running" (b (persist_running db a));
  line "db_persist_settled"
    (b
       (persist_settled db b_rec ~status:Completed
          ~output:(Some "done") ~error:None));
  line "db_persist_cancelled" (b (persist_cancelled db c_rec));
  line "db_delete" (b (delete db "pa"));
  line "db_delete_error" (b (delete db "pb"));
  line "db_exec_default_error" (b (delete db "pc"));
  line "db_exec_log" (exec_log_s ());
  let recovery_raw = recovery_s recovery_full in
  Sqlite_store.query_script :=
    [ ( true,
        [ [ Some "q2"; Some "vid_1"; Some "ses_1"; None;
            Some "video"; Some "T2"; Some "error"; None;
            Some "bad"; Some recovery_raw; Some "200"; Some "210" ];
          [ Some "q1"; Some "vid_1"; Some "ses_1"; None;
            Some "video"; None; Some "running"; None; None;
            Some recovery_raw; Some "100"; Some "110" ];
          [ Some "qx"; Some "vid_1"; Some "ses_1"; None;
            Some "image"; None; Some "running"; None; None;
            Some recovery_raw; Some "100"; Some "110" ] ] );
      (false, []) ];
  line "db_pending_rows" (pending_s db);
  line "db_pending_error" (pending_s db);
  line "db_pending_default" (pending_s db);
  line "db_query_log" (query_log_s ())

(* ---------- track rows ---------- *)

type op_res = Op_ok | Op_error of string | Op_raise of string

type track_script = {
  wait : (string list, string) result;
  wait_raise : string option;
  wait_effect : int;
  authorize : (op_res * int) list ref;
  copy_blob : (op_res * int) list ref;
  deliver : (delivery, string) result list ref;
  deliver_effects : int list ref;
  cancel_raises : bool;
  cancel_calls : int ref;
  log : string list ref;
}

let apply_effect effect =
  match !Background_jobs.last_job with
  | None -> ()
  | Some job ->
      if effect = 1 || effect = 4 || effect = 5 then
        job.Background_jobs.status <- Background_jobs.Cancelled;
      if effect = 7 then
        job.Background_jobs.status <- Background_jobs.Completed;
      if effect = 8 then
        job.Background_jobs.status <- Background_jobs.Error_status;
      if effect = 2 || effect = 5 || effect = 6 then
        job.Background_jobs.claimed <- true;
      if effect = 3 || effect = 4 || effect = 6 then
        job.Background_jobs.quiet_cancelled <- true

let next_op queue =
  match !queue with
  | [] -> (Op_ok, 0)
  | x :: rest ->
      queue := rest;
      x

let ops_of_script (script : track_script) : track_ops =
  { wait =
      (fun () ->
        script.log := "wait" :: !(script.log);
        apply_effect script.wait_effect;
        match script.wait_raise with
        | Some message -> raise (Failure message)
        | None -> script.wait);
    authorize =
      (fun ~index ~target ->
        script.log :=
          Printf.sprintf "authorize:%d:%s" index target
          :: !(script.log);
        let res, effect = next_op script.authorize in
        apply_effect effect;
        match res with
        | Op_ok -> Ok ()
        | Op_error message -> Error message
        | Op_raise message -> raise (Failure message));
    copy_blob =
      (fun ~index ~target ~blob ->
        script.log :=
          Printf.sprintf "copy:%d:%s:%s" index target blob
          :: !(script.log);
        let res, effect = next_op script.copy_blob in
        apply_effect effect;
        match res with
        | Op_ok -> Ok ()
        | Op_error message -> Error message
        | Op_raise message -> raise (Failure message));
    cancel =
      (fun () ->
        incr script.cancel_calls;
        if script.cancel_raises then raise (Failure "cancel-boom"));
    deliver =
      (fun record ~state ~body ~resume ->
        script.log :=
          Printf.sprintf "deliver:%s:%s:%b:%s"
            record.notification_id state resume body
          :: !(script.log);
        let effect =
          match !(script.deliver_effects) with
          | [] -> 0
          | x :: rest ->
              script.deliver_effects := rest;
              x
        in
        apply_effect effect;
        match !(script.deliver) with
        | [] -> `Delivered
        | Ok d :: rest ->
            script.deliver := rest;
            d
        | Error message :: rest ->
            script.deliver := rest;
            raise (Failure message)) }

let script_new () : track_script =
  { wait = Ok [ "blob1" ]; wait_raise = None; wait_effect = 0;
    authorize = ref []; copy_blob = ref []; deliver = ref [];
    deliver_effects = ref []; cancel_raises = false;
    cancel_calls = ref 0; log = ref [] }

let job_s (job : Background_jobs.job) =
  join "|"
    [ job.Background_jobs.id; job.Background_jobs.session_id;
      Background_jobs.kind_to_string job.Background_jobs.kind;
      opt_s job.Background_jobs.path;
      opt_s job.Background_jobs.model;
      opt_s job.Background_jobs.notification_id;
      Background_jobs.status_to_string job.Background_jobs.status;
      job.Background_jobs.body;
      b job.Background_jobs.quiet_cancelled;
      b job.Background_jobs.claimed;
      string_of_int (int_of_float job.Background_jobs.started_at);
      (match job.Background_jobs.completed_at with
       | Some t -> string_of_int (int_of_float t)
       | None -> "-") ]

let registry_s () =
  join ";"
    (List.map
       (fun (job : Background_jobs.job) ->
         job.Background_jobs.id ^ ":"
         ^ Background_jobs.status_to_string job.Background_jobs.status)
       !Background_jobs.jobs)

let track_row label ~db:db_arg ~record ~model ~resume script =
  Message.set_clock [ 11000L; 12000L; 13000L; 14000L ];
  let job =
    track ~db:db_arg ~record ~model ~resume (ops_of_script script)
  in
  (* the forked thread runs the scripted callbacks (no
     delays in any script); wait until the observable state
     is stable for 30 ms, bounded at 5 s *)
  let snapshot () =
    ( List.length !(script.log), pending_s None,
      Background_jobs.status_to_string job.Background_jobs.status,
      job.Background_jobs.body, List.length !Sqlite_store.exec_log )
  in
  let rec join_thread stable last n =
    if n <= 0 then ()
    else if stable >= 30 then ()
    else begin
      Thread.delay 0.001;
      let now = snapshot () in
      if now = last then join_thread (stable + 1) now (n - 1)
      else join_thread 0 now (n - 1)
    end
  in
  join_thread 0 (snapshot ()) 5000;
  line (label ^ "_job") (job_s job);
  line (label ^ "_log") (join ";" (List.rev !(script.log)));
  line (label ^ "_pending") (pending_s None);
  line (label ^ "_exec_log") (exec_log_s ());
  line (label ^ "_registry") (registry_s ());
  job

let track_rows () =
  let record1 = mk_record "t1" recovery_full Running 100L 100L in
  let _ =
    track_row "track_ok1" ~db:None ~record:record1
      ~model:(Some "model-x") ~resume:true (script_new ())
  in
  let script2 = script_new () in
  let script2 =
    { script2 with
      wait = Ok [ "b1"; "b2"; "b3" ];
      deliver = ref [ Ok `Conflict ] }
  in
  let _ =
    track_row "track_ok3_conflict" ~db:None
      ~record:(mk_record "t2" recovery_plain Running 100L 100L)
      ~model:None ~resume:false script2
  in
  let script3 = { (script_new ()) with wait = Ok [] } in
  let _ =
    track_row "track_no_blobs" ~db:None
      ~record:(mk_record "t3" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script3
  in
  let script4 =
    { (script_new ()) with
      wait = Error "provider down"; deliver = ref [ Ok `Failed ] }
  in
  let _ =
    track_row "track_wait_error" ~db:None
      ~record:(mk_record "t4" recovery_plain Running 100L 100L)
      ~model:None ~resume:false script4
  in
  let script5 =
    { (script_new ()) with wait_raise = Some "wait-boom" }
  in
  let _ =
    track_row "track_wait_raise" ~db:None
      ~record:(mk_record "t5" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script5
  in
  let script6 =
    { (script_new ()) with
      wait = Ok [ "b1"; "b2" ];
      authorize = ref [ (Op_ok, 0); (Op_error "denied", 0) ] }
  in
  let _ =
    track_row "track_authorize_error_second" ~db:None
      ~record:(mk_record "t6" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script6
  in
  let script7 =
    { (script_new ()) with
      wait = Ok [ "b1"; "b2" ];
      authorize = ref [ (Op_error "denied", 0) ] }
  in
  let _ =
    track_row "track_authorize_error_first" ~db:None
      ~record:(mk_record "t7" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script7
  in
  let script8 =
    { (script_new ()) with
      copy_blob = ref [ (Op_error "disk full", 0) ] }
  in
  let _ =
    track_row "track_copy_error" ~db:None
      ~record:(mk_record "t8" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script8
  in
  let script9 =
    { (script_new ()) with
      authorize = ref [ (Op_raise "auth-boom", 0) ] }
  in
  let _ =
    track_row "track_authorize_raise" ~db:None
      ~record:(mk_record "t9" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script9
  in
  let script10 =
    { (script_new ()) with
      copy_blob = ref [ (Op_raise "copy-boom", 0) ] }
  in
  let _ =
    track_row "track_copy_raise" ~db:None
      ~record:(mk_record "t10" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script10
  in
  let effect_row label effect deliver =
    let script =
      { (script_new ()) with
        wait_effect = effect; deliver = ref deliver }
    in
    let _ =
      track_row label ~db:None
        ~record:
          (mk_record label recovery_plain Running 100L 100L)
        ~model:None ~resume:false script
    in
    ()
  in
  effect_row "track_effect_cancelled" 1 [ Ok `Delivered ];
  effect_row "track_effect_cancelled_quiet" 4 [];
  effect_row "track_effect_cancelled_claimed" 5 [];
  effect_row "track_effect_claimed" 2 [];
  effect_row "track_effect_quiet" 3 [];
  effect_row "track_effect_completed" 7 [ Ok `Delivered ];
  effect_row "track_effect_error" 8 [ Ok `Session_gone ];
  let script16 =
    { (script_new ()) with
      deliver = ref [ Error "deliver-boom"; Ok `Delivered ] }
  in
  let _ =
    track_row "track_deliver_raise_then_ok" ~db:None
      ~record:(mk_record "t16" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script16
  in
  let script17 =
    { (script_new ()) with
      deliver = ref [ Error "deliver-boom"; Error "deliver-boom2" ] }
  in
  let _ =
    track_row "track_deliver_raise_twice" ~db:None
      ~record:(mk_record "t17" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script17
  in
  let script18 =
    { (script_new ()) with
      wait_effect = 1;
      deliver = ref [ Error "deliver-boom"; Ok `Delivered ] }
  in
  let _ =
    track_row "track_cancelled_deliver_raise" ~db:None
      ~record:(mk_record "t18" recovery_plain Running 100L 100L)
      ~model:None ~resume:false script18
  in
  Sqlite_store.exec_script := [ true; true ];
  let script19 =
    { (script_new ()) with deliver = ref [ Ok `Conflict ] }
  in
  let _ =
    track_row "track_db_conflict" ~db ~record:record1 ~model:None
      ~resume:true script19
  in
  let windows_recovery =
    { recovery_plain with path = "C:\\v\\a.mp4"; video_id = "vid_w" }
  in
  let script20 =
    { (script_new ()) with wait = Ok [ "b1"; "b2" ] }
  in
  let _ =
    track_row "track_windows_path" ~db:None
      ~record:(mk_record "t20" windows_recovery Running 100L 100L)
      ~model:None ~resume:false script20
  in
  (* cancel callback invocation *)
  let script21 = { (script_new ()) with cancel_raises = true } in
  let job21 =
    track_row "track_cancel_raises" ~db:None
      ~record:(mk_record "t21" recovery_plain Running 100L 100L)
      ~model:None ~resume:true script21
  in
  let cancel_outcome =
    try
      job21.Background_jobs.cancel ();
      "ok"
    with exn -> Printexc.to_string exn
  in
  let cancel_outcome2 =
    try
      job21.Background_jobs.cancel ();
      "ok"
    with exn -> Printexc.to_string exn
  in
  line "cancel_callback"
    (cancel_outcome ^ "|" ^ cancel_outcome2 ^ "|"
    ^ string_of_int !(script21.cancel_calls));
  (* re-track same video id replaces the registry entry *)
  let _ =
    track_row "track_retrack" ~db:None
      ~record:(mk_record "t22" recovery_plain Running 100L 100L)
      ~model:None ~resume:true (script_new ())
  in
  ()

(* ---------- sweep rows ---------- *)

type sweep_script = {
  session :
    ((string option * string) option, string) result list ref;
  directory : (bool, string) result list ref;
  track_res : (unit, string) result list ref;
  deliver : (delivery, string) result list ref;
  log : string list ref;
}

let sweep_script_new () : sweep_script =
  { session = ref []; directory = ref []; track_res = ref [];
    deliver = ref []; log = ref [] }

let sweep_ops_of_script (script : sweep_script) : sweep_ops =
  { session =
      (fun session_id ->
        script.log := ("session:" ^ session_id) :: !(script.log);
        match !(script.session) with
        | [] -> None
        | Ok v :: rest ->
            script.session := rest;
            v
        | Error message :: rest ->
            script.session := rest;
            raise (Failure message));
    directory_exists =
      (fun path ->
        script.log := ("dir:" ^ path) :: !(script.log);
        match !(script.directory) with
        | [] -> true
        | Ok v :: rest ->
            script.directory := rest;
            v
        | Error message :: rest ->
            script.directory := rest;
            raise (Failure message));
    track =
      (fun record ~agent ->
        script.log :=
          Printf.sprintf "track:%s:%s" record.notification_id agent
          :: !(script.log);
        match !(script.track_res) with
        | [] -> ()
        | Ok () :: rest -> script.track_res := rest
        | Error message :: rest ->
            script.track_res := rest;
            raise (Failure message));
    deliver =
      (fun record ~state ~body ~resume ->
        script.log :=
          Printf.sprintf "deliver:%s:%s:%b:%s"
            record.notification_id state resume body
          :: !(script.log);
        match !(script.deliver) with
        | [] -> `Delivered
        | Ok d :: rest ->
            script.deliver := rest;
            d
        | Error message :: rest ->
            script.deliver := rest;
            raise (Failure message)) }

let cleanup_memory () =
  let rows = pending None in
  List.iter (fun r -> ignore (delete None r.notification_id)) rows;
  line "cleanup_count" (string_of_int (List.length rows));
  line "cleanup_pending" (pending_s None)

let sweep_row label script =
  let outcome =
    try
      sweep ~db:None (sweep_ops_of_script script);
      "ok"
    with exn -> Printexc.to_string exn
  in
  line (label ^ "_outcome") outcome;
  line (label ^ "_log") (join ";" (List.rev !(script.log)));
  line (label ^ "_pending") (pending_s None);
  line (label ^ "_exec_log") (exec_log_s ())

let seed notification_id status created output error =
  ignore
    (persist None
       { (mk_record notification_id recovery_plain status created
            created) with
         output; error })

let sweep_rows () =
  cleanup_memory ();
  seed "s1" Completed 100L (Some "done") None;
  seed "s2" Error_status 200L None (Some "bad");
  seed "s3" Cancelled 300L None None;
  let script1 = sweep_script_new () in
  script1.deliver :=
    [ Ok `Delivered; Ok `Session_gone; Ok `Conflict ];
  sweep_row "sweep_terminal" script1;
  cleanup_memory ();
  seed "s4" Running 100L None None;
  let script2 = sweep_script_new () in
  script2.session := [ Ok None ];
  sweep_row "sweep_session_gone" script2;
  seed "s5" Running 100L None None;
  let script3 = sweep_script_new () in
  script3.session := [ Ok (Some (Some "sess-agent", "/gone")) ];
  script3.directory := [ Ok false ];
  sweep_row "sweep_project_gone" script3;
  cleanup_memory ();
  ignore
    (persist None
       (mk_record "s6" recovery_full Running 100L 100L));
  seed "s7" Running 200L None None;
  seed "s8" Running 300L None None;
  let script4 = sweep_script_new () in
  script4.session :=
    [ Ok (Some (Some "sess-agent", "/work"));
      Ok (Some (Some "sess-agent", "/work"));
      Ok (Some (None, "/work")) ];
  script4.directory := [ Ok true; Ok true; Ok true ];
  sweep_row "sweep_agents" script4;
  cleanup_memory ();
  seed "s9" Running 100L None None;
  seed "s10" Running 200L None None;
  let script5 = sweep_script_new () in
  script5.session :=
    [ Error "session-boom"; Ok (Some (None, "/work")) ];
  script5.directory := [ Ok true ];
  script5.track_res := [ Error "track-boom" ];
  sweep_row "sweep_raises_caught" script5;
  cleanup_memory ();
  seed "s11" Completed 100L (Some "done") None;
  seed "s12" Completed 200L (Some "done2") None;
  let script6 = sweep_script_new () in
  script6.deliver := [ Error "deliver-boom" ];
  sweep_row "sweep_deliver_raise" script6;
  cleanup_memory ();
  seed "s13" Running 100L None None;
  seed "s14" Running 200L None None;
  let script7 = sweep_script_new () in
  script7.session :=
    [ Ok (Some (None, "/work")); Ok (Some (None, "/work")) ];
  script7.directory := [ Error "dir-boom" ];
  sweep_row "sweep_dir_raise" script7;
  cleanup_memory ();
  (* db sweep: query rows + exec acks *)
  let recovery_raw = recovery_s recovery_plain in
  Sqlite_store.query_script :=
    [ ( true,
        [ [ Some "d1"; Some "vid_2"; Some "ses_2"; None;
            Some "video"; Some "T"; Some "completed"; Some "done";
            None; Some recovery_raw; Some "100"; Some "110" ];
          [ Some "d2"; Some "vid_2"; Some "ses_2"; None;
            Some "video"; Some "T"; Some "running"; None; None;
            Some recovery_raw; Some "200"; Some "210" ] ] ) ];
  Sqlite_store.exec_script := [ true; false ];
  let script8 = sweep_script_new () in
  script8.session := [ Ok None ];
  let outcome =
    try
      sweep ~db (sweep_ops_of_script script8);
      "ok"
    with exn -> Printexc.to_string exn
  in
  line "sweep_db_outcome" outcome;
  line "sweep_db_log" (join ";" (List.rev !(script8.log)));
  line "sweep_db_exec_log" (exec_log_s ());
  line "sweep_db_query_log" (query_log_s ());
  line "final_pending" (pending_s None)

let () =
  pure_rows ();
  persistence_rows ();
  track_rows ();
  sweep_rows ();
  flush stdout

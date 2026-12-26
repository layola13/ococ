(* Phase 47: long-session synthetic stress fixes --
   prepend-stamp fast classify for save_session (append /
   unchanged no longer re-list and re-compare the whole
   session), real-frame journal compaction accounting
   (one batch frame per save, not one per op), maintained
   session_message index, cheap list-by-key scan fallback.
   Synthetic data only, isolated temp dirs. *)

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

let is_error = function Error _ -> true | Ok _ -> false

let get_ok = function
  | Ok v -> v
  | Error e -> failwith (Sqlite_store.error_to_string e)

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let msg_count_of_file duck_path session_id =
  match Duck_db.open_file duck_path with
  | Error _ -> -1
  | Ok db -> List.length (Duck_domain.session_message_list db session_id ())

let texts store session_id =
  get_ok
    (Sqlite_store.messages store session_id
       ~order:Session_store.Asc ())
  |> List.map Message.text_of

let () =
  Duck_backend.note_explicit_duck true;
  let dir = temp_dir "duck_phase47" in
  let db_path = Filename.concat dir "opencode.db" in
  let duck_path = db_path ^ ".duck" in
  let location =
    { Sqlite_store.project_id = "proj_p47"; directory = dir;
      slug = "p47"; version = "0"; workspace_id = None; path = None }
  in
  let store = get_ok (Sqlite_store.open_store db_path) in
  get_ok (Sqlite_store.upsert_project store ~id:"proj_p47" ~worktree:dir ());
  (* long session: 2000 messages, then fast appends *)
  let session = Session.create ~title:"p47" "ses_p47" in
  for i = 0 to 1999 do
    if i mod 2 = 0 then
      Session.add_user session (String.make 512 'u' ^ string_of_int i)
    else
      Session.add_assistant session
        (String.make 512 'a' ^ string_of_int i)
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "initial long save durable"
    (msg_count_of_file duck_path "ses_p47" = 2000);
  let st0 = Unix.stat duck_path in
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let st1 = Unix.stat duck_path in
  check "unchanged long save zero write"
    (st1.Unix.st_ino = st0.Unix.st_ino
     && st1.Unix.st_size = st0.Unix.st_size);
  Session.add_assistant session "appended one";
  session.Session.title <- Some "p47 renamed";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "fast append durable with session row"
    (msg_count_of_file duck_path "ses_p47" = 2001
     && List.nth (texts store "ses_p47") 2000 = "appended one");
  for i = 1 to 5 do
    Session.add_user session ("segment " ^ string_of_int i)
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "prepend segment of five durable in order"
    (msg_count_of_file duck_path "ses_p47" = 2006
     && List.nth (texts store "ses_p47") 2005 = "segment 5");
  (* kv write between saves does not disturb the stamp *)
  Kv.set store "p47_key" (Json.String "v");
  Session.add_assistant session "after kv";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "append after kv write durable, kv readable"
    (msg_count_of_file duck_path "ses_p47" = 2007
     && Kv.get store "p47_key" = Some (Json.String "v"));
  (* duplicate prepend rejected, history intact, then the
     stamp still serves the next append *)
  let history = Session.history session in
  session.Session.messages_rev <-
    List.hd history :: session.Session.messages_rev;
  check "duplicate prepend rejected"
    (is_error (Sqlite_store.save_session store ~location session));
  check "duplicate error leaves history intact"
    (msg_count_of_file duck_path "ses_p47" = 2007);
  session.Session.messages_rev <- List.tl session.Session.messages_rev;
  Session.add_user session "after dup error";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "append after duplicate error durable"
    (msg_count_of_file duck_path "ses_p47" = 2008);
  (* truncation falls back to full classification *)
  session.Session.messages_rev <- List.tl session.Session.messages_rev;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "truncation deletes last message"
    (msg_count_of_file duck_path "ses_p47" = 2007
     && List.nth (texts store "ses_p47") 2006 = "after kv");
  (* middle edit falls back and lands *)
  let history = Session.history session in
  let mid = List.nth history 100 in
  let replacement =
    Message.user ~id:(Message.id mid)
      ~time_created:(Message.time_created mid) "changed 100"
  in
  session.Session.messages_rev <-
    List.rev
      (List.mapi
         (fun i m -> if i = 100 then replacement else m)
         history);
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "middle edit durable"
    (List.nth (texts store "ses_p47") 100 = "changed 100"
     && msg_count_of_file duck_path "ses_p47" = 2007);
  (* relevant write between saves: append_message lands a
     row the session object does not carry; the next
     save_session full-history semantics removes it *)
  let stray = Message.user "stray row" in
  ignore
    (get_ok (Sqlite_store.append_message store "ses_p47" stray));
  check "stray append landed"
    (msg_count_of_file duck_path "ses_p47" = 2008);
  Session.add_assistant session "after stray";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "save after relevant write reconciles history"
    (msg_count_of_file duck_path "ses_p47" = 2008
     && List.nth (texts store "ses_p47") 2007 = "after stray");
  (* resume: get_session records the stamp, append lands *)
  let resumed =
    match get_ok (Sqlite_store.get_session store "ses_p47") with
    | Some s -> s
    | None -> failwith "resume missing"
  in
  Session.add_user resumed "resumed append";
  ignore (get_ok (Sqlite_store.save_session store ~location resumed));
  check "resumed append durable"
    (msg_count_of_file duck_path "ses_p47" = 2009
     && List.nth (texts store "ses_p47") 2008 = "resumed append");
  (* foreign prepend falls back to the wholesale rewrite *)
  let other = Session.create ~title:"other" "ses_p47_other" in
  Session.add_user other "other one";
  ignore (get_ok (Sqlite_store.save_session store ~location other));
  let mine = Session.create ~title:"mine" "ses_p47_mine" in
  Session.add_user mine "mine one";
  ignore (get_ok (Sqlite_store.save_session store ~location mine));
  mine.Session.messages_rev <-
    List.hd (Session.history other) :: mine.Session.messages_rev;
  ignore (get_ok (Sqlite_store.save_session store ~location mine));
  check "foreign prepend durable via fallback"
    (msg_count_of_file duck_path "ses_p47_mine" = 2
     && msg_count_of_file duck_path "ses_p47_other" = 1);
  (* long-text append *)
  let big = Session.create ~title:"big" "ses_p47_big" in
  for i = 0 to 9 do
    Session.add_assistant big (String.make 100_000 'x' ^ string_of_int i)
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location big));
  Session.add_assistant big (String.make 100_000 'y');
  ignore (get_ok (Sqlite_store.save_session store ~location big));
  check "long-text append durable"
    (msg_count_of_file duck_path "ses_p47_big" = 11);
  check "no sqlite file created" (not (Sys.file_exists db_path));

  (* ---- Duck_db direct: real-frame compaction ---- *)
  let jpath = Filename.concat dir "journal.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "j" [ "id"; "v" ]);
  die (Duck_db.create_index db "j" "id");
  die (Duck_db.insert db "j" [ Duck_db.Int 0L; Duck_db.Text "v0" ]);
  die (Duck_db.save db jpath);
  die
    (Duck_db.set_journal_compaction db ~max_frames:4
       ~max_bytes:1_000_000_000);
  (* one batch save of ten added rows: ten ops, one frame;
     the frame threshold must not compact yet *)
  let candidates =
    List.init 10 (fun i ->
        [ Duck_db.Int (Int64.of_int (i + 1));
          Duck_db.Text ("v" ^ string_of_int (i + 1)) ])
  in
  ignore (die (Duck_db.upsert_changed_rows db "j" "id" candidates));
  die (Duck_db.save db jpath);
  check "batch save counts ops in journal_stats"
    (fst (Duck_db.journal_stats db) = 10);
  check "batch save is one real frame (no compaction yet)"
    (Duck_db.table_row_count (die (Duck_db.load jpath)) "j" = 11);
  for i = 11 to 12 do
    die
      (Duck_db.insert db "j"
         [ Duck_db.Int (Int64.of_int i); Duck_db.Text "x" ]);
    die (Duck_db.save db jpath)
  done;
  check "three real frames still journal"
    (fst (Duck_db.journal_stats db) = 12);
  die (Duck_db.insert db "j" [ Duck_db.Int 13L; Duck_db.Text "x" ]);
  die (Duck_db.save db jpath);
  (* phase 77: fourth real frame crosses the soft
     threshold and defers; the idle save compacts *)
  let deferred = Duck_db.compaction_pending db in
  die (Duck_db.save db jpath);
  check "fourth real frame defers, idle save compacts"
    (deferred
     && Duck_db.journal_stats db = (0, 0)
     && Duck_db.table_row_count (die (Duck_db.load jpath)) "j" = 14);

  (* ---- Duck_db direct: mutation stamp + sm_index ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  die (Duck_domain.session_message_init db);
  die (Duck_db.create_index db "session_message" "id");
  die (Duck_db.create_index db "session_message" "session_id");
  let stamp0 =
    Duck_db.mutation_stamp db [ "session_message"; "kv" ]
  in
  die (Duck_db.kv_set db ~now_ms:1L "k" "v");
  let stamp1 =
    Duck_db.mutation_stamp db [ "session_message"; "kv" ]
  in
  check "kv write bumps only kv stamp"
    (List.nth stamp1 0 = List.nth stamp0 0
     && List.nth stamp1 1 = List.nth stamp0 1 + 1);
  let row id seq data =
    [ Duck_db.Text id; Duck_db.Text "ses_x"; Duck_db.Text "user";
      Duck_db.Int (Int64.of_int seq); Duck_db.Int 1L; Duck_db.Int 1L;
      Duck_db.Text data ]
  in
  Duck_db.with_fk_suspended db (fun () ->
      ignore
        (die
           (Duck_db.upsert_changed_rows db "session_message" "id"
              [ row "m1" 0 "one" ])));
  check "message write bumps session_message stamp"
    (List.nth
       (Duck_db.mutation_stamp db [ "session_message" ])
       0
     > List.nth stamp1 0);
  (* build the index, then added/modified/deleted rows
     must stay visible through it *)
  check "get builds index and finds row"
    (match Duck_domain.session_message_get db "m1" with
     | Some r -> r.Duck_db.sm_data = "one"
     | None -> false);
  Duck_db.with_fk_suspended db (fun () ->
      ignore
        (die
           (Duck_db.upsert_changed_rows db "session_message" "id"
              [ row "m2" 1 "two" ])));
  check "upsert-added row visible through built index"
    (match Duck_domain.session_message_get db "m2" with
     | Some r -> r.Duck_db.sm_data = "two"
     | None -> false);
  let mpath = Filename.concat dir "messages.duck" in
  die (Duck_db.save db mpath);
  let db = die (Duck_db.load mpath) in
  ignore (Duck_domain.session_message_get db "m1");
  Duck_db.with_fk_suspended db (fun () ->
      ignore
        (die
           (Duck_db.upsert_changed_rows db "session_message" "id"
              [ row "m1" 0 "one-v2" ])));
  check "keyed-modified row visible through built index"
    (match Duck_domain.session_message_get db "m1" with
     | Some r -> r.Duck_db.sm_data = "one-v2"
     | None -> false);
  Duck_db.with_fk_suspended db (fun () ->
      ignore
        (die
           (Duck_db.delete_many_by_key db "session_message" "id"
              [ Duck_db.Text "m2" ])));
  check "keyed-deleted row gone from built index"
    (Duck_domain.session_message_get db "m2" = None);
  (* cheap scan fallback: other session filtered,
     order by seq *)
  Duck_db.with_fk_suspended db (fun () ->
      ignore
        (die
           (Duck_db.upsert_changed_rows db "session_message" "id"
              [ [ Duck_db.Text "m9"; Duck_db.Text "ses_y";
                  Duck_db.Text "user"; Duck_db.Int 0L;
                  Duck_db.Int 1L; Duck_db.Int 1L;
                  Duck_db.Text "other" ] ])));
  check "list-by-session scan filters foreign session"
    (List.map
       (fun r -> r.Duck_db.sm_id)
       (Duck_domain.session_message_list db "ses_x" ())
     = [ "m1" ]);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

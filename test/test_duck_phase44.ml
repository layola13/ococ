(* Phase 44: duck save_session sync (only changed rows are
   written; unchanged/append-one saves no longer rewrite the
   whole history or compact the snapshot), with legacy
   wholesale fallback for foreign ids and concurrent
   changes.  Synthetic data only, isolated temp dirs. *)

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let location =
  { Sqlite_store.project_id = "proj_p44";
    directory = "/tmp/project";
    slug = "p44";
    version = "0";
    workspace_id = None;
    path = None }

let open_seeded db_path =
  let store = get_ok (Sqlite_store.open_store db_path) in
  get_ok
    (Sqlite_store.upsert_project store ~id:"proj_p44"
       ~worktree:"/tmp/project" ());
  store

let texts store session_id =
  match get_ok (Sqlite_store.get_session store session_id) with
  | Some s -> List.map Message.text_of (Session.history s)
  | None -> []

let duck_rows (store : Sqlite_store.t) f =
  Duck_backend.with_duck "session_message" store.Sqlite_store.path
    store.Sqlite_store.duck_token (fun state -> f state.Duck_backend.duck)

let file_stat path =
  let st = Unix.stat path in
  (st.Unix.st_ino, st.Unix.st_size)

let () =
  Duck_backend.note_explicit_duck true;
  let dir = temp_dir "duck_phase44" in
  let db_path = Filename.concat dir "opencode.db" in
  let duck_path = db_path ^ ".duck" in
  let store = open_seeded db_path in
  let session = Session.create ~title:"p44" "ses_p44" in
  for i = 0 to 49 do
    if i mod 2 = 0 then
      Session.add_user session (Printf.sprintf "user %d" i)
    else Session.add_assistant session (Printf.sprintf "asst %d" i)
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "initial save reloads 50" (List.length (texts store "ses_p44") = 50);
  check "no sqlite file created" (not (Sys.file_exists db_path));
  (* unchanged save: no journal, no snapshot rewrite *)
  let ino0, size0 = file_stat duck_path in
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let ino1, size1 = file_stat duck_path in
  check "unchanged save keeps inode" (ino1 = ino0);
  check "unchanged save keeps size" (size1 = size0);
  (* append one: journal append only, inode stable *)
  Session.add_assistant session "asst 50";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let ino2, size2 = file_stat duck_path in
  check "append-one keeps inode (no compaction)" (ino2 = ino0);
  check "append-one grows by one row only" (size2 - size1 < 4096);
  check "append-one reloads 51"
    (List.length (texts store "ses_p44") = 51);
  (* cache-miss identical: fresh store (empty cache), same
     session object; encoded rows match, nothing rewritten *)
  let store2 = get_ok (Sqlite_store.open_store db_path) in
  ignore (get_ok (Sqlite_store.save_session store2 ~location session));
  let ino3, size3 = file_stat duck_path in
  check "cache-miss identical keeps inode" (ino3 = ino0);
  check "cache-miss identical keeps size" (size3 = size2);
  (* change one message in place (same id, new record) *)
  let history = Session.history session in
  let mid = List.nth history 25 in
  let replacement =
    Message.user ~id:(Message.id mid)
      ~time_created:(Message.time_created mid) "changed 25"
  in
  session.Session.messages_rev <-
    List.rev
      (List.map
         (fun m -> if Message.id m = Message.id mid then replacement else m)
         history);
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let after_change = texts store "ses_p44" in
  check "change-one visible" (List.nth after_change 25 = "changed 25");
  check "change-one keeps neighbours"
    (List.nth after_change 24 = "user 24"
     && List.nth after_change 26 = "user 26");
  check "change-one keeps count" (List.length after_change = 51);
  (* assistant part rows follow a changed assistant message *)
  let history = Session.history session in
  let asst = List.nth history 27 in
  let parts_before =
    duck_rows store (fun duck ->
        Duck_domain.session_part_list_message duck (Message.id asst))
  in
  check "assistant has part rows" (parts_before <> []);
  let asst2 =
    Message.assistant ~id:(Message.id asst)
      ~agent:"build"
      ~model:{ Message.id = ""; providerID = ""; variant = None }
      ~time_created:(Message.time_created asst)
      ~time_completed:(Message.time_created asst)
      [ Message.Text { text = "changed asst 27"; native = None } ]
  in
  session.Session.messages_rev <-
    List.rev
      (List.map
         (fun m -> if Message.id m = Message.id asst then asst2 else m)
         history);
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "changed assistant visible"
    (List.nth (texts store "ses_p44") 27 = "changed asst 27");
  let parts_after =
    duck_rows store (fun duck ->
        Duck_domain.session_part_list_message duck (Message.id asst))
  in
  check "changed assistant parts replaced"
    (List.exists
       (fun (r : Duck_domain.session_part_row) ->
         String.length r.sp_data > 0
         && r.sp_data <> (List.hd parts_before).sp_data)
       parts_after);
  (* delete messages: wholesale end state even though the
     deleted ids are only known from the duck rows *)
  let history = Session.history session in
  let kept = List.filteri (fun i _ -> i >= 10) history in
  session.Session.messages_rev <- List.rev kept;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let after_delete = texts store "ses_p44" in
  check "delete-head count" (List.length after_delete = 41);
  check "delete-head first kept" (List.hd after_delete = "user 10");
  let deleted_parts =
    duck_rows store (fun duck ->
        Duck_domain.session_part_list_message duck
          (Message.id (List.nth history 1)))
  in
  check "deleted message parts cascaded" (deleted_parts = []);
  (* seq-only reorder + asset/ref seq stamps *)
  let history = Session.history session in
  let first = List.hd history in
  let second = List.nth history 1 in
  duck_rows store (fun duck ->
      ignore
        (Duck_domain.blob_v2_insert duck
           { Duck_domain.bv2_id = "blob_p44";
             bv2_session_id = Some "ses_p44";
             bv2_hash = String.make 64 'a';
             bv2_mime = "text/plain";
             bv2_bytes = 3L;
             bv2_name = None;
             bv2_width = None;
             bv2_height = None;
             bv2_duration_ms = None;
             bv2_metadata = None;
             bv2_created = 1L;
             bv2_updated = 1L });
      ignore
        (Duck_domain.blob_ref_v2_put duck
           { Duck_domain.br2_session_id = "ses_p44";
             br2_message_id = Message.id first;
             br2_blob_id = "blob_p44";
             br2_seq = 0L });
      ignore
        (Duck_domain.session_asset_put duck
           { Duck_domain.sa_id = "asset_p44";
             sa_session_id = "ses_p44";
             sa_message_id = Message.id first;
             sa_seq = 0L;
             sa_position = 0L;
             sa_call_id = None;
             sa_source = "test";
             sa_type = "file";
             sa_mime = "text/plain";
             sa_name = None;
             sa_key = "file:local:/tmp/x";
             sa_blob_id = Some "blob_p44";
             sa_path = Some "/tmp/x";
             sa_environment_id = Some "local";
             sa_bytes = Some 3L;
             sa_width = None;
             sa_height = None;
             sa_duration_ms = None;
             sa_text = None;
             sa_created = 1L;
             sa_updated = 1L }));
  (* persist the seeded rows through a no-op save of another
     session would not journal them; use backend persist via
     a changed save below -- the reorder save itself must
     carry them *)
  session.Session.messages_rev <-
    List.rev (second :: first :: List.tl (List.tl history));
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let after_swap = texts store "ses_p44" in
  check "seq swap order"
    (List.hd after_swap = Message.text_of second
     && List.nth after_swap 1 = Message.text_of first);
  let asset_seq, ref_seq =
    duck_rows store (fun duck ->
        ( (match Duck_domain.session_asset_get duck "asset_p44" with
           | Some a -> a.Duck_domain.sa_seq
           | None -> -1L),
          match Duck_domain.blob_ref_v2_list_session duck "ses_p44" with
          | r :: _ -> r.Duck_domain.br2_seq
          | [] -> -1L ))
  in
  check "seq-only asset seq updated" (asset_seq = 1L);
  check "seq-only ref seq updated" (ref_seq = 1L);
  (* duplicate ids rejected, stored history intact *)
  let dup = Session.create ~title:"dup" "ses_p44" in
  dup.Session.messages_rev <- [ first; first ];
  check "duplicate ids rejected"
    (is_error (Sqlite_store.save_session store ~location dup));
  check "duplicate rejection keeps history"
    (List.length (texts store "ses_p44") = 41);
  (* over-bound changed message rejected before mutation *)
  let history = Session.history session in
  let victim = List.hd history in
  let huge =
    Message.user ~id:(Message.id victim)
      ~time_created:(Message.time_created victim)
      (String.make (Duck_db.max_cell_bytes + 1) 'x')
  in
  session.Session.messages_rev <-
    List.rev (huge :: List.tl history);
  check "over-bound change rejected"
    (is_error (Sqlite_store.save_session store ~location session));
  check "over-bound rejection keeps old row"
    (List.hd (texts store "ses_p44") = Message.text_of victim);
  session.Session.messages_rev <- List.rev history;
  (* foreign id: message id owned by another session falls
     back to the legacy wholesale rewrite *)
  let other = Session.create ~title:"other" "ses_other" in
  Session.add_user other "other one";
  ignore (get_ok (Sqlite_store.save_session store ~location other));
  let foreign = List.hd (Session.history other) in
  let mine = Session.create ~title:"mine" "ses_mine" in
  mine.Session.messages_rev <- [ foreign ];
  ignore (get_ok (Sqlite_store.save_session store ~location mine));
  check "foreign id saved under own session"
    (texts store "ses_mine" = [ "other one" ]);
  check "foreign id owner intact" (texts store "ses_other" = [ "other one" ]);
  (* corrupt duck file: save fails honestly, bytes untouched *)
  let dir2 = temp_dir "duck_phase44_corrupt" in
  let db2 = Filename.concat dir2 "opencode.db" in
  let store3 = open_seeded db2 in
  let s3 = Session.create ~title:"c" "ses_c" in
  Session.add_user s3 "hello";
  ignore (get_ok (Sqlite_store.save_session store3 ~location s3));
  let duck2 = db2 ^ ".duck" in
  let bytes =
    In_channel.with_open_bin duck2 In_channel.input_all
  in
  let corrupted = Bytes.of_string bytes in
  (* flip a byte inside the snapshot payload *)
  let pos = Bytes.length corrupted / 2 in
  Bytes.set corrupted pos
    (Char.chr (Char.code (Bytes.get corrupted pos) lxor 0xff));
  Out_channel.with_open_bin duck2 (fun oc ->
      Out_channel.output_bytes oc corrupted);
  let dir3 = temp_dir "duck_phase44_corrupt2" in
  let db3 = Filename.concat dir3 "opencode.db" in
  Out_channel.with_open_bin (db3 ^ ".duck") (fun oc ->
      Out_channel.output_bytes oc corrupted);
  let store4 = get_ok (Sqlite_store.open_store db3) in
  let s4 = Session.create ~title:"c" "ses_c" in
  Session.add_user s4 "hello again";
  check "corrupt file save rejected"
    (is_error (Sqlite_store.save_session store4 ~location s4));
  let after =
    In_channel.with_open_bin (db3 ^ ".duck") In_channel.input_all
  in
  check "corrupt file untouched"
    (after = Bytes.to_string corrupted);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

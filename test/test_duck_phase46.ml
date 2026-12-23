(* Phase 46: save_session merges the session-row persist into
   the message batch persist -- one journal frame / one fsync
   per append instead of two, and a torn tail drops session
   row + messages together.  Synthetic data only, isolated
   temp dirs. *)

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

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path bytes =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc bytes)

(* Count complete frames in [bytes] starting at [off]:
   u32be payload length + payload + 8-byte checksum. *)
let count_frames bytes off =
  let rec go pos n =
    if pos = String.length bytes then n
    else if pos + 4 > String.length bytes then -1
    else
      let len =
        (Char.code bytes.[pos] lsl 24)
        lor (Char.code bytes.[pos + 1] lsl 16)
        lor (Char.code bytes.[pos + 2] lsl 8)
        lor Char.code bytes.[pos + 3]
      in
      go (pos + 4 + len + 8) (n + 1)
  in
  go off 0

let title_of_file duck_path session_id =
  match Duck_db.open_file duck_path with
  | Error _ -> None
  | Ok db -> (
      match Duck_db.session_v2_get db session_id with
      | Some row -> (
          match List.nth row 9 with
          | Duck_db.Text t -> Some t
          | _ -> None)
      | None -> None)

let msg_count_of_file duck_path session_id =
  match Duck_db.open_file duck_path with
  | Error _ -> -1
  | Ok db -> List.length (Duck_db.session_message_list db session_id ())

let () =
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let dir = temp_dir "duck_phase46" in
  let db_path = Filename.concat dir "opencode.db" in
  let duck_path = db_path ^ ".duck" in
  let location =
    { Sqlite_store.project_id = "proj_p46"; directory = dir;
      slug = "p46"; version = "0"; workspace_id = None; path = None }
  in
  let store = get_ok (Sqlite_store.open_store db_path) in
  get_ok (Sqlite_store.upsert_project store ~id:"proj_p46" ~worktree:dir ());
  let session = Session.create ~title:"p46" "ses_p46" in
  for i = 0 to 499 do
    if i mod 2 = 0 then
      Session.add_user session (String.make 2000 'u' ^ string_of_int i)
    else
      Session.add_assistant session (String.make 2000 'a' ^ string_of_int i)
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "initial save durable (500 msgs, title)"
    (msg_count_of_file duck_path "ses_p46" = 500
     && title_of_file duck_path "ses_p46" = Some "p46");
  check "no sqlite file created" (not (Sys.file_exists db_path));
  (* append with session-row change (title + tokens): one frame *)
  let size0 = (Unix.stat duck_path).Unix.st_size in
  Session.add_assistant session (String.make 2000 'b');
  session.Session.title <- Some "p46 renamed";
  session.Session.tokens <-
    { session.Session.tokens with
      input = session.Session.tokens.input + 100 };
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let bytes = read_file duck_path in
  check "append+session change is exactly one frame"
    (count_frames bytes size0 = 1);
  check "append batch durable together"
    (msg_count_of_file duck_path "ses_p46" = 501
     && title_of_file duck_path "ses_p46" = Some "p46 renamed");
  (* torn tail: truncate inside that frame on a copy; the whole
     batch (session row + message) must drop, never half *)
  let torn_path = Filename.concat dir "torn.duck" in
  write_file torn_path (String.sub bytes 0 (String.length bytes - 100));
  check "torn tail drops whole append batch"
    (msg_count_of_file torn_path "ses_p46" = 500
     && title_of_file torn_path "ses_p46" = Some "p46");
  (* complete frame, flipped payload byte: honest rejection *)
  let corrupt = Bytes.of_string bytes in
  let flip_at = size0 + 10 in
  Bytes.set corrupt flip_at
    (Char.chr (Char.code (Bytes.get corrupt flip_at) lxor 0xff));
  let corrupt_path = Filename.concat dir "corrupt.duck" in
  write_file corrupt_path (Bytes.to_string corrupt);
  check "corrupt frame rejected explicitly"
    (is_error (Duck_db.open_file corrupt_path));
  (* title-only save: still one frame, durable *)
  let size1 = (Unix.stat duck_path).Unix.st_size in
  session.Session.title <- Some "p46 title only";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "title-only save is exactly one frame"
    (count_frames (read_file duck_path) size1 = 1
     && title_of_file duck_path "ses_p46" = Some "p46 title only");
  (* unchanged save writes nothing *)
  let st0 = Unix.stat duck_path in
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let st1 = Unix.stat duck_path in
  check "unchanged save keeps inode and size"
    (st1.Unix.st_ino = st0.Unix.st_ino
     && st1.Unix.st_size = st0.Unix.st_size);
  (* standalone put_session still persists immediately *)
  session.Session.title <- Some "p46 put only";
  ignore (get_ok (Sqlite_store.put_session store ~location session));
  check "standalone put_session durable at once"
    (title_of_file duck_path "ses_p46" = Some "p46 put only");
  (* duplicate-id error: session row end state as before the
     merge (durable), stored history intact *)
  let history = Session.history session in
  session.Session.messages_rev <- List.hd history :: session.Session.messages_rev;
  session.Session.title <- Some "p46 dup error";
  check "duplicate ids rejected"
    (is_error (Sqlite_store.save_session store ~location session));
  check "error exit keeps session row durable, history intact"
    (title_of_file duck_path "ses_p46" = Some "p46 dup error"
     && msg_count_of_file duck_path "ses_p46" = 501);
  session.Session.messages_rev <- List.tl session.Session.messages_rev;
  (* foreign id fallback: session row flushes with the legacy
     rewrite's first persist *)
  let other = Session.create ~title:"other" "ses_p46_other" in
  Session.add_user other "other one";
  ignore (get_ok (Sqlite_store.save_session store ~location other));
  let mine = Session.create ~title:"mine" "ses_p46_mine" in
  mine.Session.messages_rev <- [ List.hd (Session.history other) ];
  ignore (get_ok (Sqlite_store.save_session store ~location mine));
  check "foreign fallback durable (session + message)"
    (title_of_file duck_path "ses_p46_mine" = Some "mine"
     && msg_count_of_file duck_path "ses_p46_mine" = 1
     && msg_count_of_file duck_path "ses_p46_other" = 1);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

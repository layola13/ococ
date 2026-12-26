(* Phase 126: session_message write-face caller rewiring
   to the classified twins (sqlite_store inline
   append_message / update_message / delete_message).

   Grep of lib/ after phase 125: event/job/account_state/
   project_directory/workspace/session_part_store/
   session_asset_store have no OCaml callers (wiring
   points only), mcp_resilience prune only fails to
   prune, and save_session/catch_up are larger sync
   families of their own.  The heaviest remaining
   silent-loss shape is the core history write face:
   update_message/delete_message read a corrupt
   session_message segment through the plain get as
   "no such message" and return Ok false silently --
   the edit/delete is lost and the caller cannot tell
   it from a missing id --, append_message reads a
   corrupt session_part segment as "no part rows, count
   0" and proceeds into the write, and delete_message
   ignores a corrupt part segment, deletes the message
   row and persists.  This phase rewires those three
   writes (message + part faces) to the classified
   twins: storage failures are an Error plus a stderr
   line with zero writes, caller-shape refusals keep
   their historical silent Invalid wording, the
   broken-backend defaults are unchanged, and the
   sqlite path is untouched.  Synthetic data only,
   isolated temp dir.

     dune build -j 2 test/test_duck_phase126.exe
     _build/default/test/test_duck_phase126.exe *)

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

let die = function Ok v -> v | Error e -> failwith e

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

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let contains data needle = find_sub data needle <> None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let capture_stderr dir f =
  let path = Filename.concat dir "stderr.txt" in
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let saved = Unix.dup Unix.stderr in
  Unix.dup2 fd Unix.stderr;
  Unix.close fd;
  let v =
    Fun.protect
      ~finally:(fun () ->
        flush stderr;
        Unix.dup2 saved Unix.stderr;
        Unix.close saved)
      f
  in
  (v, read_file path)

let is_error = function Error _ -> true | Ok _ -> false

let session_row id =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj1"
      | 6 -> Duck_db.Text "s"
      | 7 -> Duck_db.Text "/work/app"
      | 9 -> Duck_db.Text "phase125"
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0"
      | 27 | 28 -> Duck_db.Int 1700000000000L
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

let user_data text =
  Json.to_string
    (Json.Object
       [ ("text", Json.String text);
         ( "time",
           Json.Object
             [ ("created", Json.Number "1700000000000") ] ) ])

(* One session, 200 user messages msg00001..msg00200 with
   data text msgvalNNNNN, optionally 200 part rows with
   data "partvalNNNNN" so each table gets its own lazy
   segment. *)
let seed_duck store_path ~parts =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_ensure db ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_v2_upsert db (session_row "ses00001"));
  die (Duck_domain.session_message_init db);
  die (Duck_domain.session_part_init db);
  for i = 1 to 200 do
    let mid = Printf.sprintf "msg_%05d" i in
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = mid; sm_session_id = "ses00001";
           sm_type = "user"; sm_seq = i - 1; sm_created = 1L;
           sm_updated = 1L;
           sm_data =
             user_data (Printf.sprintf "msgval%05d" i) });
    if parts then
      die
        (Duck_domain.session_part_insert db
           { Duck_domain.sp_message_id = mid;
             sp_session_id = "ses00001"; sp_ordinal = 0;
             sp_type = "text"; sp_call_id = None;
             sp_created = 1L; sp_updated = 1L;
             sp_data =
               Printf.sprintf "\"partval%05d\"" i })
  done;
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path ~parts marker =
  let duck_path = seed_duck store_path ~parts in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path

let () =
  let dir = temp_dir "duck_phase126" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: append/update/delete semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path ~parts:true);
  let store = open_store path in
  check "clean append seq 200, get_message some"
    (Sqlite_store.append_message store "ses00001"
       (Message.user ~id:"msg_00201" "hello126") = Ok 200
     &&
     match Sqlite_store.get_message store "msg_00201" with
     | Ok (Some (sid, m)) ->
         sid = "ses00001" && Message.id m = "msg_00201"
     | _ -> false);
  let dup, err =
    capture_stderr dir (fun () ->
        Sqlite_store.append_message store "ses00001"
          (Message.user ~id:"msg_00201" "again126"))
  in
  check "clean duplicate append: historical Invalid, no stderr failure"
    ((match dup with
      | Error (Sqlite_store.Invalid _) -> true
      | _ -> false)
     && not (contains err "failed"));
  check "clean update true, update/delete missing false"
    (Sqlite_store.update_message store "ses00001"
       (Message.user ~id:"msg_00042" "edited126") = Ok true
     && Sqlite_store.update_message store "ses00001"
          (Message.user ~id:"msg_missing" "nope126") = Ok false
     && Sqlite_store.delete_message store "msg_missing" = Ok false);
  check "clean delete true, get_message None after"
    (Sqlite_store.delete_message store "msg_00043" = Ok true
     && Sqlite_store.get_message store "msg_00043" = Ok None);
  Sqlite_store.close store;

  (* ---- corrupt session_message segment: writes refuse
     loudly, never Ok false / silent Invalid ---- *)
  let path = at "corrupt_msg.db" in
  let duck_path = corrupt_with path ~parts:true "msgval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let appended, err =
    capture_stderr dir (fun () ->
        Sqlite_store.append_message store "ses00001"
          (Message.user ~id:"msg_00201" "hello126"))
  in
  check "corrupt message: append Error, stderr reports, zero writes"
    (is_error appended && contains err "session_message"
     && contains err "failed" && read_file duck_path = before);
  let updated, err =
    capture_stderr dir (fun () ->
        Sqlite_store.update_message store "ses00001"
          (Message.user ~id:"msg_00042" "edited126"))
  in
  check "corrupt message: update Error not Ok false, stderr, zero writes"
    (is_error updated && contains err "session_message"
     && contains err "failed" && read_file duck_path = before);
  let deleted, err =
    capture_stderr dir (fun () ->
        Sqlite_store.delete_message store "msg_00042")
  in
  check "corrupt message: delete Error not Ok false, stderr, zero writes"
    (is_error deleted && contains err "session_message"
     && contains err "failed" && read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- corrupt session_part segment: append/update/
     delete refuse before any mutation/persist ---- *)
  let path = at "corrupt_part.db" in
  let duck_path = corrupt_with path ~parts:true "partval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let appended, err =
    capture_stderr dir (fun () ->
        Sqlite_store.append_message store "ses00001"
          (Message.user ~id:"msg_00201" "hello126"))
  in
  check "corrupt part: append Error, stderr reports, zero writes"
    (is_error appended && contains err "session_part"
     && contains err "failed" && read_file duck_path = before);
  let updated, err =
    capture_stderr dir (fun () ->
        Sqlite_store.update_message store "ses00001"
          (Message.user ~id:"msg_00042" "edited126"))
  in
  check "corrupt part: update Error, stderr reports, zero writes"
    (is_error updated && contains err "session_part"
     && contains err "failed" && read_file duck_path = before);
  let deleted, err =
    capture_stderr dir (fun () ->
        Sqlite_store.delete_message store "msg_00042")
  in
  check "corrupt part: delete Error, stderr reports, zero writes"
    (is_error deleted && contains err "session_part"
     && contains err "failed" && read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"proj1"
       ~worktree:"/work" ());
  let location =
    { Sqlite_store.project_id = "proj1"; directory = "/work";
      slug = "s"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  check "sqlite create/append/update/delete unchanged"
    (Result.is_ok
       (Sqlite_store.put_session store ~location
          (Session.create ~title:"phase126" "ses00126"))
     && Result.is_ok
          (Sqlite_store.append_message store "ses00126"
             (Message.user ~id:"msg_00126" "hello126"))
     && Sqlite_store.update_message store "ses00126"
          (Message.user ~id:"msg_00126" "edited126") = Ok true
     && Sqlite_store.update_message store "ses00126"
          (Message.user ~id:"msg_missing" "nope126") = Ok false
     && Sqlite_store.delete_message store "msg_00126" = Ok true
     && Sqlite_store.delete_message store "msg_00126" = Ok false
     && Sqlite_store.get_message store "msg_00126" = Ok None);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

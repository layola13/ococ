(* Phase 45: batch asset_prepare on save_session writes and
   the mentioned-assets extension fast path.  Synthetic data
   only, isolated temp dirs. *)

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

let () =
  Duck_backend.note_explicit_duck true;
  let dir = temp_dir "duck_phase45" in
  let db_path = Filename.concat dir "opencode.db" in
  let location =
    { Sqlite_store.project_id = "proj_p45"; directory = dir;
      slug = "p45"; version = "0"; workspace_id = None; path = None }
  in
  (* a real mentioned file, uppercase extension *)
  let pic = Filename.concat dir "pic.PNG" in
  let oc = open_out_bin pic in
  output_string oc "synthetic-png";
  close_out oc;
  let store = get_ok (Sqlite_store.open_store db_path) in
  get_ok
    (Sqlite_store.upsert_project store ~id:"proj_p45" ~worktree:dir ());
  let session = Session.create ~title:"p45" "ses_p45" in
  for i = 0 to 199 do
    if i mod 2 = 0 then
      Session.add_user session (Printf.sprintf "user %d" i)
    else if i = 1 then
      Session.add_assistant session "see `pic.PNG` for details"
    else if i = 3 then
      Session.add_assistant session "missing doc.pdf and notes.txt here"
    else if i = 5 then
      Session.add_assistant session "archive.zipx is not an asset"
    else
      Session.add_assistant session
        (String.make 2000 'x' ^ string_of_int i)
  done;
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  check "initial batch save reloads 200"
    (match get_ok (Sqlite_store.get_session store "ses_p45") with
     | Some s -> List.length (Session.history s) = 200
     | None -> false);
  check "no sqlite file created" (not (Sys.file_exists db_path));
  let assets =
    Duck_backend.with_duck "test" store.Sqlite_store.path
      store.Sqlite_store.duck_token (fun state ->
        Duck_domain.session_asset_all state.Duck_backend.duck)
  in
  check "mentioned existing file indexed once"
    (List.length
       (List.filter
          (fun (r : Duck_domain.session_asset_row) -> r.sa_path = Some pic)
          assets)
     = 1);
  check "mentioned absent pdf creates no row"
    (not
       (List.exists
          (fun (r : Duck_domain.session_asset_row) ->
            r.sa_mime = "application/pdf")
          assets));
  check "zipx mention not indexed as zip"
    (not
       (List.exists
          (fun (r : Duck_domain.session_asset_row) ->
            r.sa_mime = "application/zip")
          assets));
  check "plain long texts create no assets"
    (List.length assets = 1);
  (* unchanged save still writes nothing *)
  let duck_path = db_path ^ ".duck" in
  let st0 = Unix.stat duck_path in
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let st1 = Unix.stat duck_path in
  check "unchanged save keeps inode and size"
    (st1.Unix.st_ino = st0.Unix.st_ino
     && st1.Unix.st_size = st0.Unix.st_size);
  (* append one mentioning message: batch of one write *)
  Session.add_assistant session "again `pic.PNG`";
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let assets2 =
    Duck_backend.with_duck "test" store.Sqlite_store.path
      store.Sqlite_store.duck_token (fun state ->
        Duck_domain.session_asset_all state.Duck_backend.duck)
  in
  check "append mention indexed"
    (List.length
       (List.filter
          (fun (r : Duck_domain.session_asset_row) -> r.sa_path = Some pic)
          assets2)
     = 2);
  (* change one plain message into a mention *)
  let history = Session.history session in
  let target = List.nth history 7 in
  let replacement =
    Message.assistant ~agent:"build"
      ~model:{ Message.id = ""; providerID = ""; variant = None }
      ~time_completed:(Message.now_ms ())
      ~id:(Message.id target)
      [ Message.Text { text = "now `pic.PNG` too"; native = None } ]
  in
  session.Session.messages_rev <-
    List.rev
      (List.map
         (fun m ->
           if Message.id m = Message.id target then replacement else m)
         history);
  ignore (get_ok (Sqlite_store.save_session store ~location session));
  let assets3 =
    Duck_backend.with_duck "test" store.Sqlite_store.path
      store.Sqlite_store.duck_token (fun state ->
        Duck_domain.session_asset_all state.Duck_backend.duck)
  in
  check "changed mention indexed"
    (List.length
       (List.filter
          (fun (r : Duck_domain.session_asset_row) -> r.sa_path = Some pic)
          assets3)
     = 3);
  Printf.printf "phase45 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

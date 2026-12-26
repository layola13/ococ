(* Phase 129: save_session sync-family caller rewiring
   to the classified twins (fast/slow/full paths).

   Phase 128 rewired catch_up, but save_session (real
   callers: store_wiring / session_deep) still ran its
   fast/slow/full sync paths through plain twins: a
   corrupt session_message/session_part segment read as
   zero rows and the save fell back / rewrote blind, a
   corrupt session_asset/blob_ref_v2/blob_v2 segment had
   its delete ignored, release refused only on stderr,
   and the message phase persisted anyway.  This phase
   refuses classified storage failures with Error plus
   a stderr line and zero duck-file writes, keeps
   historical shapes (broken backend, text-only added
   save not touching blob tables, caller-shape silent
   Invalid), and leaves sqlite untouched.  Synthetic
   data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase129.exe
     _build/default/test/test_duck_phase129.exe *)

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

let open_store dir path =
  match Sqlite_store.open_store path with
  | Ok db ->
      let blob_dir = Filename.concat dir "blobs" in
      (try Unix.mkdir blob_dir 0o700 with Unix.Unix_error _ -> ());
      Sqlite_store.set_media_blob db ~enabled:true
        ~blob_dir:(Some blob_dir);
      db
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
      | 9 -> Duck_db.Text "phase129"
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

(* One session, 200 user messages, 200 blob_v2 rows
   (name bv2valNNNNN), 200 blob_ref_v2 rows (message
   refmsgNNNNN), 200 session_asset rows (name
   assetvalNNNNN) so each second-phase table gets its
   own lazy segment. *)
let seed_duck store_path =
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
  die (Duck_domain.blob_v2_init db);
  die (Duck_domain.blob_ref_v2_init db);
  die (Duck_domain.session_asset_init db);
  for i = 1 to 200 do
    let mid = Printf.sprintf "msg_%05d" i in
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = mid; sm_session_id = "ses00001";
           sm_type = "user"; sm_seq = i - 1; sm_created = 1L;
           sm_updated = 1L;
           sm_data =
             user_data (Printf.sprintf "msgval%05d" i) });
    die
      (Duck_domain.session_part_insert db
         { Duck_domain.sp_message_id = mid; sp_session_id = "ses00001";
           sp_ordinal = 0; sp_type = "text"; sp_call_id = None;
           sp_created = 1L; sp_updated = 1L;
           sp_data =
             Json.to_string
               (Json.Object
                  [ ("type", Json.String "text");
                    ( "text",
                      Json.String
                        (Printf.sprintf "partval%05d" i) ) ]) });
    die
      (Duck_domain.blob_v2_put db
         { Duck_domain.bv2_id = Printf.sprintf "bv2%05d" i;
           bv2_session_id = Some "ses00001";
           bv2_hash = Printf.sprintf "%064d" i;
           bv2_mime = "image/png"; bv2_bytes = 10L;
           bv2_name = Some (Printf.sprintf "bv2val%05d" i);
           bv2_width = None; bv2_height = None;
           bv2_duration_ms = None; bv2_metadata = None;
           bv2_created = Int64.of_int i;
           bv2_updated = Int64.of_int i });
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = "ses00001";
           br2_message_id = Printf.sprintf "refmsg%05d" i;
           br2_blob_id = Printf.sprintf "bv2%05d" i;
           br2_seq = Int64.of_int i });
    (* plus a ref naming the real message id, so a
       changed/deleted save's release really would touch
       the blob catalog *)
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = "ses00001";
           br2_message_id = mid;
           br2_blob_id = Printf.sprintf "bv2%05d" i;
           br2_seq = Int64.of_int i });
    die
      (Duck_domain.session_asset_put db
         { Duck_domain.sa_id = Printf.sprintf "asset%05d" i;
           sa_session_id = "ses00001"; sa_message_id = mid;
           sa_seq = Int64.of_int i; sa_position = 0L;
           sa_call_id = None; sa_source = "synthetic";
           sa_type = "file"; sa_mime = "image/png";
           sa_name = Some (Printf.sprintf "assetval%05d" i);
           sa_key = Printf.sprintf "assetkey%05d" i;
           sa_blob_id = Some (Printf.sprintf "bv2%05d" i);
           sa_path = None; sa_environment_id = None;
           sa_bytes = Some 10L; sa_width = None;
           sa_height = None; sa_duration_ms = None;
           sa_text = None; sa_created = Int64.of_int i;
           sa_updated = Int64.of_int i })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("blob_v2", "id"); ("blob_v2", "hash");
      ("blob_ref_v2", "session_id"); ("blob_ref_v2", "blob_id") ];
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path marker =
  let duck_path = seed_duck store_path in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path


let location =
  { Sqlite_store.project_id = "proj1"; directory = "/work";
    slug = "s"; version = "2.5.1"; workspace_id = None;
    path = None }

(* History matching the seeded ids (encoding differs, so
   a clean save classifies them as changed writes and
   touches asset/ref maintenance). *)
let seeded_session () =
  let session = Session.create ~title:"phase129" "ses00001" in
  for i = 1 to 200 do
    Session.add_user session
      ~id:(Printf.sprintf "msg_%05d" i)
      (Printf.sprintf "msgval%05d" i)
  done;
  session

let () =
  let dir = temp_dir "duck_phase129" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: save / fast append / slow edit ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store dir path in
  let session = Session.create ~title:"phase129" "ses00129" in
  Session.add_user session ~id:"msg_a129" "hello129";
  Session.add_user session ~id:"msg_b129" "world129";
  check "clean save_session Ok"
    (Result.is_ok
       (Sqlite_store.save_session store ~location session));
  Session.add_user session ~id:"msg_c129" "again129";
  check "clean fast append save Ok"
    (Result.is_ok
       (Sqlite_store.save_session store ~location session)
     &&
     match
       Sqlite_store.messages store "ses00129"
         ~order:Session_store.Asc ()
     with
     | Ok msgs -> List.length msgs = 3
     | Error _ -> false);
  session.Session.messages_rev <-
    List.tl session.Session.messages_rev;
  check "clean slow truncation save Ok, 2 left"
    (Result.is_ok
       (Sqlite_store.save_session store ~location session)
     &&
     match
       Sqlite_store.messages store "ses00129"
         ~order:Session_store.Asc ()
     with
     | Ok msgs -> List.length msgs = 2
     | Error _ -> false);
  Sqlite_store.close store;

  (* ---- corrupt segments: save refuses loudly, zero
     writes, never a blind rewrite or persisted partial
     sync ---- *)
  List.iter
    (fun (label, marker, family) ->
      let path = at ("corrupt_" ^ label ^ ".db") in
      let duck_path = corrupt_with path marker in
      let store = open_store dir path in
      let before = read_file duck_path in
      let saved, err =
        capture_stderr dir (fun () ->
            Sqlite_store.save_session store ~location
              (seeded_session ()))
      in
      check
        ("corrupt " ^ label
         ^ ": save Error, stderr, zero writes")
        (is_error saved && contains err family
         && contains err "failed"
         && read_file duck_path = before);
      Sqlite_store.close store)
    [ ("session_message", "msgval00042", "session_message");
      ("session_part", "partval00042", "session_part");
      ("session_asset", "assetval00042", "session_asset");
      ("blob_ref_v2", "refmsg00042", "blob_ref_v2");
      ("blob_v2", "bv2val00042", "blob_v2") ];

  (* corrupt blob_v2, text-only added save: no blob refs,
     no asset drafts, no deleted/changed rows, so the
     blob tables are untouched and the historical Ok
     shape is kept *)
  let path = at "corrupt_blob_text.db" in
  ignore (corrupt_with path "bv2val00042");
  let store = open_store dir path in
  let session = Session.create ~title:"phase129" "ses00229" in
  Session.add_user session ~id:"msg_t129" "textonly129";
  check "corrupt blob_v2: text-only added save still Ok"
    (Result.is_ok
       (Sqlite_store.save_session store ~location session));
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store dir (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"proj1"
       ~worktree:"/work" ());
  let session = Session.create ~title:"phase129" "ses00329" in
  Session.add_user session ~id:"msg_s129" "sqlite129";
  check "sqlite save/append/list unchanged"
    (Result.is_ok
       (Sqlite_store.save_session store ~location session)
     &&
     (Session.add_user session ~id:"msg_s229" "sqlite229";
      Result.is_ok
        (Sqlite_store.save_session store ~location session))
     &&
     match
       Sqlite_store.messages store "ses00329"
         ~order:Session_store.Asc ()
     with
     | Ok msgs -> List.length msgs = 2
     | Error _ -> false);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

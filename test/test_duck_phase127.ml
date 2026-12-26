(* Phase 127: asset/blob_ref second-phase caller rewiring
   to the classified twins (sqlite_store inline
   append_message / update_message / delete_message).

   Phase 126 rewired the message+part write face, but the
   second phase of the same three writes still ran plain:
   duck_blob_refs read a corrupt blob_v2 segment as "no
   existing blob" and blind-inserted a duplicate catalog
   row, read a corrupt blob_ref_v2 segment as "not
   referenced" through the plain exists probe, and put
   refs through the plain put; duck_asset_rows read a
   corrupt blob_v2 segment as "no blob" and wrote asset
   rows with the blob link silently dropped;
   update/delete ignored the plain
   session_asset_delete_message result and persisted
   after a partial cascade, with the message/part phase
   already persisted before the second phase even ran.
   This phase preflights the three second-phase tables
   (blob_v2 / blob_ref_v2 / session_asset) before any
   mutation when the second phase will touch them, and
   rewires the shared helpers to the classified twins:
   storage failures are an Error plus a stderr line with
   zero duck-file writes, caller-shape refusals keep
   their historical silent Invalid wording, the
   broken-backend defaults are unchanged, a text-only
   append (no blob refs, no asset drafts) still does not
   touch the second-phase tables, and the sqlite path is
   untouched.  Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase127.exe
     _build/default/test/test_duck_phase127.exe *)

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
      | 9 -> Duck_db.Text "phase127"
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

let png_b64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="

let image_message id =
  Message.user ~id
    ~files:
      [ Message.Object
          [ ("data", Message.String png_b64);
            ("mime", Message.String "image/png");
            ("name", Message.String "pic127.png") ] ]
    "look127"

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

let () =
  let dir = temp_dir "duck_phase127" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: second-phase semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store dir path in
  check "clean append image seq 200, get_message some"
    (Sqlite_store.append_message store "ses00001"
       (image_message "msg_00201") = Ok 200
     &&
     match Sqlite_store.get_message store "msg_00201" with
     | Ok (Some (sid, m)) ->
         sid = "ses00001" && Message.id m = "msg_00201"
     | _ -> false);
  check "clean update true, update/delete missing false"
    (Sqlite_store.update_message store "ses00001"
       (Message.user ~id:"msg_00042" "edited127") = Ok true
     && Sqlite_store.update_message store "ses00001"
          (Message.user ~id:"msg_missing" "nope127") = Ok false
     && Sqlite_store.delete_message store "msg_missing" = Ok false);
  check "clean delete true, get_message None after"
    (Sqlite_store.delete_message store "msg_00043" = Ok true
     && Sqlite_store.get_message store "msg_00043" = Ok None);
  Sqlite_store.close store;

  (* ---- corrupt second-phase segments: append(image) /
     update / delete refuse loudly before any mutation,
     never a blind duplicate, a dropped blob link, or a
     persisted partial cascade ---- *)
  List.iter
    (fun (label, marker, family) ->
      let path = at ("corrupt_" ^ label ^ ".db") in
      let duck_path = corrupt_with path marker in
      let store = open_store dir path in
      let before = read_file duck_path in
      let appended, err =
        capture_stderr dir (fun () ->
            Sqlite_store.append_message store "ses00001"
              (image_message "msg_00201"))
      in
      check
        ("corrupt " ^ label
         ^ ": append image Error, stderr, zero writes")
        (is_error appended && contains err family
         && contains err "failed"
         && read_file duck_path = before);
      let updated, err =
        capture_stderr dir (fun () ->
            Sqlite_store.update_message store "ses00001"
              (Message.user ~id:"msg_00042" "edited127"))
      in
      check
        ("corrupt " ^ label
         ^ ": update Error not Ok true, stderr, zero writes")
        (is_error updated && contains err family
         && contains err "failed"
         && read_file duck_path = before);
      let deleted, err =
        capture_stderr dir (fun () ->
            Sqlite_store.delete_message store "msg_00042")
      in
      check
        ("corrupt " ^ label
         ^ ": delete Error not Ok true, stderr, zero writes")
        (is_error deleted && contains err family
         && contains err "failed"
         && read_file duck_path = before);
      Sqlite_store.close store)
    [ ("blob_v2", "bv2val00042", "blob_v2");
      ("blob_ref_v2", "refmsg00042", "blob_ref_v2");
      ("session_asset", "assetval00042", "session_asset") ];

  (* ---- corrupt session_asset, text-only append: no
     blob refs and no asset drafts, second phase is not
     touched, historical Ok shape kept ---- *)
  let path = at "corrupt_asset_text.db" in
  ignore (corrupt_with path "assetval00042");
  let store = open_store dir path in
  check "corrupt asset: text-only append still Ok seq 200"
    (Sqlite_store.append_message store "ses00001"
       (Message.user ~id:"msg_00201" "hello127") = Ok 200);
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store dir (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"proj1"
       ~worktree:"/work" ());
  let location =
    { Sqlite_store.project_id = "proj1"; directory = "/work";
      slug = "s"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  check "sqlite create/append image/update/delete unchanged"
    (Result.is_ok
       (Sqlite_store.put_session store ~location
          (Session.create ~title:"phase127" "ses00127"))
     && Result.is_ok
          (Sqlite_store.append_message store "ses00127"
             (image_message "msg_00127"))
     && Sqlite_store.update_message store "ses00127"
          (Message.user ~id:"msg_00127" "edited127") = Ok true
     && Sqlite_store.update_message store "ses00127"
          (Message.user ~id:"msg_missing" "nope127") = Ok false
     && Sqlite_store.delete_message store "msg_00127" = Ok true
     && Sqlite_store.delete_message store "msg_00127" = Ok false
     && Sqlite_store.get_message store "msg_00127" = Ok None);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

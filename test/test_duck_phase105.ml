(* Phase 105: p15-family domain-write classified errors
   (23 write twins: artifact / automation / blob / blob_ref /
   blob_v2 / blob_ref_v2 / credential / env_secret).

   The p15 cores have been classified since phases 94/104,
   but the domain surface still answered corrupt / io /
   no-table refusals as indistinguishable bare strings, and
   [blob_v2_update] swallowed its getter outright: a corrupt
   segment, a deleted base file and a missing table all read
   as "no such row" ([Ok false]), so a caller could not tell
   a lost update from an absent blob.

   This phase adds [_classified] twins for all 23 writes.
   Kind at the raise site, historical message verbatim.
   Plain forms keep their exact historical behaviour,
   [blob_v2_update]'s swallowing included -- its twin reads
   classified first, refuses, and writes nothing.  This test
   pins both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase105.exe
     _build/default/test/test_duck_phase105.exe *)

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

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let msg_of = function
  | Error (e : Duck_db.classified_error) -> Some e.message
  | Ok _ -> None

let die = function Ok x -> x | Error e -> failwith e
let u r = Result.map (fun _ -> ()) r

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

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let art i =
  { Duck_domain.art_id = Printf.sprintf "art%05d" i;
    art_project_id = "prj00001"; art_session_id = None;
    art_directory = "/wt"; art_provider = "p";
    art_title = Printf.sprintf "ttl%05d" i; art_entry = "e";
    art_url = "u"; art_visibility = None; art_destination = None;
    art_manifest = None; art_receipt = None;
    art_created = Int64.of_int i; art_updated = Int64.of_int i }

let aut i =
  { Duck_domain.aut_id = Printf.sprintf "aut%05d" i;
    aut_project_id = "prj00001"; aut_session_id = None;
    aut_directory = "/wt"; aut_name = Printf.sprintf "autn%05d" i;
    aut_trigger = None; aut_tz = "UTC"; aut_action = None;
    aut_status = "idle"; aut_next_due_at = None; aut_expires_at = None;
    aut_run_count = 0L; aut_failures = 0L; aut_last_run_at = None;
    aut_last_message_id = None; aut_last_outcome = None;
    aut_last_output = None; aut_timeout = None; aut_retry_at = None;
    aut_state = None; aut_event_position = None;
    aut_created = Int64.of_int i; aut_updated = Int64.of_int i }

let blo i =
  { Duck_domain.blo_hash = Printf.sprintf "blo%05d" i;
    blo_mime = "text/plain"; blo_bytes = 8L; blo_width = None;
    blo_height = None; blo_data = Printf.sprintf "dat%05d" i;
    blo_created = Int64.of_int i }

let bref i =
  { Duck_domain.bref_session_id = "ses00001";
    bref_message_id = Printf.sprintf "msg%05d" i;
    bref_hash = Printf.sprintf "blo%05d" i; bref_seq = Int64.of_int i }

let bv2 i =
  { Duck_domain.bv2_id = Printf.sprintf "bv2%05d" i; bv2_session_id = None;
    bv2_hash = Printf.sprintf "hsh%05d" i; bv2_mime = "text/plain";
    bv2_bytes = 8L; bv2_name = Some (Printf.sprintf "nam%05d" i);
    bv2_width = None; bv2_height = None; bv2_duration_ms = None;
    bv2_metadata = None; bv2_created = Int64.of_int i;
    bv2_updated = Int64.of_int i }

let br2 i =
  { Duck_domain.br2_session_id = "ses00001";
    br2_message_id = Printf.sprintf "brm%05d" i;
    br2_blob_id = Printf.sprintf "bv2%05d" i; br2_seq = Int64.of_int i }

let crd i =
  { Duck_domain.cr_id = Printf.sprintf "crd%05d" i; cr_integration_id = None;
    cr_label = "lab"; cr_value = Printf.sprintf "val%05d" i;
    cr_connector_id = None; cr_method_id = None; cr_active = None;
    cr_created = Int64.of_int i; cr_updated = Int64.of_int i }

let es i =
  { Duck_domain.es_id = Printf.sprintf "es%05d" i;
    es_name = Printf.sprintf "env%05d" i; es_scope = "project";
    es_scope_key = "prj00001"; es_project_id = Some "prj00001";
    es_value = Printf.sprintf "sec%05d" i;
    es_created = Int64.of_int i; es_updated = Int64.of_int i }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.artifact_init db);
  die (Duck_domain.automation_init db);
  die (Duck_domain.blob_init db);
  die (Duck_domain.blob_ref_init db);
  die (Duck_domain.blob_v2_init db);
  die (Duck_domain.blob_ref_v2_init db);
  die (Duck_domain.credential_init db);
  die (Duck_domain.env_secret_init db);
  die (Duck_domain.project_ensure db ~id:"prj00001" ~worktree:"/wt" ~now_ms:1L);
  die
    (Duck_domain.session_v2_upsert db
       (List.init 37 (fun j ->
            match j with
            | 0 -> Duck_db.Text "ses00001"
            | 1 -> Duck_db.Text "prj00001"
            | 9 -> Duck_db.Text "sestitle00001"
            | 27 -> Duck_db.Int 1L
            | 28 -> Duck_db.Int 1L
            | _ -> Duck_db.Null)));
  for i = 1 to 200 do
    die (Duck_domain.artifact_put db (art i));
    die (Duck_domain.automation_put db (aut i));
    die (Duck_domain.blob_put db (blo i));
    die (Duck_domain.blob_ref_put db (bref i));
    die (Duck_domain.blob_v2_insert db (bv2 i));
    die (Duck_domain.blob_ref_v2_put db (br2 i));
    die (Duck_domain.credential_put db (crd i));
    die (Duck_domain.env_secret_put db (es i))
  done;
  die (Duck_db.save db path)

(* All 23 twins, in a fixed order, on a fixture where every
   write must refuse (no table / corrupt / io / replaced). *)
let twins_kinds db =
  [ kind_of (u (Duck_domain.artifact_put_classified db (art 42)));
    kind_of (u (Duck_domain.artifact_delete_classified db "art00042"));
    kind_of (u (Duck_domain.automation_put_classified db (aut 42)));
    kind_of (u (Duck_domain.automation_delete_classified db "aut00042"));
    kind_of (u (Duck_domain.blob_put_classified db (blo 42)));
    kind_of (u (Duck_domain.blob_delete_classified db "blo00042"));
    kind_of (u (Duck_domain.blob_ref_put_classified db (bref 42)));
    kind_of
      (u (Duck_domain.blob_ref_delete_classified db "ses00001" "msg00042"
            "blo00042"));
    kind_of (u (Duck_domain.blob_ref_delete_session_classified db "ses00001"));
    kind_of (u (Duck_domain.blob_ref_delete_hash_classified db "blo00042"));
    kind_of (u (Duck_domain.blob_v2_insert_classified db (bv2 201)));
    kind_of (u (Duck_domain.blob_v2_put_classified db (bv2 42)));
    kind_of
      (u (Duck_domain.blob_v2_update_classified db "bv200042"
            ~name:(Some "x") ~metadata:None ~updated:9L));
    kind_of (u (Duck_domain.blob_v2_delete_classified db "bv200042"));
    kind_of (u (Duck_domain.blob_ref_v2_put_classified db (br2 42)));
    kind_of
      (u (Duck_domain.blob_ref_v2_delete_classified db "ses00001" "brm00042"
            "bv200042"));
    kind_of
      (u (Duck_domain.blob_ref_v2_delete_session_classified db "ses00001"));
    kind_of (u (Duck_domain.blob_ref_v2_delete_blob_classified db "bv200042"));
    kind_of (u (Duck_domain.credential_put_classified db (crd 42)));
    kind_of (u (Duck_domain.credential_delete_classified db "crd00042"));
    kind_of (u (Duck_domain.env_secret_put_classified db (es 42)));
    kind_of (u (Duck_domain.env_secret_delete_classified db "prj00001" "env00042"));
    kind_of (u (Duck_domain.env_secret_delete_project_classified db "prj00001"))
  ]

(* The 23 plain forms in the same order; [blob_v2_update]'s
   swallowing [Ok false] is rendered as a string so the whole
   shape list can be pinned at once. *)
let plain_shapes db =
  let s r = match r with Ok _ -> "Ok" | Error e -> e in
  [ s (Duck_domain.artifact_put db (art 42));
    s (Duck_domain.artifact_delete db "art00042");
    s (Duck_domain.automation_put db (aut 42));
    s (Duck_domain.automation_delete db "aut00042");
    s (Duck_domain.blob_put db (blo 42));
    s (Duck_domain.blob_delete db "blo00042");
    s (Duck_domain.blob_ref_put db (bref 42));
    s (Duck_domain.blob_ref_delete db "ses00001" "msg00042" "blo00042");
    s (Duck_domain.blob_ref_delete_session db "ses00001");
    s (Duck_domain.blob_ref_delete_hash db "blo00042");
    s (Duck_domain.blob_v2_insert db (bv2 201));
    s (Duck_domain.blob_v2_put db (bv2 42));
    (match
       Duck_domain.blob_v2_update db "bv200042" ~name:(Some "x")
         ~metadata:None ~updated:9L
     with
     | Ok false -> "Ok false"
     | Ok true -> "Ok true"
     | Error e -> e);
    s (Duck_domain.blob_v2_delete db "bv200042");
    s (Duck_domain.blob_ref_v2_put db (br2 42));
    s (Duck_domain.blob_ref_v2_delete db "ses00001" "brm00042" "bv200042");
    s (Duck_domain.blob_ref_v2_delete_session db "ses00001");
    s (Duck_domain.blob_ref_v2_delete_blob db "bv200042");
    s (Duck_domain.credential_put db (crd 42));
    s (Duck_domain.credential_delete db "crd00042");
    s (Duck_domain.env_secret_put db (es 42));
    s (Duck_domain.env_secret_delete db "prj00001" "env00042");
    s (Duck_domain.env_secret_delete_project db "prj00001") ]

let tables =
  [ "artifact"; "automation"; "blob"; "blob_ref"; "blob_v2";
    "blob_ref_v2"; "credential"; "env_secret" ]

let counts db = List.map (Duck_db.table_row_count db) tables

let () =
  let dir = temp_dir "duck_phase105" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "23 twins success"
    (Duck_domain.artifact_put_classified db (art 201) = Ok ()
    && Duck_domain.artifact_put_classified db
         { (art 42) with art_title = "renamed42" }
       = Ok ()
    && Duck_db.table_row_count db "artifact" = 201
    && Duck_domain.artifact_delete_classified db "art00201" = Ok true
    && Duck_domain.artifact_delete_classified db "art00201" = Ok false
    && Duck_domain.automation_put_classified db (aut 201) = Ok ()
    && Duck_domain.automation_delete_classified db "aut00201" = Ok true
    && Duck_domain.blob_put_classified db (blo 201) = Ok ()
    && Duck_domain.blob_ref_put_classified db (bref 201) = Ok ()
    && Duck_domain.blob_ref_delete_classified db "ses00001" "msg00201"
         "blo00201"
       = Ok true
    && Duck_domain.blob_delete_classified db "blo00201" = Ok true
    && Duck_domain.blob_v2_insert_classified db (bv2 201) = Ok ()
    && kind_of (Duck_domain.blob_v2_insert_classified db (bv2 201))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.blob_v2_insert_classified db (bv2 201))
       = Some "UNIQUE constraint failed: blob_v2.id: bv200201"
    && Duck_domain.blob_v2_insert db (bv2 201)
       = Error "UNIQUE constraint failed: blob_v2.id: bv200201"
    && Duck_domain.blob_v2_update_classified db "bv200201"
         ~name:(Some "renamed201") ~metadata:None ~updated:9L
       = Ok true
    && (match Duck_domain.blob_v2_get db "bv200201" with
        | Some r -> r.bv2_name = Some "renamed201" && r.bv2_updated = 9L
        | None -> false)
    && Duck_domain.blob_v2_update_classified db "bv299999" ~name:None
         ~metadata:None ~updated:9L
       = Ok false
    && Duck_domain.blob_v2_put_classified db (bv2 42) = Ok ()
    && Duck_domain.blob_ref_v2_put_classified db (br2 201) = Ok ()
    && Duck_domain.blob_ref_v2_delete_classified db "ses00001" "brm00201"
         "bv200201"
       = Ok true
    && Duck_domain.blob_v2_delete_classified db "bv200201" = Ok true
    && Duck_domain.credential_put_classified db (crd 201) = Ok ()
    && Duck_domain.credential_delete_classified db "crd00201" = Ok true
    && Duck_domain.env_secret_put_classified db (es 201) = Ok ()
    && Duck_domain.env_secret_delete_classified db "prj00001" "env00201"
       = Ok true
    && Duck_domain.blob_ref_delete_hash_classified db "blo00001" = Ok 1
    && Duck_domain.blob_ref_delete_session_classified db "ses00001" = Ok 199
    && Duck_domain.blob_ref_v2_delete_blob_classified db "bv200001" = Ok 1
    && Duck_domain.blob_ref_v2_delete_session_classified db "ses00001"
       = Ok 199
    && Duck_domain.env_secret_delete_project_classified db "prj00001"
       = Ok true
    && counts db = [ 200; 200; 200; 0; 200; 0; 200; 0 ]);

  (* ---- other: no such table (plain shapes unchanged;
     update swallows to Ok false, as before) ---- *)
  let e = Duck_db.open_db () in
  check "23 writes no table = other"
    (twins_kinds e = List.init 23 (fun _ -> Some Duck_db.Other_error)
    && msg_of (Duck_domain.artifact_put_classified e (art 42))
       = Some "no such table: artifact"
    && msg_of
         (Duck_domain.blob_v2_update_classified e "bv200042" ~name:None
            ~metadata:None ~updated:9L)
       = Some "no such table: blob_v2"
    && msg_of (Duck_domain.env_secret_delete_project_classified e "prj00001")
       = Some "no such table: env_secret");
  check "plain no-table shapes unchanged (update Ok false pinned)"
    (plain_shapes e
     = [ "no such table: artifact"; "no such table: artifact";
         "no such table: automation"; "no such table: automation";
         "no such table: blob"; "no such table: blob";
         "no such table: blob_ref"; "no such table: blob_ref";
         "no such table: blob_ref"; "no such table: blob_ref";
         "no such table: blob_v2"; "no such table: blob_v2"; "Ok false";
         "no such table: blob_v2"; "no such table: blob_ref_v2";
         "no such table: blob_ref_v2"; "no such table: blob_ref_v2";
         "no such table: blob_ref_v2"; "no such table: credential";
         "no such table: credential"; "no such table: env_secret";
         "no such table: env_secret"; "no such table: env_secret" ]);

  (* ---- other: cell bound / FK, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let fk =
    Duck_domain.env_secret_put_classified db
      { (es 201) with es_project_id = Some "prj99999" }
  in
  check "cell bound / FK = other, message = plain, nothing written"
    (kind_of
       (Duck_domain.blob_put_classified db { (blo 201) with blo_data = big })
     = Some Duck_db.Other_error
    && Duck_domain.blob_put db { (blo 201) with blo_data = big }
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.credential_put_classified db
            { (crd 201) with cr_value = big })
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.blob_v2_update_classified db "bv200042"
            ~name:(Some big) ~metadata:None ~updated:9L)
       = Some Duck_db.Other_error
    && Duck_domain.blob_v2_update db "bv200042" ~name:(Some big)
         ~metadata:None ~updated:9L
       = Error "cell over 16777216 bytes"
    && kind_of fk = Some Duck_db.Other_error
    && Duck_domain.env_secret_put db
         { (es 201) with es_project_id = Some "prj99999" }
       = Error (Option.get (msg_of fk))
    && kind_of
         (Duck_domain.blob_ref_put_classified db
            { (bref 201) with bref_hash = "blo99999" })
       = Some Duck_db.Other_error
    && counts db = List.init 8 (fun _ -> 200));

  (* ---- corrupt segment, one table at a time ---- *)
  let corrupt_check label marker table twins plain =
    match find_sub clean_data marker with
    | None -> check (label ^ " fixture locates row") false
    | Some pos ->
        let p = at ("corrupt_" ^ table ^ ".duck") in
        write_file p (flip clean_data (pos + 5));
        let db = die (Duck_db.load p) in
        check label
          (twins db && plain db
          && Duck_db.table_row_count db table = 200)
  in
  let corrupt = Some Duck_db.Corrupt_file in
  let bare = "corrupt db file: frame checksum mismatch" in
  corrupt_check "corrupt artifact: twins corrupt, plain bare" "ttl00042"
    "artifact"
    (fun db ->
      kind_of (u (Duck_domain.artifact_put_classified db (art 42))) = corrupt
      && msg_of (Duck_domain.artifact_put_classified db (art 42)) = Some bare
      && kind_of (u (Duck_domain.artifact_delete_classified db "art00042"))
         = corrupt)
    (fun db ->
      Duck_domain.artifact_put db (art 42) = Error bare
      && Duck_domain.artifact_delete db "art00042" = Error bare);
  corrupt_check "corrupt automation: twins corrupt, plain bare"
    "autn00042" "automation"
    (fun db ->
      kind_of (u (Duck_domain.automation_put_classified db (aut 42))) = corrupt
      && kind_of (u (Duck_domain.automation_delete_classified db "aut00042"))
         = corrupt)
    (fun db ->
      Duck_domain.automation_put db (aut 42) = Error bare
      && Duck_domain.automation_delete db "aut00042" = Error bare);
  corrupt_check "corrupt blob: twins corrupt, plain bare" "dat00042"
    "blob"
    (fun db ->
      kind_of (u (Duck_domain.blob_put_classified db (blo 42))) = corrupt
      && kind_of (u (Duck_domain.blob_delete_classified db "blo00042"))
         = corrupt)
    (fun db ->
      Duck_domain.blob_put db (blo 42) = Error bare
      && Duck_domain.blob_delete db "blo00042" = Error bare);
  corrupt_check "corrupt blob_ref: twins corrupt, plain bare" "msg00042"
    "blob_ref"
    (fun db ->
      kind_of (u (Duck_domain.blob_ref_put_classified db (bref 42))) = corrupt
      && kind_of
           (u (Duck_domain.blob_ref_delete_classified db "ses00001" "msg00042"
                 "blo00042"))
         = corrupt
      && kind_of (u (Duck_domain.blob_ref_delete_session_classified db "ses00001"))
         = corrupt
      && kind_of (u (Duck_domain.blob_ref_delete_hash_classified db "blo00042"))
         = corrupt)
    (fun db ->
      Duck_domain.blob_ref_put db (bref 42) = Error bare
      && Duck_domain.blob_ref_delete db "ses00001" "msg00042" "blo00042"
         = Error bare
      && Duck_domain.blob_ref_delete_session db "ses00001" = Error bare
      && Duck_domain.blob_ref_delete_hash db "blo00042" = Error bare);
  corrupt_check
    "corrupt blob_v2: twins corrupt, plain update Ok false (pinned)"
    "nam00042" "blob_v2"
    (fun db ->
      kind_of (u (Duck_domain.blob_v2_insert_classified db (bv2 201)))
      = corrupt
      && kind_of (u (Duck_domain.blob_v2_put_classified db (bv2 42))) = corrupt
      && kind_of
           (u (Duck_domain.blob_v2_update_classified db "bv200042"
                 ~name:(Some "x") ~metadata:None ~updated:9L))
         = corrupt
      && msg_of
           (Duck_domain.blob_v2_update_classified db "bv200042"
              ~name:(Some "x") ~metadata:None ~updated:9L)
         = Some bare
      && kind_of (u (Duck_domain.blob_v2_delete_classified db "bv200042"))
         = corrupt)
    (fun db ->
      Duck_domain.blob_v2_insert db (bv2 201) = Error bare
      && Duck_domain.blob_v2_put db (bv2 42) = Error bare
      && Duck_domain.blob_v2_update db "bv200042" ~name:(Some "x")
           ~metadata:None ~updated:9L
         = Ok false
      && Duck_domain.blob_v2_delete db "bv200042" = Error bare);
  corrupt_check "corrupt blob_ref_v2: twins corrupt, plain bare"
    "brm00042" "blob_ref_v2"
    (fun db ->
      kind_of (u (Duck_domain.blob_ref_v2_put_classified db (br2 42)))
      = corrupt
      && kind_of
           (u (Duck_domain.blob_ref_v2_delete_classified db "ses00001"
                 "brm00042" "bv200042"))
         = corrupt
      && kind_of
           (u (Duck_domain.blob_ref_v2_delete_session_classified db "ses00001"))
         = corrupt
      && kind_of
           (u (Duck_domain.blob_ref_v2_delete_blob_classified db "bv200042"))
         = corrupt)
    (fun db ->
      Duck_domain.blob_ref_v2_put db (br2 42) = Error bare
      && Duck_domain.blob_ref_v2_delete db "ses00001" "brm00042" "bv200042"
         = Error bare
      && Duck_domain.blob_ref_v2_delete_session db "ses00001" = Error bare
      && Duck_domain.blob_ref_v2_delete_blob db "bv200042" = Error bare);
  corrupt_check "corrupt credential: twins corrupt, plain bare"
    "val00042" "credential"
    (fun db ->
      kind_of (u (Duck_domain.credential_put_classified db (crd 42))) = corrupt
      && kind_of (u (Duck_domain.credential_delete_classified db "crd00042"))
         = corrupt)
    (fun db ->
      Duck_domain.credential_put db (crd 42) = Error bare
      && Duck_domain.credential_delete db "crd00042" = Error bare);
  corrupt_check "corrupt env_secret: twins corrupt, plain bare"
    "sec00042" "env_secret"
    (fun db ->
      kind_of (u (Duck_domain.env_secret_put_classified db (es 42))) = corrupt
      && kind_of
           (u (Duck_domain.env_secret_delete_classified db "prj00001" "env00042"))
         = corrupt
      && kind_of
           (u (Duck_domain.env_secret_delete_project_classified db "prj00001"))
         = corrupt)
    (fun db ->
      Duck_domain.env_secret_put db (es 42) = Error bare
      && Duck_domain.env_secret_delete db "prj00001" "env00042" = Error bare
      && Duck_domain.env_secret_delete_project db "prj00001" = Error bare);

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: 23 twins = io, zero write"
    (twins_kinds db = List.init 23 (fun _ -> Some Duck_db.Io_error)
    && msg_of (Duck_domain.artifact_put_classified db (art 42))
       = Some "load: No such file or directory"
    && counts db = List.init 8 (fun _ -> 200));
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain bare io, update Ok false (pinned)"
    (plain_shapes db
     = List.mapi
         (fun i _ ->
           if i = 12 then "Ok false" else "load: No such file or directory")
         (List.init 23 (fun i -> i))
    && counts db = List.init 8 (fun _ -> 200));

  (* ---- other: base file replaced under us ---- *)
  let p = at "replaced.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  let other = at "other.duck" in
  seed other;
  (* phase 288: an identical-copy rename now rebinds
     (phase 287/288), so the replaced-base refusal
     pin uses different content: same size, middle
     byte flipped *)
  let other_data = read_file other in
  write_file other
    (flip other_data (String.length other_data / 2));
  Unix.rename other p;
  check "replaced base: 23 twins = other, zero write"
    (twins_kinds db = List.init 23 (fun _ -> Some Duck_db.Other_error)
    && counts db = List.init 8 (fun _ -> 200));

  (* ---- threads: classified put under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              let n = 1000 + (t * 100) + i in
              match Duck_domain.artifact_put_classified db (art n) with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified artifact_put hammer clean"
    (!errors = 0 && Duck_db.table_row_count db "artifact" = 600);

  Printf.printf "phase105: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

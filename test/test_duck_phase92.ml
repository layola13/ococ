(* Phase 92: artifact / automation / blob-family
   domain-getter classified errors.

   Phase 85-91 classified the query, keyed-write, sync,
   generic-write, identity, core, structure/identity,
   instruction/inbox/job/event and session-content/
   permission/event-sequence getters.  The artifact /
   automation / blob family still swallowed every failure
   as missing/empty/false: a corrupt artifact table
   answered [artifact_get = None] (no such artifact), a
   corrupt automation as no scheduled job (missed or
   duplicated run), a corrupt blob/blob_v2 catalog as no
   such attachment (re-upload, or reclaim treating live
   bytes as unreferenced), corrupt blob_ref/blob_ref_v2
   as no references.  Deleted base file and missing table
   answered identically to a genuinely missing row.

   This phase adds [_classified] twins for artifact
   (all/get/list), automation (all/get/list), blob
   (all/get/list), blob_ref (all/list_session), blob_v2
   (all/get/list/hash_exists) and blob_ref_v2
   (all/list_session/exists_blob), on the phase-88/89
   classified keyed_first/keyed_list/scan_list_by/
   p15_all/keyed_meta cores (kind at the raise site,
   historical message verbatim; the option/list/bool
   forms keep their exact historical behaviour,
   swallowing included).  Missing rows stay [Ok None] /
   [Ok []] / [Ok false].  The two exists twins read
   covering metadata when the segment is there, so row
   corruption stays invisible to them (phase-88
   session_v2_exists visibility, unchanged).

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase92.exe
     _build/default/test/test_duck_phase92.exe *)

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

let die = function Ok x -> x | Error e -> failwith e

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

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  let cells =
    List.init 37 (fun j ->
        match j with
        | 0 -> Duck_db.Text "ses00001"
        | 1 -> Duck_db.Text "prj00001"
        | _ -> Duck_db.Null)
  in
  die (Duck_domain.session_v2_upsert db cells);
  die (Duck_domain.artifact_init db);
  die (Duck_domain.automation_init db);
  die (Duck_domain.blob_init db);
  die (Duck_domain.blob_ref_init db);
  die (Duck_domain.blob_v2_init db);
  die (Duck_domain.blob_ref_v2_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.artifact_put db
         { Duck_domain.art_id = Printf.sprintf "art%05d" i;
           art_project_id = "prj00001";
           art_session_id = Some "ses00001";
           art_directory = "/d";
           art_provider = "p";
           art_title = Printf.sprintf "artval%05d" i;
           art_entry = "e";
           art_url = "u";
           art_visibility = None;
           art_destination = None;
           art_manifest = None;
           art_receipt = None;
           art_created = Int64.of_int i;
           art_updated = Int64.of_int i });
    die
      (Duck_domain.automation_put db
         { Duck_domain.aut_id = Printf.sprintf "aut%05d" i;
           aut_project_id = "prj00001";
           aut_session_id = Some "ses00001";
           aut_directory = "/d";
           aut_name = Printf.sprintf "autval%05d" i;
           aut_trigger = None;
           aut_tz = "UTC";
           aut_action = None;
           aut_status = "active";
           aut_next_due_at = None;
           aut_expires_at = None;
           aut_run_count = 0L;
           aut_failures = 0L;
           aut_last_run_at = None;
           aut_last_message_id = None;
           aut_last_outcome = None;
           aut_last_output = None;
           aut_timeout = None;
           aut_retry_at = None;
           aut_state = None;
           aut_event_position = None;
           aut_created = Int64.of_int i;
           aut_updated = Int64.of_int i });
    die
      (Duck_domain.blob_put db
         { Duck_domain.blo_hash = Printf.sprintf "blohash%05d" i;
           blo_mime = "text/plain";
           blo_bytes = 10L;
           blo_width = None;
           blo_height = None;
           blo_data = Printf.sprintf "bloval%05d" i;
           blo_created = Int64.of_int i });
    die
      (Duck_domain.blob_ref_put db
         { Duck_domain.bref_session_id = "ses00001";
           bref_message_id = Printf.sprintf "brefmsg%05d" i;
           bref_hash = Printf.sprintf "blohash%05d" i;
           bref_seq = Int64.of_int i });
    die
      (Duck_domain.blob_v2_put db
         { Duck_domain.bv2_id = Printf.sprintf "bv2%05d" i;
           bv2_session_id = Some "ses00001";
           bv2_hash = Printf.sprintf "bv2hash%05d" i;
           bv2_mime = "text/plain";
           bv2_bytes = 10L;
           bv2_name = Some (Printf.sprintf "bv2val%05d" i);
           bv2_width = None;
           bv2_height = None;
           bv2_duration_ms = None;
           bv2_metadata = None;
           bv2_created = Int64.of_int i;
           bv2_updated = Int64.of_int i });
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = "ses00001";
           br2_message_id = Printf.sprintf "br2msg%05d" i;
           br2_blob_id = Printf.sprintf "bv2%05d" i;
           br2_seq = Int64.of_int i })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("artifact", "id"); ("automation", "id"); ("blob", "hash");
      ("blob_ref", "session_id"); ("blob_v2", "id");
      ("blob_v2", "hash"); ("blob_ref_v2", "session_id");
      ("blob_ref_v2", "blob_id") ];
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase92" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "artifact get/all/list_classified = plain"
    (match
       ( Duck_domain.artifact_get_classified db "art00042",
         Duck_domain.artifact_all_classified db,
         Duck_domain.artifact_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.art_title = "artval00042"
         && Duck_domain.artifact_get db "art00042" = Some r
         && all = Duck_domain.artifact_all db
         && list = Duck_domain.artifact_list db
         && List.length list = 200
         && (List.hd list).Duck_domain.art_id = "art00200"
     | _ -> false);
  check "automation get/all/list_classified = plain"
    (match
       ( Duck_domain.automation_get_classified db "aut00042",
         Duck_domain.automation_all_classified db,
         Duck_domain.automation_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.aut_name = "autval00042"
         && Duck_domain.automation_get db "aut00042" = Some r
         && all = Duck_domain.automation_all db
         && list = Duck_domain.automation_list db
         && (List.hd list).Duck_domain.aut_id = "aut00001"
     | _ -> false);
  check "blob get/all/list_classified = plain"
    (match
       ( Duck_domain.blob_get_classified db "blohash00042",
         Duck_domain.blob_all_classified db,
         Duck_domain.blob_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.blo_data = "bloval00042"
         && Duck_domain.blob_get db "blohash00042" = Some r
         && all = Duck_domain.blob_all db
         && list = Duck_domain.blob_list db
         && (List.hd list).Duck_domain.blo_hash = "blohash00001"
     | _ -> false);
  check "blob_ref all/list_session_classified = plain"
    (match
       ( Duck_domain.blob_ref_all_classified db,
         Duck_domain.blob_ref_list_session_classified db "ses00001" )
     with
     | Ok all, Ok list ->
         all = Duck_domain.blob_ref_all db
         && list = Duck_domain.blob_ref_list_session db "ses00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.bref_message_id = "brefmsg00001"
     | _ -> false);
  check "blob_v2 get/all/list/hash_exists_classified = plain"
    (match
       ( Duck_domain.blob_v2_get_classified db "bv200042",
         Duck_domain.blob_v2_all_classified db,
         Duck_domain.blob_v2_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.bv2_name = Some "bv2val00042"
         && Duck_domain.blob_v2_get db "bv200042" = Some r
         && all = Duck_domain.blob_v2_all db
         && list = Duck_domain.blob_v2_list db
         && (List.hd list).Duck_domain.bv2_id = "bv200200"
         && Duck_domain.blob_v2_hash_exists_classified db "bv2hash00042"
            = Ok true
         && Duck_domain.blob_v2_hash_exists db "bv2hash00042"
     | _ -> false);
  check "blob_ref_v2 all/list_session/exists_blob_classified = plain"
    (match
       ( Duck_domain.blob_ref_v2_all_classified db,
         Duck_domain.blob_ref_v2_list_session_classified db "ses00001" )
     with
     | Ok all, Ok list ->
         all = Duck_domain.blob_ref_v2_all db
         && list = Duck_domain.blob_ref_v2_list_session db "ses00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.br2_message_id = "br2msg00001"
         && Duck_domain.blob_ref_v2_exists_blob_classified db "bv200042"
            = Ok true
         && Duck_domain.blob_ref_v2_exists_blob db "bv200042"
     | _ -> false);
  check "missing rows Ok None/[]/false, not errors"
    (Duck_domain.artifact_get_classified db "missing" = Ok None
    && Duck_domain.automation_get_classified db "missing" = Ok None
    && Duck_domain.blob_get_classified db "missing" = Ok None
    && Duck_domain.blob_v2_get_classified db "missing" = Ok None
    && Duck_domain.blob_ref_list_session_classified db "missing" = Ok []
    && Duck_domain.blob_ref_v2_list_session_classified db "missing"
       = Ok []
    && Duck_domain.blob_v2_hash_exists_classified db "missing" = Ok false
    && Duck_domain.blob_ref_v2_exists_blob_classified db "missing"
       = Ok false);

  (* ---- other: no such table (plain still swallows) ---- *)
  let empty = Duck_db.open_db () in
  let r = Duck_domain.artifact_get_classified empty "x" in
  check "artifact_get no table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && (match r with
        | Error e -> e.Duck_db.message = "no such table: artifact"
        | Ok _ -> false)
    && Duck_domain.artifact_get empty "x" = None);
  check "artifact/automation/blob all/list/get no table = other"
    (kind_of (Duck_domain.artifact_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.artifact_list_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.automation_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.automation_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.automation_list_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_list_classified empty)
       = Some Duck_db.Other_error
    && Duck_domain.artifact_all empty = []
    && Duck_domain.automation_list empty = []
    && Duck_domain.blob_get empty "x" = None);
  check "blob_ref/blob_v2/blob_ref_v2 no table = other"
    (kind_of (Duck_domain.blob_ref_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_ref_list_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_v2_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_v2_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_v2_list_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_v2_hash_exists_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_ref_v2_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_ref_v2_list_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.blob_ref_v2_exists_blob_classified empty "x")
       = Some Duck_db.Other_error
    && Duck_domain.blob_ref_all empty = []
    && not (Duck_domain.blob_v2_hash_exists empty "x")
    && not (Duck_domain.blob_ref_v2_exists_blob empty "x"));

  (* ---- corrupt: one table's segment row byte ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f (die (Duck_db.load p))
  in
  corrupt_case "artval00042" "corrupt_artifact" (fun db ->
      check "corrupt artifact get/all/list = corrupt (plain swallows)"
        (kind_of (Duck_domain.artifact_get_classified db "art00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.artifact_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.artifact_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.artifact_get db "art00042" = None
        && Duck_domain.artifact_list db = []));
  corrupt_case "autval00042" "corrupt_automation" (fun db ->
      check "corrupt automation get/all/list = corrupt"
        (kind_of (Duck_domain.automation_get_classified db "aut00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.automation_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.automation_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.automation_get db "aut00042" = None
        && Duck_domain.automation_list db = []));
  corrupt_case "bloval00042" "corrupt_blob" (fun db ->
      check "corrupt blob get/all/list = corrupt"
        (kind_of (Duck_domain.blob_get_classified db "blohash00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.blob_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.blob_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.blob_get db "blohash00042" = None
        && Duck_domain.blob_list db = []));
  corrupt_case "brefmsg00042" "corrupt_blob_ref" (fun db ->
      check "corrupt blob_ref all/list_session = corrupt"
        (kind_of (Duck_domain.blob_ref_all_classified db)
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.blob_ref_list_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.blob_ref_all db = []
        && Duck_domain.blob_ref_list_session db "ses00001" = []));
  corrupt_case "bv2val00042" "corrupt_blob_v2" (fun db ->
      check "corrupt blob_v2 get/all/list = corrupt, hash_exists meta Ok"
        (kind_of (Duck_domain.blob_v2_get_classified db "bv200042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.blob_v2_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.blob_v2_list_classified db)
           = Some Duck_db.Corrupt_file
        (* covering meta does not read row bytes *)
        && Duck_domain.blob_v2_hash_exists_classified db "bv2hash00042"
           = Ok true
        && Duck_domain.blob_v2_get db "bv200042" = None
        && Duck_domain.blob_v2_hash_exists db "bv2hash00042"));
  corrupt_case "br2msg00042" "corrupt_blob_ref_v2" (fun db ->
      check "corrupt blob_ref_v2 all/list = corrupt, exists meta Ok"
        (kind_of (Duck_domain.blob_ref_v2_all_classified db)
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.blob_ref_v2_list_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.blob_ref_v2_exists_blob_classified db "bv200042"
           = Ok true
        && Duck_domain.blob_ref_v2_all db = []
        && Duck_domain.blob_ref_v2_exists_blob db "bv200042"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base artifact/automation/blob = io (plain swallows)"
    (kind_of (Duck_domain.artifact_get_classified db "art00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.artifact_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.artifact_list_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.automation_get_classified db "aut00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.automation_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.automation_list_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_get_classified db "blohash00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_list_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.artifact_get db "art00042" = None);
  check "deleted base blob_ref/blob_v2/blob_ref_v2 = io"
    (kind_of (Duck_domain.blob_ref_all_classified db)
     = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.blob_ref_list_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_v2_get_classified db "bv200042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_v2_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_v2_list_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.blob_v2_hash_exists_classified db "bv2hash00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.blob_ref_v2_all_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.blob_ref_v2_list_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.blob_ref_v2_exists_blob_classified db "bv200042")
       = Some Duck_db.Io_error
    && not (Duck_domain.blob_v2_hash_exists db "bv2hash00042"));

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
  check "replaced base artifact_get = other"
    (kind_of (Duck_domain.artifact_get_classified db "art00042")
     = Some Duck_db.Other_error);

  (* ---- threads: classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun _ ->
        Thread.create
          (fun () ->
            for _ = 1 to 250 do
              (match Duck_domain.artifact_get_classified db "art00042" with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              (match
                 Duck_domain.blob_v2_hash_exists_classified db
                   "bv2hash00042"
               with
               | Ok true -> ()
               | _ -> incr errors);
              match
                Duck_domain.blob_ref_v2_list_session_classified db
                  "ses00001"
              with
              | Ok rows when List.length rows = 200 -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified artifact_get+hash_exists+ref_list hammer"
    (!errors = 0);

  Printf.printf "phase92: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

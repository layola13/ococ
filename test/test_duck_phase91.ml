(* Phase 91: session-content / permission / event-sequence
   domain-getter classified errors.

   Phase 88-90 classified the core, structure/identity and
   instruction/inbox/job/event domain getters.  The next
   tier still swallowed every failure as missing/empty: a
   corrupt session_part table answered
   [session_part_list_message = []] (an empty message body),
   a corrupt session_asset as no attachments, a corrupt
   permission table as no granted permissions, a corrupt
   event_sequence as [None] (seq reset on append, duplicate
   seqs).  Deleted base file and missing table answered
   identically to a genuinely missing row.

   This phase adds [_classified] twins for session_part
   (all/count/get/list_message/list_session/list),
   session_asset (all/get/list_session), permission (list)
   and event_sequence (get), on the phase-88 classified
   keyed_first/keyed_list/scan_list_by cores and the
   phase-87 keyed_rows_classified hook (kind at the raise
   site, historical message verbatim; the option/list forms
   keep their exact historical behaviour, swallowing
   included).  Missing rows stay [Ok None] / [Ok []].
   [session_part_count_classified] reads only the header
   row count: it separates a missing table from an empty
   one, segment corruption stays invisible to it.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase91.exe
     _build/default/test/test_duck_phase91.exe *)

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
  die (Duck_domain.session_message_init db);
  ignore
    (die
       (Duck_domain.session_message_append db ~id:"msg00001"
          ~session_id:"ses00001" ~type_:"user" ~created:1L
          ~data:"{}"));
  die (Duck_domain.permission_init db);
  die (Duck_db.event_sequence_init db);
  die (Duck_domain.session_asset_init db);
  die (Duck_domain.session_part_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.permission_insert_ignore db
         { Duck_domain.p_id = Printf.sprintf "prm%05d" i;
           p_project_id = "prj00001";
           p_action = "allow";
           p_resource = Printf.sprintf "permval%05d" i;
           p_created = Int64.of_int i;
           p_updated = Int64.of_int i });
    die
      (Duck_db.event_sequence_put db
         (Printf.sprintf "agg%05d" i) i
         (Some (Printf.sprintf "esown%05d" i)));
    die
      (Duck_domain.session_asset_put db
         { Duck_domain.sa_id = Printf.sprintf "ast%05d" i;
           sa_session_id = "ses00001";
           sa_message_id = "msg00001";
           sa_seq = Int64.of_int i;
           sa_position = Int64.of_int i;
           sa_call_id = None;
           sa_source = "synthetic";
           sa_type = "file";
           sa_mime = "text/plain";
           sa_name = None;
           sa_key = Printf.sprintf "astkey%05d" i;
           sa_blob_id = None;
           sa_path = None;
           sa_environment_id = None;
           sa_bytes = None;
           sa_width = None;
           sa_height = None;
           sa_duration_ms = None;
           sa_text = Some (Printf.sprintf "astval%05d" i);
           sa_created = Int64.of_int i;
           sa_updated = Int64.of_int i });
    die
      (Duck_domain.session_part_insert db
         { Duck_domain.sp_message_id = "msg00001";
           sp_session_id = "ses00001";
           sp_ordinal = i;
           sp_type = "text";
           sp_call_id = None;
           sp_created = Int64.of_int i;
           sp_updated = Int64.of_int i;
           sp_data = Printf.sprintf "prtval%05d" i })
  done;
  die (Duck_db.create_index db "permission" "project_id");
  die (Duck_db.create_index db "event_sequence" "aggregate_id");
  die (Duck_db.create_index db "session_asset" "id");
  die (Duck_db.create_index db "session_asset" "session_id");
  die (Duck_db.create_index db "session_part" "message_id");
  die (Duck_db.create_index db "session_part" "session_id");
  die (Duck_db.save db path)


let () =
  let dir = temp_dir "duck_phase91" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "session_part get/all/list*_classified = plain"
    (match
       ( Duck_domain.session_part_get_classified db "msg00001" 42,
         Duck_domain.session_part_all_classified db,
         Duck_domain.session_part_list_message_classified db "msg00001",
         Duck_domain.session_part_list_session_classified db "ses00001",
         Duck_domain.session_part_list_classified db,
         Duck_domain.session_part_count_classified db )
     with
     | Ok (Some r), Ok all, Ok by_msg, Ok by_ses, Ok list, Ok count ->
         r.Duck_domain.sp_data = "prtval00042"
         && Duck_domain.session_part_get db "msg00001" 42 = Some r
         && all = Duck_domain.session_part_all db
         && by_msg = Duck_domain.session_part_list_message db "msg00001"
         && by_ses = Duck_domain.session_part_list_session db "ses00001"
         && list = Duck_domain.session_part_list db
         && List.length by_msg = 200
         && (List.hd by_msg).Duck_domain.sp_ordinal = 1
         && count = 200 && Duck_domain.session_part_count db = 200
     | _ -> false);
  check "session_part_get_classified missing is Ok None, lists Ok []"
    (Duck_domain.session_part_get_classified db "msg00001" 9999 = Ok None
    && Duck_domain.session_part_list_message_classified db "missing"
       = Ok []
    && Duck_domain.session_part_list_session_classified db "missing"
       = Ok []);
  check "session_asset get/all/list_session_classified = plain"
    (match
       ( Duck_domain.session_asset_get_classified db "ast00042",
         Duck_domain.session_asset_all_classified db,
         Duck_domain.session_asset_list_session_classified db "ses00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.sa_text = Some "astval00042"
         && Duck_domain.session_asset_get db "ast00042" = Some r
         && all = Duck_domain.session_asset_all db
         && list = Duck_domain.session_asset_list_session db "ses00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.sa_id = "ast00001"
     | _ -> false);
  check "session_asset_get_classified missing is Ok None, list Ok []"
    (Duck_domain.session_asset_get_classified db "missing" = Ok None
    && Duck_domain.session_asset_list_session_classified db "missing"
       = Ok []);
  check "permission_list_classified = plain, missing project Ok []"
    (match Duck_domain.permission_list_classified db "prj00001" with
     | Ok rows ->
         rows = Duck_domain.permission_list db "prj00001"
         && List.length rows = 200
         && (List.hd rows).Duck_domain.p_resource = "permval00001"
         && Duck_domain.permission_list_classified db "missing" = Ok []
     | Error _ -> false);
  check "event_sequence_get_classified = plain, missing Ok None"
    (Duck_db.event_sequence_get_classified db "agg00042"
     = Ok (Some (42, Some "esown00042"))
    && Duck_db.event_sequence_get db "agg00042"
       = Some (42, Some "esown00042")
    && Duck_db.event_sequence_get_classified db "missing" = Ok None);

  (* ---- other: no such table (plain still swallows) ---- *)
  let empty = Duck_db.open_db () in
  let r = Duck_domain.session_part_get_classified empty "m" 1 in
  check "session_part_get no table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && (match r with
        | Error e -> e.Duck_db.message = "no such table: session_part"
        | Ok _ -> false)
    && Duck_domain.session_part_get empty "m" 1 = None);
  check "session_part all/count/list* no table = other"
    (kind_of (Duck_domain.session_part_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_count_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_list_message_classified empty "m")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_list_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_list_classified empty)
       = Some Duck_db.Other_error
    && Duck_domain.session_part_all empty = []
    && Duck_domain.session_part_count empty = 0
    && Duck_domain.session_part_list empty = []);
  check "asset/permission/event_sequence no table = other"
    (kind_of (Duck_domain.session_asset_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_get_classified empty "a")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_list_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.permission_list_classified empty "p")
       = Some Duck_db.Other_error
    && kind_of (Duck_db.event_sequence_get_classified empty "a")
       = Some Duck_db.Other_error
    && Duck_domain.session_asset_all empty = []
    && Duck_domain.permission_list empty "p" = []
    && Duck_db.event_sequence_get empty "a" = None);

  (* ---- corrupt: one table's segment row byte ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f (die (Duck_db.load p))
  in
  corrupt_case "prtval00042" "corrupt_part" (fun db ->
      check "corrupt session_part get/all/list* = corrupt, count Ok"
        (kind_of (Duck_domain.session_part_get_classified db "msg00001" 42)
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_part_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_part_list_message_classified db "msg00001")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_part_list_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_part_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.session_part_count_classified db = Ok 200
        && Duck_domain.session_part_get db "msg00001" 42 = None
        && Duck_domain.session_part_list_message db "msg00001" = []));
  corrupt_case "astval00042" "corrupt_asset" (fun db ->
      check "corrupt session_asset get/all/list_session = corrupt"
        (kind_of (Duck_domain.session_asset_get_classified db "ast00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_asset_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_asset_list_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.session_asset_get db "ast00042" = None
        && Duck_domain.session_asset_list_session db "ses00001" = []));
  corrupt_case "permval00042" "corrupt_perm" (fun db ->
      check "corrupt permission_list = corrupt (plain still [])"
        (kind_of (Duck_domain.permission_list_classified db "prj00001")
         = Some Duck_db.Corrupt_file
        && Duck_domain.permission_list db "prj00001" = []));
  corrupt_case "esown00042" "corrupt_eseq" (fun db ->
      check "corrupt event_sequence_get = corrupt (plain still None)"
        (kind_of (Duck_db.event_sequence_get_classified db "agg00042")
         = Some Duck_db.Corrupt_file
        && Duck_db.event_sequence_get db "agg00042" = None));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base session_part/asset = io, count still Ok"
    (kind_of (Duck_domain.session_part_get_classified db "msg00001" 42)
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_part_all_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_part_list_message_classified db "msg00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_part_list_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_part_list_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.session_part_count_classified db = Ok 200
    && kind_of (Duck_domain.session_asset_get_classified db "ast00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_asset_all_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_asset_list_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && Duck_domain.session_part_get db "msg00001" 42 = None);
  check "deleted base permission/event_sequence = io (plain swallows)"
    (kind_of (Duck_domain.permission_list_classified db "prj00001")
     = Some Duck_db.Io_error
    && kind_of (Duck_db.event_sequence_get_classified db "agg00042")
       = Some Duck_db.Io_error
    && Duck_domain.permission_list db "prj00001" = []
    && Duck_db.event_sequence_get db "agg00042" = None);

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
  check "replaced base session_part_get = other"
    (kind_of (Duck_domain.session_part_get_classified db "msg00001" 42)
     = Some Duck_db.Other_error);

  (* ---- threads: classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun _ ->
        Thread.create
          (fun () ->
            for _ = 1 to 250 do
              (match
                 Duck_domain.session_part_get_classified db "msg00001" 42
               with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              match Duck_db.event_sequence_get_classified db "agg00042" with
              | Ok (Some _) -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified session_part_get+event_sequence_get hammer"
    (!errors = 0);

  Printf.printf "phase91: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

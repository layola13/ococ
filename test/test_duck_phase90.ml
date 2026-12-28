(* Phase 90: instruction / inbox / job / event domain-getter
   classified errors.

   Phase 88/89 classified the core and structure/identity
   domain getters.  The next tier still swallowed every
   failure as missing/empty: a corrupt instruction_entry
   table answered [instruction_entry_get = None] (silently
   no instructions), a corrupt session_inbox as no queued
   messages, a corrupt job table as no such job (re-run
   risk), a corrupt event log as no events (replay
   divergence).  Same for instruction_state /
   instruction_blob.

   This phase adds [_classified] twins for instruction_entry
   (all/list/get), instruction_state (all/get),
   session_inbox (all/list/get), instruction_blob (all/get),
   job (all/get/list_session) and event
   (all/get/list_aggregate), on the phase-88 classified
   keyed_first/keyed_list cores (kind at the raise site,
   historical message verbatim; the option/list forms keep
   their exact historical behaviour, swallowing included).
   Missing rows stay [Ok None] / [Ok []].

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase90.exe
     _build/default/test/test_duck_phase90.exe *)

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
  for i = 1 to 200 do
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
          | 1 -> Duck_db.Text "prj00001"
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  die (Duck_db.event_sequence_init db);
  die (Duck_db.event_sequence_put db "agg00001" 200 None);
  die (Duck_domain.instruction_entry_init db);
  die (Duck_domain.instruction_state_init db);
  die (Duck_domain.session_inbox_init db);
  die (Duck_domain.instruction_blob_init db);
  die (Duck_domain.job_init db);
  die (Duck_domain.event_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.instruction_entry_upsert db
         { Duck_domain.ie_session_id = "ses00001";
           ie_key = Printf.sprintf "key%05d" i;
           ie_value = Some (Printf.sprintf "ieval%05d" i);
           ie_removed = false;
           ie_created = Int64.of_int i;
           ie_updated = Int64.of_int i });
    die
      (Duck_domain.instruction_state_insert_ignore db
         { Duck_domain.is_session_id = Printf.sprintf "ses%05d" i;
           is_epoch_start = 0;
           is_through_seq = i;
           is_initial = Printf.sprintf "isinit%05d" i;
           is_current = Printf.sprintf "iscur%05d" i });
    die
      (Duck_domain.session_inbox_insert_ignore db
         { Duck_domain.si_id = Printf.sprintf "inb%05d" i;
           si_session_id = "ses00001";
           si_type = "user";
           si_payload = Printf.sprintf "inbval%05d" i;
           si_delivery = "pending";
           si_wake = false;
           si_enqueued_seq = i;
           si_created = Int64.of_int i });
    die
      (Duck_domain.instruction_blob_put db
         { Duck_domain.ib_hash = Printf.sprintf "hash%05d" i;
           ib_value = Some (Printf.sprintf "ibval%05d" i) });
    die
      (Duck_domain.job_insert db
         { Duck_domain.jb_notification_id = Printf.sprintf "job%05d" i;
           jb_id = Printf.sprintf "jb%05d" i;
           jb_session_id = "ses00001";
           jb_child_session_id = None;
           jb_kind = "bg";
           jb_title = None;
           jb_status = "done";
           jb_output = Some (Printf.sprintf "jobval%05d" i);
           jb_error = None;
           jb_recovery = "none";
           jb_created = Int64.of_int i;
           jb_updated = Int64.of_int i });
    die
      (Duck_domain.event_insert db
         { Duck_domain.ev_id = Printf.sprintf "evt%05d" i;
           ev_aggregate_id = "agg00001";
           ev_seq = Int64.of_int i;
           ev_created = Int64.of_int i;
           ev_type = "synthetic";
           ev_data = Printf.sprintf "evtval%05d" i })
  done;
  die (Duck_db.create_index db "instruction_entry" "session_id");
  die (Duck_db.create_index db "instruction_state" "session_id");
  die (Duck_db.create_index db "session_inbox" "id");
  die (Duck_db.create_index db "instruction_blob" "hash");
  die (Duck_db.create_index db "job" "notification_id");
  die (Duck_db.create_index db "job" "session_id");
  die (Duck_db.create_index db "event" "id");
  die (Duck_db.create_index db "event" "aggregate_id");
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase90" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "instruction_entry get/all/list_classified = plain"
    (match
       ( Duck_domain.instruction_entry_get_classified db "ses00001"
           "key00042",
         Duck_domain.instruction_entry_all_classified db,
         Duck_domain.instruction_entry_list_classified db "ses00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.ie_value = Some "ieval00042"
         && Duck_domain.instruction_entry_get db "ses00001" "key00042"
            = Some r
         && all = Duck_domain.instruction_entry_all db
         && list = Duck_domain.instruction_entry_list db "ses00001"
         && List.length list = 200
     | _ -> false);
  check "instruction_entry_get_classified missing is Ok None"
    (Duck_domain.instruction_entry_get_classified db "ses00001" "missing"
     = Ok None
    && Duck_domain.instruction_entry_list_classified db "missing"
       = Ok []);
  check "instruction_state get/all_classified = plain"
    (match
       ( Duck_domain.instruction_state_get_classified db "ses00042",
         Duck_domain.instruction_state_all_classified db )
     with
     | Ok (Some r), Ok all ->
         r.Duck_domain.is_current = "iscur00042"
         && Duck_domain.instruction_state_get db "ses00042" = Some r
         && all = Duck_domain.instruction_state_all db
         && List.length all = 200
     | _ -> false);
  check "instruction_state_get_classified missing is Ok None"
    (Duck_domain.instruction_state_get_classified db "missing" = Ok None);
  check "session_inbox get/all/list_classified = plain"
    (match
       ( Duck_domain.session_inbox_get_classified db "inb00042",
         Duck_domain.session_inbox_all_classified db,
         Duck_domain.session_inbox_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.si_payload = "inbval00042"
         && Duck_domain.session_inbox_get db "inb00042" = Some r
         && all = Duck_domain.session_inbox_all db
         && list = Duck_domain.session_inbox_list db
         && List.length list = 200
         && (List.hd list).Duck_domain.si_id = "inb00001"
     | _ -> false);
  check "session_inbox_get_classified missing is Ok None"
    (Duck_domain.session_inbox_get_classified db "missing" = Ok None);
  check "instruction_blob get/all_classified = plain"
    (match
       ( Duck_domain.instruction_blob_get_classified db "hash00042",
         Duck_domain.instruction_blob_all_classified db )
     with
     | Ok (Some r), Ok all ->
         r.Duck_domain.ib_value = Some "ibval00042"
         && Duck_domain.instruction_blob_get db "hash00042" = Some r
         && all = Duck_domain.instruction_blob_all db
         && List.length all = 200
     | _ -> false);
  check "instruction_blob_get_classified missing is Ok None"
    (Duck_domain.instruction_blob_get_classified db "missing" = Ok None);
  check "job get/all/list_session_classified = plain"
    (match
       ( Duck_domain.job_get_classified db "job00042",
         Duck_domain.job_all_classified db,
         Duck_domain.job_list_session_classified db "ses00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.jb_output = Some "jobval00042"
         && Duck_domain.job_get db "job00042" = Some r
         && all = Duck_domain.job_all db
         && list = Duck_domain.job_list_session db "ses00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.jb_notification_id = "job00001"
     | _ -> false);
  check "job_get_classified missing is Ok None, list Ok []"
    (Duck_domain.job_get_classified db "missing" = Ok None
    && Duck_domain.job_list_session_classified db "missing" = Ok []);
  check "event get/all/list_aggregate_classified = plain"
    (match
       ( Duck_domain.event_get_classified db "evt00042",
         Duck_domain.event_all_classified db,
         Duck_domain.event_list_aggregate_classified db "agg00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.ev_data = "evtval00042"
         && Duck_domain.event_get db "evt00042" = Some r
         && all = Duck_domain.event_all db
         && list = Duck_domain.event_list_aggregate db "agg00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.ev_id = "evt00001"
     | _ -> false);
  check "event_get_classified missing is Ok None, list Ok []"
    (Duck_domain.event_get_classified db "missing" = Ok None
    && Duck_domain.event_list_aggregate_classified db "missing" = Ok []);

  (* ---- other: no such table (plain still swallows) ---- *)
  let empty = Duck_db.open_db () in
  let r = Duck_domain.instruction_entry_get_classified empty "s" "k" in
  check "instruction_entry_get no table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && (match r with
        | Error e ->
            e.Duck_db.message = "no such table: instruction_entry"
        | Ok _ -> false)
    && Duck_domain.instruction_entry_get empty "s" "k" = None);
  check "instruction_entry/state/blob all/list/get no table = other"
    (kind_of (Duck_domain.instruction_entry_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.instruction_entry_list_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.instruction_state_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.instruction_state_get_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.instruction_blob_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.instruction_blob_get_classified empty "h")
       = Some Duck_db.Other_error
    && Duck_domain.instruction_entry_all empty = []
    && Duck_domain.instruction_state_all empty = []
    && Duck_domain.instruction_blob_all empty = []);
  check "inbox/job/event all/list/get no table = other"
    (kind_of (Duck_domain.session_inbox_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_inbox_list_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_inbox_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_list_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_list_aggregate_classified empty "a")
       = Some Duck_db.Other_error
    && Duck_domain.session_inbox_list empty = []
    && Duck_domain.job_all empty = []
    && Duck_domain.event_list_aggregate empty "a" = []);

  (* ---- corrupt: one table's segment row byte ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f (die (Duck_db.load p))
  in
  corrupt_case "ieval00042" "corrupt_ie" (fun db ->
      check "corrupt instruction_entry get/all/list = corrupt"
        (kind_of
           (Duck_domain.instruction_entry_get_classified db "ses00001"
              "key00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.instruction_entry_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.instruction_entry_list_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.instruction_entry_get db "ses00001" "key00042"
           = None
        && Duck_domain.instruction_entry_all db = []));
  corrupt_case "iscur00042" "corrupt_is" (fun db ->
      check "corrupt instruction_state get/all = corrupt"
        (kind_of (Duck_domain.instruction_state_get_classified db "ses00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.instruction_state_all_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.instruction_state_get db "ses00042" = None
        && Duck_domain.instruction_state_all db = []));
  corrupt_case "inbval00042" "corrupt_inbox" (fun db ->
      check "corrupt session_inbox get/all/list = corrupt"
        (kind_of (Duck_domain.session_inbox_get_classified db "inb00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_inbox_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_inbox_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.session_inbox_get db "inb00042" = None
        && Duck_domain.session_inbox_list db = []));
  corrupt_case "ibval00042" "corrupt_ib" (fun db ->
      check "corrupt instruction_blob get/all = corrupt"
        (kind_of (Duck_domain.instruction_blob_get_classified db "hash00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.instruction_blob_all_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.instruction_blob_get db "hash00042" = None
        && Duck_domain.instruction_blob_all db = []));
  corrupt_case "jobval00042" "corrupt_job" (fun db ->
      check "corrupt job get/all/list_session = corrupt"
        (kind_of (Duck_domain.job_get_classified db "job00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.job_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.job_list_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.job_get db "job00042" = None
        && Duck_domain.job_list_session db "ses00001" = []));
  corrupt_case "evtval00042" "corrupt_event" (fun db ->
      check "corrupt event get/all/list_aggregate = corrupt"
        (kind_of (Duck_domain.event_get_classified db "evt00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.event_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.event_list_aggregate_classified db "agg00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.event_get db "evt00042" = None
        && Duck_domain.event_list_aggregate db "agg00001" = []));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base instruction_entry/state/blob = io"
    (kind_of
       (Duck_domain.instruction_entry_get_classified db "ses00001"
          "key00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.instruction_entry_list_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.instruction_state_get_classified db "ses00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.instruction_blob_get_classified db "hash00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.instruction_blob_all_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.instruction_entry_get db "ses00001" "key00042" = None);
  check "deleted base inbox/job/event = io (plain swallows)"
    (kind_of (Duck_domain.session_inbox_get_classified db "inb00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_inbox_list_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.job_get_classified db "job00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.job_list_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.event_get_classified db "evt00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.event_list_aggregate_classified db "agg00001")
       = Some Duck_db.Io_error
    && Duck_domain.job_get db "job00042" = None
    && Duck_domain.event_all db = []);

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
  check "replaced base instruction_entry_get = other"
    (kind_of
       (Duck_domain.instruction_entry_get_classified db "ses00001"
          "key00042")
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
                 Duck_domain.instruction_entry_get_classified db "ses00001"
                   "key00042"
               with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              match Duck_domain.event_get_classified db "evt00042" with
              | Ok (Some _) -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified instruction_entry_get+event_get hammer"
    (!errors = 0);

  Printf.printf "phase90: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

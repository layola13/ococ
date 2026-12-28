(* Phase 102: session_inbox / job domain-write classified
   errors.

   Four plain writes swallow the internal read failure and
   act on it: [session_inbox_insert_ignore] probes through
   the swallowing [session_inbox_all], so a corrupt segment
   reads as an empty inbox and an existing id /
   (session_id, enqueued_seq) pair is blind-inserted as a
   duplicate; [job_insert] / [job_upsert] probe through the
   swallowing [job_get] and blind-insert a duplicate
   notification_id (corrupt segment or deleted base alike;
   job has no FK to stop it), and [job_update] reports the
   failed read as [Ok false], indistinguishable from a
   genuinely absent job.  The other six writes answer
   corrupt / io / no-table refusals as indistinguishable
   bare strings.

   This phase adds [_classified] twins for all ten writes.
   Kind at the raise site, historical message verbatim.
   Plain forms keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape:
   they refuse on a failed internal read and write nothing.
   This test pins both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase102.exe
     _build/default/test/test_duck_phase102.exe *)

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

let inbox i =
  { Duck_domain.si_id = Printf.sprintf "inb%05d" i;
    si_session_id = "ses00001"; si_type = "user";
    si_payload = Printf.sprintf "pay%05d" i;
    si_delivery = "pending"; si_wake = false;
    si_enqueued_seq = i; si_created = Int64.of_int i }

let job i =
  { Duck_domain.jb_notification_id = Printf.sprintf "ntf%05d" i;
    jb_id = Printf.sprintf "job%05d" i;
    jb_session_id = "ses00001"; jb_child_session_id = None;
    jb_kind = "bash"; jb_title = Some (Printf.sprintf "ttl%05d" i);
    jb_status = "running"; jb_output = None; jb_error = None;
    jb_recovery = "none"; jb_created = Int64.of_int i;
    jb_updated = Int64.of_int i }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_inbox_init db);
  die (Duck_domain.job_init db);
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
    die (Duck_domain.session_inbox_insert_ignore db (inbox i))
  done;
  for i = 1 to 200 do die (Duck_domain.job_insert db (job i)) done;
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase102" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in
  let inbox_rows db = Duck_db.table_row_count db "session_inbox" in
  let job_rows db = Duck_db.table_row_count db "job" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "session_inbox five twins success"
    (Duck_domain.session_inbox_insert_ignore_classified db
       { (inbox 201) with si_type = "synthetic" }
     = Ok ()
    && inbox_rows db = 201
    && Duck_domain.session_inbox_insert_ignore_classified db
         { (inbox 42) with si_payload = "changed" }
       = Ok ()
    && inbox_rows db = 201
    && (match Duck_domain.session_inbox_get db "inb00042" with
        | Some r -> r.si_payload = "pay00042"
        | None -> false)
    && Duck_domain.session_inbox_insert_ignore_classified db
         { (inbox 202) with si_enqueued_seq = 42 }
       = Ok ()
    && inbox_rows db = 201
    && Duck_domain.session_inbox_set_delivery_classified db "inb00042" "done"
       = Ok ()
    && (match Duck_domain.session_inbox_get db "inb00042" with
        | Some r -> r.si_delivery = "done"
        | None -> false)
    && Duck_domain.session_inbox_set_wake_classified db
         ~session_id:"ses00001" ~id:"inb00201"
       = Ok ()
    && (match Duck_domain.session_inbox_get db "inb00201" with
        | Some r -> r.si_wake
        | None -> false)
    && Duck_domain.session_inbox_set_wake_classified db
         ~session_id:"ses00001" ~id:"inb00042"
       = Ok ()
    && (match Duck_domain.session_inbox_get db "inb00042" with
        | Some r -> not r.si_wake
        | None -> false)
    && Duck_domain.session_inbox_delete_classified db "inb00201" = Ok true
    && Duck_domain.session_inbox_delete_classified db "inb00201" = Ok false
    && inbox_rows db = 200
    && Duck_domain.session_inbox_delete_session_classified db "ses00001"
       = Ok 200
    && inbox_rows db = 0);
  let db = load_clean () in
  check "job five twins success"
    (Duck_domain.job_insert_classified db (job 201) = Ok ()
    && job_rows db = 201
    && kind_of (Duck_domain.job_insert_classified db (job 42))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.job_insert_classified db (job 42))
       = Some "UNIQUE constraint failed: job.notification_id: ntf00042"
    && Duck_domain.job_insert db (job 42)
       = Error "UNIQUE constraint failed: job.notification_id: ntf00042"
    && job_rows db = 201
    && Duck_domain.job_upsert_classified db
         { (job 42) with jb_status = "done"; jb_created = 9999L }
       = Ok ()
    && (match Duck_domain.job_get db "ntf00042" with
        | Some r -> r.jb_status = "done" && r.jb_created = 42L
        | None -> false)
    && Duck_domain.job_upsert_classified db (job 202) = Ok ()
    && job_rows db = 202
    && Duck_domain.job_update_classified db "ntf00042" ~status:"failed"
         ~output:(Some "out") ~error:(Some "err") ~now_ms:7777L
       = Ok true
    && (match Duck_domain.job_get db "ntf00042" with
        | Some r ->
            r.jb_status = "failed" && r.jb_output = Some "out"
            && r.jb_error = Some "err" && r.jb_updated = 7777L
        | None -> false)
    && Duck_domain.job_update_classified db "ntf99999" ~status:"done"
         ~output:None ~error:None ~now_ms:1L
       = Ok false
    && Duck_domain.job_delete_classified db "ntf00202" = Ok true
    && Duck_domain.job_delete_classified db "ntf00202" = Ok false
    && job_rows db = 201
    && Duck_domain.job_delete_session_classified db "ses00001" = Ok 201
    && job_rows db = 0);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let e = Duck_db.open_db () in
  check "all ten writes no table = other"
    (kind_of (Duck_domain.session_inbox_insert_ignore_classified e (inbox 1))
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_inbox_insert_ignore_classified e (inbox 1))
       = Some "no such table: session_inbox"
    && kind_of (Duck_domain.session_inbox_delete_classified e "inb00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_inbox_set_delivery_classified e "inb00001" "done")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_inbox_set_wake_classified e
            ~session_id:"ses00001" ~id:"inb00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_inbox_delete_session_classified e "ses00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_insert_classified e (job 1))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.job_insert_classified e (job 1))
       = Some "no such table: job"
    && kind_of (Duck_domain.job_upsert_classified e (job 1))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.job_update_classified e "ntf00001" ~status:"done"
            ~output:None ~error:None ~now_ms:9L)
       = Some Duck_db.Other_error
    && msg_of
         (Duck_domain.job_update_classified e "ntf00001" ~status:"done"
            ~output:None ~error:None ~now_ms:9L)
       = Some "no such table: job"
    && kind_of (Duck_domain.job_delete_classified e "ntf00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_delete_session_classified e "ses00001")
       = Some Duck_db.Other_error);
  check "plain no-table shapes unchanged"
    (Duck_domain.session_inbox_insert_ignore e (inbox 1)
     = Error "no such table: session_inbox"
    && Duck_domain.session_inbox_delete e "inb00001"
       = Error "no such table: session_inbox"
    && Duck_domain.session_inbox_set_delivery e "inb00001" "done"
       = Error "no such table: session_inbox"
    && Duck_domain.session_inbox_set_wake e ~session_id:"ses00001"
         ~id:"inb00001"
       = Error "no such table: session_inbox"
    && Duck_domain.session_inbox_delete_session e "ses00001"
       = Error "no such table: session_inbox"
    && Duck_domain.job_insert e (job 1) = Error "no such table: job"
    && Duck_domain.job_upsert e (job 1) = Error "no such table: job"
    && Duck_domain.job_update e "ntf00001" ~status:"done" ~output:None
         ~error:None ~now_ms:9L
       = Error "no such table: job"
    && Duck_domain.job_delete e "ntf00001" = Error "no such table: job"
    && Duck_domain.job_delete_session e "ses00001"
       = Error "no such table: job");

  (* ---- other: cell bound / FK, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  check "cell bound = other, message = plain, nothing written"
    (kind_of
       (Duck_domain.session_inbox_insert_ignore_classified db
          { (inbox 201) with si_payload = big })
     = Some Duck_db.Other_error
    && Duck_domain.session_inbox_insert_ignore db
         { (inbox 201) with si_payload = big }
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.job_insert_classified db
            { (job 201) with jb_title = Some big })
       = Some Duck_db.Other_error
    && Duck_domain.job_insert db { (job 201) with jb_title = Some big }
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.job_update_classified db "ntf00042" ~status:big
            ~output:None ~error:None ~now_ms:9L)
       = Some Duck_db.Other_error
    && Duck_domain.job_update db "ntf00042" ~status:big ~output:None
         ~error:None ~now_ms:9L
       = Error "cell over 16777216 bytes"
    && inbox_rows db = 200 && job_rows db = 200);
  let db = load_clean () in
  let fk =
    Duck_domain.session_inbox_insert_ignore_classified db
      { (inbox 201) with si_session_id = "ses99999" }
  in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.session_inbox_insert_ignore db
         { (inbox 201) with si_session_id = "ses99999" }
       = Error (Option.get (msg_of fk))
    && inbox_rows db = 200);

  (* ---- corrupt segments ---- *)
  let corrupt_case needle name f =
    match find_sub clean_data needle with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + 5));
        f p
  in
  corrupt_case "pay00042" "corrupt_inbox" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt inbox: five twins = corrupt, zero write"
        (kind_of
           (Duck_domain.session_inbox_insert_ignore_classified db (inbox 42))
         = Some Duck_db.Corrupt_file
        && msg_of
             (Duck_domain.session_inbox_insert_ignore_classified db (inbox 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of
             (Duck_domain.session_inbox_insert_ignore_classified db
                { (inbox 201) with si_enqueued_seq = 42 })
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_inbox_delete_classified db "inb00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_inbox_set_delivery_classified db "inb00042"
                "done")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_inbox_set_wake_classified db
                ~session_id:"ses00001" ~id:"inb00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_inbox_delete_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && inbox_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt inbox: plain insert blind-inserts dup, rest bare (pinned)"
        (Duck_domain.session_inbox_insert_ignore db (inbox 42) = Ok ()
        && inbox_rows db = 201
        && Duck_domain.session_inbox_insert_ignore db
             { (inbox 201) with si_enqueued_seq = 42 }
           = Ok ()
        && inbox_rows db = 202
        && Duck_domain.session_inbox_delete db "inb00042"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.session_inbox_set_delivery db "inb00042" "done"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.session_inbox_set_wake db ~session_id:"ses00001"
             ~id:"inb00042"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.session_inbox_delete_session db "ses00001"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "ttl00042" "corrupt_job" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt job: five twins = corrupt, zero write"
        (kind_of (Duck_domain.job_insert_classified db (job 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.job_insert_classified db (job 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of (Duck_domain.job_upsert_classified db (job 42))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.job_update_classified db "ntf00042" ~status:"done"
                ~output:None ~error:None ~now_ms:9L)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.job_delete_classified db "ntf00042")
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.job_delete_session_classified db "ses00001")
           = Some Duck_db.Corrupt_file
        && job_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt job: plain insert/upsert blind dup, update Ok false (pinned)"
        (Duck_domain.job_insert db (job 42) = Ok ()
        && job_rows db = 201
        && Duck_domain.job_upsert db { (job 42) with jb_status = "done" }
           = Ok ()
        && job_rows db = 202
        && Duck_domain.job_update db "ntf00042" ~status:"done" ~output:None
             ~error:None ~now_ms:9L
           = Ok false
        && Duck_domain.job_delete db "ntf00042"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.job_delete_session db "ses00001"
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: all ten twins = io, zero write"
    (kind_of (Duck_domain.session_inbox_insert_ignore_classified db (inbox 42))
     = Some Duck_db.Io_error
    && msg_of (Duck_domain.session_inbox_insert_ignore_classified db (inbox 42))
       = Some "load: No such file or directory"
    && kind_of (Duck_domain.session_inbox_delete_classified db "inb00042")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_inbox_set_delivery_classified db "inb00042" "done")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_inbox_set_wake_classified db
            ~session_id:"ses00001" ~id:"inb00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_inbox_delete_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.job_insert_classified db (job 42))
       = Some Duck_db.Io_error
    && msg_of (Duck_domain.job_insert_classified db (job 42))
       = Some "load: No such file or directory"
    && kind_of (Duck_domain.job_upsert_classified db (job 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.job_update_classified db "ntf00042" ~status:"done"
            ~output:None ~error:None ~now_ms:9L)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.job_delete_classified db "ntf00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.job_delete_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && inbox_rows db = 200 && job_rows db = 200);
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain job blind dup + Ok false, rest bare io (pinned)"
    (Duck_domain.job_insert db (job 42) = Ok ()
    && job_rows db = 201
    && Duck_domain.job_upsert db (job 42) = Ok ()
    && job_rows db = 202
    && Duck_domain.job_update db "ntf00042" ~status:"done" ~output:None
         ~error:None ~now_ms:9L
       = Ok false
    && Duck_domain.session_inbox_insert_ignore db (inbox 42)
       = Error "load: No such file or directory"
    && Duck_domain.session_inbox_delete db "inb00042"
       = Error "load: No such file or directory"
    && Duck_domain.job_delete db "ntf00042"
       = Error "load: No such file or directory"
    && inbox_rows db = 200);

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
  check "replaced base: ten twins = other, zero write"
    (kind_of (Duck_domain.session_inbox_insert_ignore_classified db (inbox 42))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_inbox_delete_classified db "inb00042")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_inbox_set_delivery_classified db "inb00042" "done")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_inbox_set_wake_classified db
            ~session_id:"ses00001" ~id:"inb00042")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_inbox_delete_session_classified db "ses00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_insert_classified db (job 42))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_upsert_classified db (job 42))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.job_update_classified db "ntf00042" ~status:"done"
            ~output:None ~error:None ~now_ms:9L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_delete_classified db "ntf00042")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.job_delete_session_classified db "ses00001")
       = Some Duck_db.Other_error
    && inbox_rows db = 200 && job_rows db = 200);

  (* ---- threads: classified insert_ignore under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              let n = 1000 + (t * 100) + i in
              match
                Duck_domain.session_inbox_insert_ignore_classified db (inbox n)
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified insert_ignore hammer clean"
    (!errors = 0 && inbox_rows db = 600);

  Printf.printf "phase102: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

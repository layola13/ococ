(* Phase 103: event / session_asset domain-write classified
   errors.

   Two plain writes swallow the internal read failure and
   act on it: [event_insert] probes through the swallowing
   [event_get], so a corrupt segment reads as "no such id"
   and an existing id is blind-inserted as a duplicate;
   [session_asset_put] probes through the swallowing
   [session_asset_get] and blind-inserts a duplicate id
   instead of replacing.  (The deleted-base shape is
   stopped by the FK parent read in both cases, but only
   as a bare io string.)  The other seven writes answer
   corrupt / io / no-table refusals as indistinguishable
   bare strings.

   This phase adds [_classified] twins for all nine writes.
   Kind at the raise site, historical message verbatim.
   Plain forms keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape:
   they refuse on a failed internal read and write nothing.
   This test pins both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase103.exe
     _build/default/test/test_duck_phase103.exe *)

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

let event i =
  { Duck_domain.ev_id = Printf.sprintf "evt%05d" i;
    ev_aggregate_id = "agg00001"; ev_seq = Int64.of_int i;
    ev_created = Int64.of_int i; ev_type = "t";
    ev_data = Printf.sprintf "evd%05d" i }

let asset i =
  { Duck_domain.sa_id = Printf.sprintf "ast%05d" i;
    sa_session_id = "ses00001";
    sa_message_id = Printf.sprintf "msg%05d" i;
    sa_seq = Int64.of_int i; sa_position = Int64.of_int i;
    sa_call_id = None; sa_source = "src"; sa_type = "file";
    sa_mime = "text/plain";
    sa_name = Some (Printf.sprintf "nam%05d" i);
    sa_key = Printf.sprintf "key%05d" i;
    sa_blob_id = Some "blb00001"; sa_path = None;
    sa_environment_id = None; sa_bytes = Some (Int64.of_int i);
    sa_width = None; sa_height = None; sa_duration_ms = None;
    sa_text = Some (Printf.sprintf "txt%05d" i);
    sa_created = Int64.of_int i; sa_updated = Int64.of_int i }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.session_v2_init db);
  die (Duck_db.event_sequence_init db);
  die (Duck_domain.event_init db);
  die (Duck_domain.session_asset_init db);
  die (Duck_domain.blob_v2_init db);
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
  die (Duck_db.event_sequence_put db "agg00001" 200 None);
  die
    (Duck_domain.blob_v2_put db
       { Duck_domain.bv2_id = "blb00001";
         bv2_session_id = Some "ses00001"; bv2_hash = "hash00001";
         bv2_mime = "text/plain"; bv2_bytes = 1L; bv2_name = None;
         bv2_width = None; bv2_height = None; bv2_duration_ms = None;
         bv2_metadata = None; bv2_created = 1L; bv2_updated = 1L });
  for i = 1 to 200 do die (Duck_domain.event_insert db (event i)) done;
  for i = 1 to 200 do die (Duck_domain.session_asset_put db (asset i)) done;
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase103" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in
  let ev_rows db = Duck_db.table_row_count db "event" in
  let sa_rows db = Duck_db.table_row_count db "session_asset" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "event four twins success"
    (Duck_domain.event_insert_classified db (event 201) = Ok ()
    && ev_rows db = 201
    && kind_of (Duck_domain.event_insert_classified db (event 42))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.event_insert_classified db (event 42))
       = Some "UNIQUE constraint failed: event.id: evt00042"
    && Duck_domain.event_insert db (event 42)
       = Error "UNIQUE constraint failed: event.id: evt00042"
    && ev_rows db = 201
    && Duck_domain.event_delete_classified db "evt00201" = Ok true
    && Duck_domain.event_delete_classified db "evt00201" = Ok false
    && ev_rows db = 200
    && Duck_domain.event_delete_aggregate_classified db "agg00001" = Ok 200
    && ev_rows db = 0
    && Duck_domain.event_insert_classified db (event 1) = Ok ()
    && Duck_domain.event_insert_classified db (event 2) = Ok ()
    && Duck_domain.event_delete_all_classified db = Ok 2
    && ev_rows db = 0);
  let db = load_clean () in
  check "session_asset five twins success"
    (Duck_domain.session_asset_put_classified db (asset 201) = Ok ()
    && sa_rows db = 201
    && Duck_domain.session_asset_put_classified db
         { (asset 42) with sa_name = Some "renamed42" }
       = Ok ()
    && sa_rows db = 201
    && (match Duck_domain.session_asset_get db "ast00042" with
        | Some r -> r.sa_name = Some "renamed42"
        | None -> false)
    && Duck_domain.session_asset_clear_blob_classified db "blb00001" = Ok 201
    && (match Duck_domain.session_asset_get db "ast00042" with
        | Some r -> r.sa_blob_id = None
        | None -> false)
    && Duck_domain.session_asset_clear_blob_classified db "blb00001" = Ok 0
    && Duck_domain.session_asset_delete_classified db "ast00201" = Ok true
    && Duck_domain.session_asset_delete_classified db "ast00201" = Ok false
    && sa_rows db = 200
    && Duck_domain.session_asset_delete_message_classified db "msg00042" = Ok 1
    && sa_rows db = 199
    && Duck_domain.session_asset_delete_session_classified db "ses00001"
       = Ok 199
    && sa_rows db = 0);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let e = Duck_db.open_db () in
  check "all nine writes no table = other"
    (kind_of (Duck_domain.event_insert_classified e (event 1))
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.event_insert_classified e (event 1))
       = Some "no such table: event"
    && kind_of (Duck_domain.event_delete_classified e "evt00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_delete_aggregate_classified e "agg00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_delete_all_classified e)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_put_classified e (asset 1))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_asset_put_classified e (asset 1))
       = Some "no such table: session_asset"
    && kind_of (Duck_domain.session_asset_delete_classified e "ast00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_asset_delete_session_classified e "ses00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_asset_delete_message_classified e "msg00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_clear_blob_classified e "blb00001")
       = Some Duck_db.Other_error);
  check "plain no-table shapes unchanged"
    (Duck_domain.event_insert e (event 1) = Error "no such table: event"
    && Duck_domain.event_delete e "evt00001" = Error "no such table: event"
    && Duck_domain.event_delete_aggregate e "agg00001"
       = Error "no such table: event"
    && Duck_domain.event_delete_all e = Error "no such table: event"
    && Duck_domain.session_asset_put e (asset 1)
       = Error "no such table: session_asset"
    && Duck_domain.session_asset_delete e "ast00001"
       = Error "no such table: session_asset"
    && Duck_domain.session_asset_delete_session e "ses00001"
       = Error "no such table: session_asset"
    && Duck_domain.session_asset_delete_message e "msg00001"
       = Error "no such table: session_asset"
    && Duck_domain.session_asset_clear_blob e "blb00001"
       = Error "no such table: session_asset");

  (* ---- other: cell bound / FK, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  check "cell bound = other, message = plain, nothing written"
    (kind_of
       (Duck_domain.event_insert_classified db
          { (event 201) with ev_data = big })
     = Some Duck_db.Other_error
    && Duck_domain.event_insert db { (event 201) with ev_data = big }
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.session_asset_put_classified db
            { (asset 201) with sa_text = Some big })
       = Some Duck_db.Other_error
    && Duck_domain.session_asset_put db
         { (asset 201) with sa_text = Some big }
       = Error "cell over 16777216 bytes"
    && ev_rows db = 200 && sa_rows db = 200);
  let db = load_clean () in
  let fk_ev =
    Duck_domain.event_insert_classified db
      { (event 201) with ev_aggregate_id = "agg99999" }
  in
  let fk_sa =
    Duck_domain.session_asset_put_classified db
      { (asset 201) with sa_session_id = "ses99999" }
  in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk_ev = Some Duck_db.Other_error
    && Duck_domain.event_insert db
         { (event 201) with ev_aggregate_id = "agg99999" }
       = Error (Option.get (msg_of fk_ev))
    && kind_of fk_sa = Some Duck_db.Other_error
    && Duck_domain.session_asset_put db
         { (asset 201) with sa_session_id = "ses99999" }
       = Error (Option.get (msg_of fk_sa))
    && ev_rows db = 200 && sa_rows db = 200);

  (* ---- corrupt segments ---- *)
  let corrupt_case needle name f =
    match find_sub clean_data needle with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + 5));
        f p
  in
  corrupt_case "evd00042" "corrupt_event" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt event: four twins = corrupt, zero write"
        (kind_of (Duck_domain.event_insert_classified db (event 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.event_insert_classified db (event 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of (Duck_domain.event_delete_classified db "evt00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.event_delete_aggregate_classified db "agg00001")
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.event_delete_all_classified db)
           = Some Duck_db.Corrupt_file
        && ev_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt event: plain insert blind-inserts dup, rest bare (pinned)"
        (Duck_domain.event_insert db (event 42) = Ok ()
        && ev_rows db = 201
        && Duck_domain.event_delete db "evt00042"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.event_delete_aggregate db "agg00001"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.event_delete_all db
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "nam00042" "corrupt_asset" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt asset: five twins = corrupt, zero write"
        (kind_of (Duck_domain.session_asset_put_classified db (asset 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.session_asset_put_classified db (asset 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of (Duck_domain.session_asset_delete_classified db "ast00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_asset_delete_session_classified db
                "ses00001")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_asset_delete_message_classified db
                "msg00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_asset_clear_blob_classified db "blb00001")
           = Some Duck_db.Corrupt_file
        && sa_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt asset: plain put blind-inserts dup, rest bare (pinned)"
        (Duck_domain.session_asset_put db (asset 42) = Ok ()
        && sa_rows db = 201
        && Duck_domain.session_asset_delete db "ast00042"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.session_asset_delete_session db "ses00001"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.session_asset_delete_message db "msg00042"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.session_asset_clear_blob db "blb00001"
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: all nine twins = io, zero write"
    (kind_of (Duck_domain.event_insert_classified db (event 42))
     = Some Duck_db.Io_error
    && msg_of (Duck_domain.event_insert_classified db (event 42))
       = Some "load: No such file or directory"
    && kind_of (Duck_domain.event_delete_classified db "evt00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.event_delete_aggregate_classified db "agg00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.event_delete_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_asset_put_classified db (asset 42))
       = Some Duck_db.Io_error
    && msg_of (Duck_domain.session_asset_put_classified db (asset 42))
       = Some "load: No such file or directory"
    && kind_of (Duck_domain.session_asset_delete_classified db "ast00042")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_asset_delete_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_asset_delete_message_classified db "msg00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_asset_clear_blob_classified db "blb00001")
       = Some Duck_db.Io_error
    && ev_rows db = 200 && sa_rows db = 200);
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain nine bare io, FK stops blind insert (pinned)"
    (Duck_domain.event_insert db (event 42)
     = Error "load: No such file or directory"
    && Duck_domain.event_delete db "evt00042"
       = Error "load: No such file or directory"
    && Duck_domain.event_delete_aggregate db "agg00001"
       = Error "load: No such file or directory"
    && Duck_domain.event_delete_all db
       = Error "load: No such file or directory"
    && Duck_domain.session_asset_put db (asset 42)
       = Error "load: No such file or directory"
    && Duck_domain.session_asset_delete db "ast00042"
       = Error "load: No such file or directory"
    && Duck_domain.session_asset_delete_session db "ses00001"
       = Error "load: No such file or directory"
    && Duck_domain.session_asset_delete_message db "msg00042"
       = Error "load: No such file or directory"
    && Duck_domain.session_asset_clear_blob db "blb00001"
       = Error "load: No such file or directory"
    && ev_rows db = 200 && sa_rows db = 200);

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
  check "replaced base: nine twins = other, zero write"
    (kind_of (Duck_domain.event_insert_classified db (event 42))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_delete_classified db "evt00042")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_delete_aggregate_classified db "agg00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.event_delete_all_classified db)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_put_classified db (asset 42))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_delete_classified db "ast00042")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_asset_delete_session_classified db "ses00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_asset_delete_message_classified db "msg00042")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_asset_clear_blob_classified db "blb00001")
       = Some Duck_db.Other_error
    && ev_rows db = 200 && sa_rows db = 200);

  (* ---- threads: classified insert under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              let n = 1000 + (t * 100) + i in
              match Duck_domain.event_insert_classified db (event n) with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified event_insert hammer clean"
    (!errors = 0 && ev_rows db = 600);

  Printf.printf "phase103: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

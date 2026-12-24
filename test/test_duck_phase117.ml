(* Phase 117: artifact_automation + event_sequence caller
   rewiring to the classified twins.

   Grep of lib/ after phase 116: project_directory_store /
   workspace_store indeed have no OCaml caller (tests only),
   but artifact_automation_store (server_gap artifact /
   automation persist/delete/load) and event_sequence
   (server_gap + server_handlers latest_seq watermark,
   server_gap append, v1_migration upsert) still run on the
   plain swallowing surface.  Classified twins were prepared
   in phases 92/101/105, yet the callers never moved:
   artifact_list / automation_list read a corrupt segment
   as [] silently (artifacts vanish, automations vanish
   with their run state), latest_seq / owner read it as
   None silently (event watermark resets, owner forgotten),
   and release_owner answers false silently.  Writes
   already refuse on a corrupt own segment (plain forms
   are string wrappers of the classified cores, except the
   event_sequence read-modify-writes whose swallowed probe
   is backstopped by the put's materialize).  This phase
   rewires every duck call in both files to the classified
   twins: shapes kept ([] / None / false / result with
   verbatim message), failures log to stderr, writes
   refuse with zero writes.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase117.exe
     _build/default/test/test_duck_phase117.exe *)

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

let artifact_row i =
  { Duck_db.art_id = Printf.sprintf "art%05d" i;
    art_project_id = "prj00001"; art_session_id = None;
    art_directory = "/dir"; art_provider = "local";
    art_title = Printf.sprintf "arttitle%05d" i;
    art_entry = "index.html"; art_url = "https://example.invalid/";
    art_visibility = None; art_destination = None;
    art_manifest = Some "{}"; art_receipt = None;
    art_created = Int64.of_int i; art_updated = Int64.of_int i }

let automation_row i =
  { Duck_db.aut_id = Printf.sprintf "aut%05d" i;
    aut_project_id = "prj00001"; aut_session_id = None;
    aut_directory = "/dir";
    aut_name = Printf.sprintf "autname%05d" i;
    aut_trigger = Some "manual"; aut_tz = "UTC";
    aut_action = Some "run";
    aut_status = "active"; aut_next_due_at = None;
    aut_expires_at = None; aut_run_count = Int64.of_int i;
    aut_failures = 0L; aut_last_run_at = None;
    aut_last_message_id = None; aut_last_outcome = None;
    aut_last_output = None; aut_timeout = None;
    aut_retry_at = None; aut_state = None;
    aut_event_position = None;
    aut_created = Int64.of_int i; aut_updated = Int64.of_int i }

(* 200 artifact + 200 automation + 200 event_sequence rows
   (aggNNNNN, seq = N, owner ownerNNNNN) *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.artifact_init db);
  for i = 1 to 200 do die (Duck_db.artifact_put db (artifact_row i)) done;
  die (Duck_db.automation_init db);
  for i = 1 to 200 do
    die (Duck_db.automation_put db (automation_row i))
  done;
  die (Duck_db.event_sequence_init db);
  for i = 1 to 200 do
    die
      (Duck_db.event_sequence_put db
         (Printf.sprintf "agg%05d" i) i
         (Some (Printf.sprintf "owner%05d" i)))
  done;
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

let is_error = function Error _ -> true | Ok _ -> false

let () =
  let dir = temp_dir "duck_phase117" in
  let at name = Filename.concat dir name in
  Duck_backend.set_backend (Some Duck_backend.Duck);

  (* ---- clean duck: shapes and semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  (* event rows stay in sqlite (FK to sqlite event_sequence);
     seed the parent rows the duck appends will reference *)
  (match
     Sqlite_store.exec store
       "INSERT INTO event_sequence (aggregate_id, seq) VALUES \
        ('agg00042', 42); INSERT INTO event_sequence \
        (aggregate_id, seq) VALUES ('aggfresh', -1);"
   with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  check "clean artifact list 200 updated-desc order"
    (let rows = Artifact_automation_store.artifact_list store in
     List.length rows = 200
     && (List.hd rows).Duck_db.art_id = "art00200"
     && (List.nth rows 199).art_id = "art00001");
  check "clean artifact put replaces, delete true/false"
    (Artifact_automation_store.artifact_put store
       { (artifact_row 42) with
         Duck_db.art_title = "arttitle-upd"; art_updated = 99999L }
     = Ok ()
     && (let rows = Artifact_automation_store.artifact_list store in
         List.length rows = 200
         && (List.hd rows).art_id = "art00042"
         && (List.hd rows).art_title = "arttitle-upd")
     && Artifact_automation_store.artifact_delete store "art00042"
        = Ok true
     && Artifact_automation_store.artifact_delete store "art00042"
        = Ok false
     && List.length (Artifact_automation_store.artifact_list store)
        = 199);
  check "clean automation list 200 created-asc order"
    (let rows = Artifact_automation_store.automation_list store in
     List.length rows = 200
     && (List.hd rows).Duck_db.aut_id = "aut00001"
     && (List.nth rows 199).aut_id = "aut00200");
  check "clean automation put replaces, delete true/false"
    (Artifact_automation_store.automation_put store
       { (automation_row 42) with
         Duck_db.aut_status = "paused"; aut_run_count = 4242L }
     = Ok ()
     && (match
           List.find_opt
             (fun (r : Duck_db.automation_row) -> r.aut_id = "aut00042")
             (Artifact_automation_store.automation_list store)
         with
         | Some r -> r.aut_status = "paused" && r.aut_run_count = 4242L
         | None -> false)
     && Artifact_automation_store.automation_delete store "aut00042"
        = Ok true
     && Artifact_automation_store.automation_delete store "aut00042"
        = Ok false
     && List.length (Artifact_automation_store.automation_list store)
        = 199);
  check "clean event_sequence latest_seq/owner/missing"
    (Event_sequence.latest_seq store "agg00042" = Some 42
     && Event_sequence.owner store "agg00042" = Some "owner00042"
     && Event_sequence.latest_seq store "aggmissing" = None
     && Event_sequence.owner store "aggmissing" = None);
  check "clean event_sequence claim own/foreign/new"
    (Event_sequence.claim_owner store "agg00042" "owner00042"
     && not (Event_sequence.claim_owner store "agg00042" "owner99999")
     && Event_sequence.claim_owner store "aggnew" "ownernew"
     && Event_sequence.latest_seq store "aggnew" = None
     && Event_sequence.owner store "aggnew" = Some "ownernew");
  check "clean event_sequence append advances, foreign owner verbatim"
    (match
       Event_sequence.append store ~owner:"owner00042"
         ~aggregate_id:"agg00042" ~type_:"t" ~data:(Json.Object []) ()
     with
     | Ok ev ->
         ev.Sqlite_store.seq = 43
         && Event_sequence.latest_seq store "agg00042" = Some 43
         && Event_sequence.append store ~owner:"owner99999"
              ~aggregate_id:"agg00042" ~type_:"t"
              ~data:(Json.Object []) ()
            = Error
                (Sqlite_store.Invalid
                   "event_sequence owned by owner00042")
         && Event_sequence.latest_seq store "agg00042" = Some 43
     | Error _ -> false);
  check "clean event_sequence append new aggregate starts at 0"
    (match
       Event_sequence.append store ~aggregate_id:"aggfresh" ~type_:"t"
         ~data:(Json.Object []) ()
     with
     | Ok ev -> ev.Sqlite_store.seq = 0
     | Error _ -> false);
  check "clean event_sequence release own/foreign"
    (not (Event_sequence.release_owner store "agg00042" "owner99999")
     && Event_sequence.release_owner store "agg00042" "owner00042"
     && Event_sequence.owner store "agg00042" = None
     && not (Event_sequence.release_owner store "agg00042" "owner00042"));
  check "clean event_sequence upsert only_raise both ways"
    (Event_sequence.upsert store "agg00042" 10 ~only_raise:true = Ok ()
     && Event_sequence.latest_seq store "agg00042" = Some 43
     && Event_sequence.upsert store "agg00042" 50 ~only_raise:true
        = Ok ()
     && Event_sequence.latest_seq store "agg00042" = Some 50
     && Event_sequence.upsert store "agg00042" 7 ~only_raise:false
        = Ok ()
     && Event_sequence.latest_seq store "agg00042" = Some 7);

  (* ---- corrupt artifact segment: list shape kept but no
     longer silent; writes refuse zero-write ---- *)
  let path = at "corrupt_art.db" in
  let duck_path = corrupt_with path "arttitle00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let rows, err =
    capture_stderr dir (fun () ->
        Artifact_automation_store.artifact_list store)
  in
  check "corrupt artifact: list [] shape, stderr reports failure"
    (rows = [] && contains err "artifact" && contains err "failed");
  check "corrupt artifact: put/delete refuse, zero writes"
    (is_error
       (Artifact_automation_store.artifact_put store (artifact_row 999))
     && is_error
          (Artifact_automation_store.artifact_delete store "art00001")
     && read_file duck_path = before);

  (* ---- corrupt automation segment, same shape ---- *)
  let path = at "corrupt_aut.db" in
  let duck_path = corrupt_with path "autname00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let rows, err =
    capture_stderr dir (fun () ->
        Artifact_automation_store.automation_list store)
  in
  check "corrupt automation: list [] shape, stderr reports failure"
    (rows = [] && contains err "automation" && contains err "failed");
  check "corrupt automation: put/delete refuse, zero writes"
    (is_error
       (Artifact_automation_store.automation_put store
          (automation_row 999))
     && is_error
          (Artifact_automation_store.automation_delete store "aut00001")
     && read_file duck_path = before);

  (* ---- corrupt event_sequence segment: latest/owner shape
     kept but no longer silent; release no longer silent;
     claim/append/upsert refuse zero-write ---- *)
  let path = at "corrupt_es.db" in
  let duck_path = corrupt_with path "owner00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let seq, err =
    capture_stderr dir (fun () ->
        Event_sequence.latest_seq store "agg00042")
  in
  check "corrupt event_sequence: latest None shape, stderr reports"
    (seq = None && contains err "event_sequence"
     && contains err "failed");
  let owner, err =
    capture_stderr dir (fun () -> Event_sequence.owner store "agg00042")
  in
  check "corrupt event_sequence: owner None shape, stderr reports"
    (owner = None && contains err "event_sequence"
     && contains err "failed");
  let released, err =
    capture_stderr dir (fun () ->
        Event_sequence.release_owner store "agg00042" "owner00042")
  in
  check "corrupt event_sequence: release false shape, stderr reports"
    ((not released) && contains err "event_sequence"
     && read_file duck_path = before);
  let claimed, err =
    capture_stderr dir (fun () ->
        Event_sequence.claim_owner store "agg00042" "owner00042")
  in
  check "corrupt event_sequence: claim false, stderr, zero writes"
    ((not claimed) && contains err "event_sequence"
     && read_file duck_path = before);
  check "corrupt event_sequence: append/upsert refuse, zero writes"
    (is_error
       (Event_sequence.append store ~aggregate_id:"agg00042"
          ~type_:"t" ~data:(Json.Object []) ())
     && is_error
          (Event_sequence.upsert store "agg00042" 999 ~only_raise:true)
     && read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let store = open_store (at "sqlite.db") in
  check "sqlite artifact put/list/delete unchanged"
    (Artifact_automation_store.artifact_put store (artifact_row 117)
     = Ok ()
     && (match Artifact_automation_store.artifact_list store with
         | [ r ] -> r.Duck_db.art_id = "art00117"
         | _ -> false)
     && Artifact_automation_store.artifact_delete store "art00117"
        = Ok true
     && Artifact_automation_store.artifact_list store = []);
  check "sqlite automation put/list/delete unchanged"
    (Artifact_automation_store.automation_put store (automation_row 117)
     = Ok ()
     && (match Artifact_automation_store.automation_list store with
         | [ r ] -> r.Duck_db.aut_id = "aut00117"
         | _ -> false)
     && Artifact_automation_store.automation_delete store "aut00117"
        = Ok true
     && Artifact_automation_store.automation_list store = []);
  check "sqlite event_sequence claim/append/latest/release unchanged"
    (Event_sequence.claim_owner store "agg117" "owner117"
     && (match
           Event_sequence.append store ~aggregate_id:"agg117"
             ~type_:"t" ~data:(Json.Object []) ()
         with
         | Ok ev -> ev.Sqlite_store.seq = 0
         | Error _ -> false)
     && Event_sequence.latest_seq store "agg117" = Some 0
     && Event_sequence.release_owner store "agg117" "owner117");
  check "sqlite event_sequence upsert only_raise unchanged"
    (Event_sequence.upsert store "agg117" 5 ~only_raise:true = Ok ()
     && Event_sequence.latest_seq store "agg117" = Some 5
     && Event_sequence.upsert store "agg117" 3 ~only_raise:true = Ok ()
     && Event_sequence.latest_seq store "agg117" = Some 5);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

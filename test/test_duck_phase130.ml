(* Phase 130: durable event log caller rewiring to the
   classified twins.

   The event/event_sequence tables were wired in phases
   5/19 and event_sequence's own faces in phase 117, but
   the durable-log composite still ran plain:
   Event_sequence.append advanced+persisted the duck seq
   and then inserted the event row into sqlite (split
   brain: event_log_read reads the duck table, so the
   recorded event was invisible to replay and the seq
   gap was permanent), and Sqlite_store's
   event_append/event_latest_seq/event_log_read/
   event_scan_type, instruction_advance_epoch_current
   and stats_compaction_usage all swallowed corrupt
   segments (silent Error/None/[]/epoch-reset-to-0/
   Some-zero-usage).  Real callers: server_gap
   record_durable_event, server_handlers/server_events
   session.log replay + stats, cli compaction epoch
   advance.  This phase appends seq+row in one duck
   section through the classified twins, refuses
   storage failures with Error/stderr/zero writes,
   keeps historical shapes (None/[]/0, foreign-owner
   verbatim, broken backend), and leaves sqlite
   untouched.  Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase130.exe
     _build/default/test/test_duck_phase130.exe *)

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

let is_error = function Error _ -> true | Ok _ -> false

let usage_data marker =
  Json.to_string
    (Json.Object
       [ ("source", Json.String "compaction");
         ("cost", Json.Number "2.5");
         ("marker", Json.String marker);
         ( "tokens",
           Json.Object
             [ ("input", Json.Number "4");
               ("output", Json.Number "3");
               ("reasoning", Json.Number "1");
               ( "cache",
                 Json.Object
                   [ ("read", Json.Number "1");
                     ("write", Json.Number "0") ] ) ] ) ])

(* 200 event rows for ses00130 (marker evvalNNNNN, seq
   0..199), 200 event_sequence rows aggNNNNN (owner
   ownvalNNNNN, seq N-1) plus ses00130 at seq 199, and
   an instruction_state row for ses00130 at epoch 5, so
   each table gets its own lazy segment. *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_ensure db ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  die
    (Duck_domain.session_v2_upsert db
       (List.mapi
          (fun i _ ->
            match i with
            | 0 -> Duck_db.Text "ses00130"
            | 1 -> Duck_db.Text "proj1"
            | 6 -> Duck_db.Text "s"
            | 7 -> Duck_db.Text "/work/app"
            | 9 -> Duck_db.Text "phase130"
            | 10 -> Duck_db.Text "2.5.1"
            | 17 -> Duck_db.Text "0"
            | 27 | 28 -> Duck_db.Int 1700000000000L
            | 36 -> Duck_db.Int 0L
            | _ -> Duck_db.Null)
          Duck_db.session_v2_columns));
  die (Duck_domain.event_init db);
  die (Duck_db.event_sequence_init db);
  die (Duck_domain.instruction_state_init db);
  die (Duck_db.event_sequence_put db "ses00130" 199 None);
  for i = 1 to 200 do
    die
      (Duck_domain.event_insert db
         { Duck_domain.ev_id = Printf.sprintf "evt%05d" i;
           ev_aggregate_id = "ses00130";
           ev_seq = Int64.of_int (i - 1);
           ev_created = 1700000000000L;
           ev_type = "session.usage.recorded";
           ev_data =
             usage_data (Printf.sprintf "evval%05d" i) });
    die
      (Duck_db.event_sequence_put db
         (Printf.sprintf "agg%05d" i) (i - 1)
         (Some (Printf.sprintf "ownval%05d" i)))
  done;
  die
    (Duck_domain.instruction_state_insert_ignore db
       { Duck_domain.is_session_id = "ses00130";
         is_epoch_start = 5; is_through_seq = 5;
         is_initial = "{}"; is_current = "{}" });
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
  let dir = temp_dir "duck_phase130" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean Event_sequence.append row visible to log_read"
    (match
       Event_sequence.append store ~aggregate_id:"ses00130"
         ~type_:"session.usage.recorded"
         ~data:(Json.Object [ ("source", Json.String "compaction") ])
         ()
     with
     | Ok ev ->
         ev.Sqlite_store.seq = 200
         && Event_sequence.latest_seq store "ses00130" = Some 200
         && List.exists
              (fun (e : Sqlite_store.durable_event) -> e.seq = 200)
              (Sqlite_store.event_log_read store
                 ~aggregate_id:"ses00130" ~after:199 ())
     | Error _ -> false);
  check "clean foreign owner verbatim, seq unchanged"
    (Event_sequence.append store ~owner:"ownval99999"
       ~aggregate_id:"agg00042" ~type_:"t"
       ~data:(Json.Object []) ()
     = Error
         (Sqlite_store.Invalid
            "event_sequence owned by ownval00042")
     && Event_sequence.latest_seq store "agg00042" = Some 41);
  check "clean Sqlite_store.event_append/log/scan/latest"
    (match
       Sqlite_store.event_append store ~aggregate_id:"ses00130"
         ~type_:"other.type" ~data:(Json.Object [])
     with
     | Ok ev ->
         ev.seq = 201
         && Sqlite_store.event_latest_seq store "ses00130"
            = Some 201
         && List.length
              (Sqlite_store.event_scan_type store
                 ~type_:"other.type")
            = 1
     | Error _ -> false);
  Sqlite_store.close store;

  (* ---- corrupt event segment ---- *)
  let path = at "corrupt_event.db" in
  let duck_path = corrupt_with path "evval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let appended, err =
    capture_stderr dir (fun () ->
        Event_sequence.append store ~aggregate_id:"ses00130"
          ~type_:"t" ~data:(Json.Object []) ())
  in
  check
    "corrupt event: Event_sequence.append Error, stderr, \
     zero writes, seq unadvanced"
    (is_error appended && contains err "event"
     && contains err "failed" && read_file duck_path = before
     && Event_sequence.latest_seq store "ses00130" = Some 199);
  let appended, err =
    capture_stderr dir (fun () ->
        Sqlite_store.event_append store ~aggregate_id:"ses00130"
          ~type_:"t" ~data:(Json.Object []))
  in
  check
    "corrupt event: Sqlite_store.event_append Error, \
     stderr, zero writes"
    (is_error appended && contains err "event"
     && contains err "failed" && read_file duck_path = before);
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.event_log_read store
          ~aggregate_id:"ses00130" ~after:(-1) ())
  in
  check "corrupt event: log_read [] shape, stderr"
    (rows = [] && contains err "event"
     && contains err "failed");
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.event_scan_type store
          ~type_:"session.usage.recorded")
  in
  check "corrupt event: scan_type [] shape, stderr"
    (rows = [] && contains err "event"
     && contains err "failed");
  let usage, err =
    capture_stderr dir (fun () ->
        Sqlite_store.stats_compaction_usage store
          ~session_ids:[ "ses00130" ] ~from_ms:0
          ~to_ms:1800000000000)
  in
  check "corrupt event: stats_compaction None, stderr"
    (usage = None && contains err "event"
     && contains err "failed");
  let advanced, err =
    capture_stderr dir (fun () ->
        Sqlite_store.instruction_advance_epoch_current store
          "ses00130")
  in
  check
    "corrupt event: advance_epoch_current 0 shape, \
     stderr, epoch not reset"
    (advanced = 0 && contains err "event"
     && contains err "failed"
     && Sqlite_store.instruction_epoch_start store "ses00130"
        = Some 5
     && read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- corrupt event_sequence segment ---- *)
  let path = at "corrupt_seq.db" in
  let duck_path = corrupt_with path "ownval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let latest, err =
    capture_stderr dir (fun () ->
        Sqlite_store.event_latest_seq store "agg00042")
  in
  check "corrupt event_sequence: latest_seq None, stderr"
    (latest = None && contains err "event"
     && contains err "failed");
  let appended, err =
    capture_stderr dir (fun () ->
        Sqlite_store.event_append store ~aggregate_id:"agg00042"
          ~type_:"t" ~data:(Json.Object []))
  in
  check
    "corrupt event_sequence: Sqlite_store.event_append \
     Error, stderr, zero writes"
    (is_error appended && contains err "event"
     && contains err "failed" && read_file duck_path = before);
  let appended, err =
    capture_stderr dir (fun () ->
        Event_sequence.append store ~aggregate_id:"agg00042"
          ~type_:"t" ~data:(Json.Object []) ())
  in
  check
    "corrupt event_sequence: Event_sequence.append \
     Error, stderr, zero writes"
    (is_error appended && contains err "event"
     && contains err "failed" && read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  check "sqlite append/log/latest unchanged"
    (match
       Event_sequence.append store ~aggregate_id:"ses00330"
         ~type_:"t" ~data:(Json.Object []) ()
     with
     | Ok ev ->
         ev.seq = 0
         && Event_sequence.latest_seq store "ses00330" = Some 0
         && List.length
              (Sqlite_store.event_log_read store
                 ~aggregate_id:"ses00330" ~after:(-1) ())
            = 1
         && (match
               Sqlite_store.event_append store
                 ~aggregate_id:"ses00330" ~type_:"t"
                 ~data:(Json.Object [])
             with
             | Ok ev -> ev.seq = 1
             | Error _ -> false)
     | Error _ -> false);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

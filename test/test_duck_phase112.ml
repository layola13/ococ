(* Phase 112: session_inbox caller rewiring to the
   classified twins.

   Phase 102 added classified twins for the session_inbox
   writes and pinned the plain insert_ignore swallowing:
   it probes through the swallowing [session_inbox_all], so
   a corrupt segment reads as an empty inbox and an
   existing id / (session_id, enqueued_seq) pair is
   blind-inserted as a duplicate (the unique seq index
   shape).  The real callers still used the plain forms:
   [Session_inbox_store] (list_all silently [] -- attach_db
   then loads no pending rows and resets next_seq,
   insert_ignore blind-duplicates, fk_session reports a
   corrupt parent table as a plain FK failure),
   [Server_gap.automation_rewake] (inbox/automation/
   session_v2 reads all swallow, a corrupt inbox silently
   suppresses the re-wake), and remove_session (both
   branches ignore the inbox delete error).  This phase
   rewires every session_inbox duck call in those callers
   to the classified twins.  Shapes and messages are kept;
   failures log to stderr.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase112.exe
     _build/default/test/test_duck_phase112.exe *)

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

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let inbox_row i =
  { Duck_domain.si_id = Printf.sprintf "inb%05d" i;
    si_session_id = Printf.sprintf "ses%05d" i;
    si_type = "synthetic";
    si_payload = Printf.sprintf "\"inpay%05d\"" i;
    si_delivery = "pending"; si_wake = false;
    si_enqueued_seq = i; si_created = Int64.of_int i }

(* 200 session_v2 + inbox rows (seq = i), one automation row
   whose last_message_id points at inb00001 *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  for i = 1 to 200 do
    let sid = Printf.sprintf "ses%05d" i in
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text sid
          | 1 -> Duck_db.Text "prj00001"
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  die (Duck_domain.session_inbox_init db);
  for i = 1 to 200 do
    die (Duck_domain.session_inbox_insert_ignore db (inbox_row i))
  done;
  die (Duck_domain.automation_init db);
  die
    (Duck_domain.automation_put db
       { Duck_domain.aut_id = "aut00001"; aut_project_id = "prj00001";
         aut_session_id = Some "ses00001"; aut_directory = "/wt0";
         aut_name = "a112"; aut_trigger = None; aut_tz = "UTC";
         aut_action = None; aut_status = "active";
         aut_next_due_at = None; aut_expires_at = None;
         aut_run_count = 0L; aut_failures = 0L;
         aut_last_run_at = None;
         aut_last_message_id = Some "inb00001";
         aut_last_outcome = None; aut_last_output = None;
         aut_timeout = None; aut_retry_at = None; aut_state = None;
         aut_event_position = None; aut_created = 1L;
         aut_updated = 1L });
  die (Duck_db.create_index db "session_inbox" "session_id");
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
  let dir = temp_dir "duck_phase112" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and semantics unchanged ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean list_all 200 ordered by seq"
    (let rows = Session_inbox_store.list_all store in
     List.length rows = 200
     && (List.hd rows).Duck_domain.si_id = "inb00001"
     && (List.nth rows 199).si_enqueued_seq = 200);
  Session_inbox_store.insert_ignore store (inbox_row 42);
  Session_inbox_store.insert_ignore store
    { (inbox_row 42) with Duck_domain.si_id = "inbnew42" };
  check "clean insert_ignore existing id and (session,seq) ignored"
    (List.length (Session_inbox_store.list_all store) = 200);
  Session_inbox_store.insert_ignore store
    { (inbox_row 42) with
      Duck_domain.si_id = "inbnew99"; si_enqueued_seq = 999 };
  check "clean insert_ignore new row inserts"
    (List.length (Session_inbox_store.list_all store) = 201);
  Session_inbox_store.insert_ignore store
    { (inbox_row 42) with
      Duck_domain.si_id = "inborphan"; si_session_id = "missing";
      si_enqueued_seq = 1000 };
  check "clean insert_ignore missing session dropped (fk)"
    (List.length (Session_inbox_store.list_all store) = 201);
  Session_inbox_store.set_delivery store "inb00042" "delivered";
  Session_inbox_store.set_wake store ~session_id:"ses00042"
    ~id:"inb00042";
  Session_inbox_store.set_wake store ~session_id:"ses00001"
    ~id:"inb00043";
  check "clean set_delivery/set_wake (own synthetic row only)"
    (let rows = Session_inbox_store.list_all store in
     let find id =
       List.find_opt (fun r -> r.Duck_domain.si_id = id) rows
     in
     (match find "inb00042" with
      | Some r -> r.si_delivery = "delivered" && r.si_wake
      | None -> false)
     && match find "inb00043" with
        | Some r -> not r.si_wake
        | None -> false);
  Session_inbox_store.delete store "inb00042";
  check "clean delete removes row"
    (List.length (Session_inbox_store.list_all store) = 200
    && not
         (List.exists
            (fun r -> r.Duck_domain.si_id = "inb00042")
            (Session_inbox_store.list_all store)));
  let gap_state = Server_gap.make_state ~directory:dir () in
  Server_gap.attach_db gap_state store;
  check "clean automation_rewake finds pending session"
    (Server_gap.automation_rewake gap_state = [ "ses00001" ]);

  (* ---- corrupt inbox: read shape kept, writes refuse
     without writing (no blind duplicate), rewake shape
     kept ---- *)
  let path = at "corrupt.db" in
  let duck_path = corrupt_with path "inpay00042" in
  let store = open_store path in
  check "corrupt inbox: list_all shape kept"
    (Session_inbox_store.list_all store = []);
  let before = read_file duck_path in
  Session_inbox_store.insert_ignore store (inbox_row 42);
  check "corrupt inbox: insert_ignore existing id writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Session_inbox_store.insert_ignore store
    { (inbox_row 42) with Duck_domain.si_id = "inbnew42" };
  check "corrupt inbox: insert_ignore (session,seq) writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Session_inbox_store.insert_ignore store
    { (inbox_row 42) with
      Duck_domain.si_id = "inbnew99"; si_enqueued_seq = 999 };
  check "corrupt inbox: insert_ignore new row writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Session_inbox_store.delete store "inb00042";
  check "corrupt inbox: delete writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Session_inbox_store.set_delivery store "inb00042" "delivered";
  check "corrupt inbox: set_delivery writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Session_inbox_store.set_wake store ~session_id:"ses00042"
    ~id:"inb00042";
  check "corrupt inbox: set_wake writes nothing"
    (read_file duck_path = before);
  let gap_state = Server_gap.make_state ~directory:dir () in
  Server_gap.attach_db gap_state store;
  check "corrupt inbox: automation_rewake shape kept"
    (Server_gap.automation_rewake gap_state = []);

  (* ---- corrupt inbox: remove_session shape kept, corrupt
     segment preserved (leak direction) ---- *)
  let path = at "corrupt_remove.db" in
  let duck_path = corrupt_with path "inpay00042" in
  let store = open_store path in
  check "corrupt inbox: remove_session shape kept"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "corrupt inbox: remove keeps inbox segment"
    (find_sub (read_file duck_path) "inpay00002" <> None
    && find_sub (read_file duck_path) "inpay00199" <> None);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  let location =
    { Sqlite_store.project_id = "prj112"; directory = dir;
      slug = "p112"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  ignore (Sqlite_store.upsert_project store ~id:"prj112" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session store ~id:"ses112" ~location ());
  let row =
    { Duck_domain.si_id = "inb112"; si_session_id = "ses112";
      si_type = "synthetic"; si_payload = "{}";
      si_delivery = "pending"; si_wake = false;
      si_enqueued_seq = 1; si_created = 1L }
  in
  Session_inbox_store.insert_ignore store row;
  Session_inbox_store.insert_ignore store row;
  Session_inbox_store.set_delivery store "inb112" "delivered";
  Session_inbox_store.set_wake store ~session_id:"ses112" ~id:"inb112";
  check "sqlite insert_ignore/set_delivery/set_wake semantics"
    (match Session_inbox_store.list_all store with
     | [ r ] -> r.Duck_domain.si_delivery = "delivered" && r.si_wake
     | _ -> false);
  Session_inbox_store.delete store "inb112";
  check "sqlite delete semantics"
    (Session_inbox_store.list_all store = []);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

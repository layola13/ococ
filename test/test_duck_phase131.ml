(* Phase 131: stats + instruction_at caller rewiring to
   the classified twins.

   Phase 130's honest bound named the remaining plain
   scans in Sqlite_store: stats_main_usage /
   stats_activity / stats_models read session_message
   through plain session_message_all and stats_tools
   reads session_part through plain session_part_all,
   so a corrupt segment answered Some zeros / Some []
   and bypassed the caller's memory fallback
   (server_handlers stats); instruction_at read the
   instruction notices through plain
   session_message_list, so a corrupt session_message
   segment answered Some with the stale epoch baseline
   (notices silently dropped) and instruction_fork_seed
   persisted that stale baseline into the child session.
   This phase reads both scans through the classified
   twins: storage failure is None + a stderr line (the
   stats caller falls back to memory, fork seed takes
   its existing fresh-baseline None path), clean and
   sqlite semantics unchanged.  Synthetic data only,
   isolated temp dir.

     dune build -j 2 test/test_duck_phase131.exe
     _build/default/test/test_duck_phase131.exe *)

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

let session_row id =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj1"
      | 6 -> Duck_db.Text "s"
      | 7 -> Duck_db.Text "/work/app"
      | 9 -> Duck_db.Text "phase131"
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0"
      | 27 | 28 -> Duck_db.Int 1700000000000L
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

(* 200 session_message rows for ses00131 (seq 0..199:
   100 assistant with tokens/cost/model, 99 user, one
   system instruction notice at seq 5 carrying delta
   k=h1; marker msgvalNNNNN), 200 session_part tool
   rows (marker partvalNNNNN), instruction_state for
   ses00131 epoch 0 through 10 initial k=h0 current
   k=h1, plus child session ses00132 for fork seed, so
   each table gets its own lazy segment. *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_ensure db ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_v2_upsert db (session_row "ses00131"));
  die (Duck_domain.session_v2_upsert db (session_row "ses00132"));
  die (Duck_domain.session_message_init db);
  die (Duck_domain.session_part_init db);
  die (Duck_domain.instruction_state_init db);
  die (Duck_domain.instruction_entry_init db);
  for i = 1 to 200 do
    let marker = Printf.sprintf "msgval%05d" i in
    let type_, data =
      if i = 6 then
        ( "system",
          Printf.sprintf
            "{\"metadata\":{\"notice\":\"instructions\",\
             \"instructionDelta\":{\"k\":\"h1\"}},\
             \"marker\":\"%s\"}"
            marker )
      else if i mod 2 = 0 then
        ("user", Printf.sprintf "{\"marker\":\"%s\"}" marker)
      else
        ( "assistant",
          Printf.sprintf
            "{\"model\":{\"providerID\":\"prov\",\"id\":\"mod\"},\
             \"tokens\":{\"input\":2,\"output\":1,\"reasoning\":0,\
             \"cache\":{\"read\":0,\"write\":0}},\"cost\":0.5,\
             \"marker\":\"%s\"}"
            marker )
    in
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = Printf.sprintf "msg%05d" i;
           sm_session_id = "ses00131"; sm_type = type_;
           sm_seq = i - 1;
           sm_created = Int64.add 1700000000000L (Int64.of_int i);
           sm_updated = 1700000000000L; sm_data = data });
    die
      (Duck_domain.session_part_insert db
         { Duck_domain.sp_message_id = Printf.sprintf "msg%05d" i;
           sp_session_id = "ses00131"; sp_ordinal = 0;
           sp_type = "tool"; sp_call_id = Some "call1";
           sp_created = 1700000000000L;
           sp_updated = 1700000000000L;
           sp_data =
             Printf.sprintf
               "{\"name\":\"toolx\",\"state\":{\"status\":\
                \"completed\"},\"time\":{\"created\":0,\
                \"completed\":5},\"marker\":\"partval%05d\"}"
               i })
  done;
  die
    (Duck_domain.instruction_state_insert_ignore db
       { Duck_domain.is_session_id = "ses00131"; is_epoch_start = 0;
         is_through_seq = 10; is_initial = "{\"k\":\"h0\"}";
         is_current = "{\"k\":\"h1\"}" });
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

let stats_args =
  ( [ "ses00131" ], 0, 1800000000000 )

let () =
  let dir = temp_dir "duck_phase131" in
  let at name = Filename.concat dir name in
  let session_ids, from_ms, to_ms = stats_args in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean stats_main counts"
    (match
       Sqlite_store.stats_main_usage store ~session_ids ~from_ms
         ~to_ms
     with
     | Some m ->
         m.Sqlite_store.main_sessions = 1 && m.main_prompts = 99
         && m.main_steps = 100 && m.main_input = 200.
         && m.main_cost = 50.
     | None -> false);
  check "clean stats_activity/models/tools"
    ((match
        Sqlite_store.stats_activity store ~session_ids ~from_ms
          ~to_ms
          ~day_expr:"date(m.time_created / 1000, 'unixepoch')"
      with
      | Some days ->
          List.fold_left (fun acc (_, n) -> acc + n) 0 days = 100
      | None -> false)
     && (match
           Sqlite_store.stats_models store ~session_ids ~from_ms
             ~to_ms
         with
         | Some [ m ] ->
             m.Sqlite_store.model_provider = "prov"
             && m.model_id = "mod" && m.model_steps = 100
             && m.model_input = 200.
         | _ -> false)
     && (match
           Sqlite_store.stats_tools store ~session_ids ~from_ms
             ~to_ms
         with
         | Some [ t ] ->
             t.Sqlite_store.tool_name = Some "toolx"
             && t.tool_calls = 100 && t.tool_succeeded = 100
         | _ -> false));
  check "clean instruction_at applies notice delta"
    (match Sqlite_store.instruction_at store "ses00131" 7 with
     | Some a ->
         a.Sqlite_store.at_epoch_start = 0
         && a.at_through_seq = 5
         && a.at_initial = "{\"k\":\"h0\"}"
         && a.at_current = "{\"k\":\"h1\"}"
     | None -> false);
  Sqlite_store.instruction_fork_seed store ~parent_id:"ses00131"
    ~child_id:"ses00132" ~copied_seq:7;
  check "clean fork seed inherits at-state"
    (match Sqlite_store.instruction_state_get_row store "ses00132" with
     | Some r ->
         r.Duck_domain.is_epoch_start = 0 && r.is_through_seq = 5
         && r.is_initial = "{\"k\":\"h0\"}"
         && r.is_current = "{\"k\":\"h1\"}"
     | None -> false);
  Sqlite_store.close store;

  (* ---- corrupt session_message segment ---- *)
  let path = at "corrupt_msg.db" in
  let duck_path = corrupt_with path "msgval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let usage, err =
    capture_stderr dir (fun () ->
        Sqlite_store.stats_main_usage store ~session_ids ~from_ms
          ~to_ms)
  in
  check "corrupt message: stats_main None, stderr, zero writes"
    (usage = None && contains err "session_message"
     && contains err "failed" && read_file duck_path = before);
  let activity, err =
    capture_stderr dir (fun () ->
        Sqlite_store.stats_activity store ~session_ids ~from_ms
          ~to_ms
          ~day_expr:"date(m.time_created / 1000, 'unixepoch')")
  in
  check "corrupt message: stats_activity None, stderr"
    (activity = None && contains err "session_message"
     && contains err "failed");
  let models, err =
    capture_stderr dir (fun () ->
        Sqlite_store.stats_models store ~session_ids ~from_ms
          ~to_ms)
  in
  check "corrupt message: stats_models None, stderr"
    (models = None && contains err "session_message"
     && contains err "failed");
  let tools, err =
    capture_stderr dir (fun () ->
        Sqlite_store.stats_tools store ~session_ids ~from_ms ~to_ms)
  in
  check "corrupt message: stats_tools None, stderr"
    (tools = None && contains err "session_message"
     && contains err "failed");
  let at_state, err =
    capture_stderr dir (fun () ->
        Sqlite_store.instruction_at store "ses00131" 7)
  in
  check "corrupt message: instruction_at None, stderr"
    (at_state = None && contains err "session_message"
     && contains err "failed" && read_file duck_path = before);
  let (), err =
    capture_stderr dir (fun () ->
        Sqlite_store.instruction_fork_seed store
          ~parent_id:"ses00131" ~child_id:"ses00132"
          ~copied_seq:7)
  in
  check
    "corrupt message: fork seed fresh baseline, not stale"
    (contains err "session_message" && contains err "failed"
     && (match
           Sqlite_store.instruction_state_get_row store "ses00132"
         with
         | Some r ->
             r.Duck_domain.is_epoch_start = 8 && r.is_through_seq = 8
             && r.is_initial = "{\"k\":\"h1\"}"
             && r.is_current = "{\"k\":\"h1\"}"
         | None -> false));
  Sqlite_store.close store;

  (* ---- corrupt session_part segment ---- *)
  let path = at "corrupt_part.db" in
  let duck_path = corrupt_with path "partval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let tools, err =
    capture_stderr dir (fun () ->
        Sqlite_store.stats_tools store ~session_ids ~from_ms ~to_ms)
  in
  check "corrupt part: stats_tools None, stderr, zero writes"
    (tools = None && contains err "session_part"
     && contains err "failed" && read_file duck_path = before);
  check "corrupt part: stats_main unaffected"
    (match
       Sqlite_store.stats_main_usage store ~session_ids ~from_ms
         ~to_ms
     with
     | Some m -> m.Sqlite_store.main_steps = 100
     | None -> false);
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  check "sqlite stats/instruction_at unknown session unchanged"
    (Sqlite_store.stats_main_usage store
       ~session_ids:[ "ses00331" ] ~from_ms:0
       ~to_ms:1800000000000
     = None
     && Sqlite_store.instruction_at store "ses00331" 7 = None);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

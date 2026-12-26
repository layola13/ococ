(* Phase 111: instruction caller rewiring to the
   classified twins.

   Phase 90/96 added classified twins for the instruction
   entry/state/blob reads and writes and pinned the plain
   forms' swallowing: on a corrupt entry table the plain
   fork copy copies 0 rows and reports [Ok], upsert /
   insert_ignore insert a duplicate (session_id, key) row,
   state save_current / insert_ignore duplicate the session
   row (epoch/initial reset shape), and blob_put duplicates
   the hash row.  The real callers still used the plain
   forms in two copies: [Instruction_store] and the inlined
   row dispatch in [Sqlite_store] (plus its composite
   instruction_values_save / instruction_fork_seed, which
   persist blob/entry writes before the state write and so
   leak a partial seed, and remove_session, which ignored
   the instruction delete errors).  This phase rewires
   every instruction duck call in both modules to the
   classified twins, with a preflight of every table a
   composite touches so a refusal mutates nothing.
   Shapes and messages are kept; failures log to stderr.
   Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase111.exe
     _build/default/test/test_duck_phase111.exe *)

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

let state_row sid =
  { Duck_domain.is_session_id = sid; is_epoch_start = 7;
    is_through_seq = 7; is_initial = "{\"k\":\"ibhash00001\"}";
    is_current = "{\"k\":\"ibhash00001\"}" }

(* 200 session_v2 + entry/blob rows, state rows for
   ses00001..ses00199 (ses00200 has none) *)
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
  die (Duck_domain.instruction_entry_init db);
  die (Duck_domain.instruction_state_init db);
  die (Duck_domain.instruction_blob_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.instruction_entry_insert_ignore db
         { Duck_domain.ie_session_id = Printf.sprintf "ses%05d" i;
           ie_key = Printf.sprintf "key%05d" i;
           ie_value = Some (Printf.sprintf "\"ieval%05d\"" i);
           ie_removed = false; ie_created = Int64.of_int i;
           ie_updated = Int64.of_int i });
    die
      (Duck_domain.instruction_blob_put db
         { Duck_domain.ib_hash = Printf.sprintf "ibhash%05d" i;
           ib_value = Some (Printf.sprintf "\"ibval%05d\"" i) });
    if i < 200 then
      die
        (Duck_domain.instruction_state_insert_ignore db
           { Duck_domain.is_session_id = Printf.sprintf "ses%05d" i;
             is_epoch_start = 0; is_through_seq = 0;
             is_initial =
               Printf.sprintf
                 "{\"k\":\"ibhash%05d\",\"m\":\"iscur%05d\"}" i i;
             is_current =
               Printf.sprintf
                 "{\"k\":\"ibhash%05d\",\"m\":\"iscur%05d\"}" i i })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("instruction_entry", "session_id");
      ("instruction_state", "session_id");
      ("instruction_blob", "hash") ];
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
  let dir = temp_dir "duck_phase111" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and semantics unchanged ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean entries/entry_put update + fk message verbatim"
    ((match Instruction_store.entries store "ses00042" with
      | Ok [ r ] -> r.Duck_domain.ie_key = "key00042"
      | _ -> false)
    && Instruction_store.entry_put store "ses00042" "key00042"
         (Some "\"new\"")
       = Ok ()
    && (match Instruction_store.entries store "ses00042" with
        | Ok [ r ] ->
            r.Duck_domain.ie_value = Some "\"new\""
            && r.ie_created = 42L
        | _ -> false)
    && Instruction_store.entry_put store "missing" "k" (Some "v")
       = Error
           (Sqlite_store.Invalid
              "FOREIGN KEY constraint failed: \
               instruction_entry.session_id -> session_v2"));
  Instruction_store.entries_copy store ~parent_id:"ses00001"
    ~child_id:"ses00002";
  check "clean entries_copy adds parent rows"
    (match Instruction_store.entries store "ses00002" with
     | Ok rows -> List.length rows = 2
     | Error _ -> false);
  check "clean state get/save/advance/insert_ignore"
    ((match Instruction_store.state_get store "ses00042" with
      | Some r -> r.Duck_domain.is_epoch_start = 0
      | None -> false)
    && (Instruction_store.state_save_current store "ses00200"
          "{\"k\":\"ibhash00002\"}";
        match Instruction_store.state_get store "ses00200" with
        | Some r -> r.Duck_domain.is_current = "{\"k\":\"ibhash00002\"}"
        | None -> false)
    && (Instruction_store.state_advance store "ses00042" 9;
        match Instruction_store.state_get store "ses00042" with
        | Some r ->
            r.Duck_domain.is_epoch_start = 9 && r.is_through_seq = 9
            && r.is_initial = r.is_current
        | None -> false)
    && (Instruction_store.state_insert_ignore store
          (state_row "ses00042");
        match Instruction_store.state_get store "ses00042" with
        | Some r -> r.Duck_domain.is_epoch_start = 9
        | None -> false));
  check "clean blob get/put replace"
    (Instruction_store.blob_get store "ibhash00042"
     = Some "\"ibval00042\""
    && (Instruction_store.blob_put store "ibhash00042"
          (Some "\"replaced\"");
        Instruction_store.blob_get store "ibhash00042"
        = Some "\"replaced\"")
    && Instruction_store.blob_get store "missing" = None);
  check "clean values_load/save roundtrip"
    (Sqlite_store.instruction_values_load store "ses00003"
     = [ ("k", Json.String "ibval00003") ]
    && (Sqlite_store.instruction_values_save store "ses00003"
          [ ("k2", Json.String "hello") ];
        Sqlite_store.instruction_values_load store "ses00003"
        = [ ("k2", Json.String "hello") ]));

  let path = at "clean_fork.db" in
  ignore (seed_duck path);
  let store = open_store path in
  Sqlite_store.instruction_fork_seed store ~parent_id:"ses00001"
    ~child_id:"ses00200" ~copied_seq:0;
  check "clean fork_seed copies entries + state"
    ((match Instruction_store.entries store "ses00200" with
      | Ok rows -> List.length rows = 2
      | Error _ -> false)
    && Instruction_store.state_get store "ses00200" <> None);

  (* ---- corrupt entry: read shape kept, writes refuse,
     fork_seed leaves no partial state seed ---- *)
  let path = at "corrupt_entry.db" in
  let duck_path = corrupt_with path "ieval00042" in
  let before = read_file duck_path in
  let store = open_store path in
  check "corrupt entry: entries shape kept"
    (Instruction_store.entries store "ses00042" = Ok []);
  check "corrupt entry: entry_put refused, file unchanged"
    ((match
        Instruction_store.entry_put store "ses00042" "key00042"
          (Some "\"new\"")
      with
      | Error _ -> true
      | Ok () -> false)
    && read_file duck_path = before);
  let before = read_file duck_path in
  Instruction_store.entries_copy store ~parent_id:"ses00001"
    ~child_id:"ses00002";
  check "corrupt entry: entries_copy writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Sqlite_store.instruction_fork_seed store ~parent_id:"ses00001"
    ~child_id:"ses00200" ~copied_seq:0;
  check "corrupt entry: fork_seed writes nothing"
    (read_file duck_path = before);
  Instruction_store.blob_put store "newhash" (Some "\"v\"");
  check "corrupt entry: no partial fork seed leaks into persist"
    (Instruction_store.state_get store "ses00200" = None
    && Instruction_store.blob_get store "newhash" = Some "\"v\"");

  (* ---- corrupt entry: remove_session shape kept, other
     tables survive, corrupt segment preserved ---- *)
  let path = at "corrupt_entry_remove.db" in
  let duck_path = corrupt_with path "ieval00042" in
  let store = open_store path in
  check "corrupt entry: remove_session shape kept"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "corrupt entry: remove keeps state + entry segment"
    (Instruction_store.state_get store "ses00002" <> None
    && find_sub (read_file duck_path) "ieval00002" <> None);

  (* ---- corrupt state: read shape kept, writes refuse,
     composites leave no partial blob/entry writes ---- *)
  let path = at "corrupt_state.db" in
  let duck_path = corrupt_with path "iscur00042" in
  let before = read_file duck_path in
  let store = open_store path in
  check "corrupt state: state_get/values_load shapes kept"
    (Instruction_store.state_get store "ses00042" = None
    && Sqlite_store.instruction_values_load store "ses00042" = []);
  Instruction_store.state_save_current store "ses00042"
    "{\"k\":\"x\"}";
  check "corrupt state: state_save_current writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Instruction_store.state_insert_ignore store (state_row "ses00042");
  check "corrupt state: state_insert_ignore writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Instruction_store.state_advance store "ses00042" 9;
  check "corrupt state: state_advance writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Sqlite_store.instruction_values_save store "ses00042"
    [ ("k2", Json.String "hello") ];
  check "corrupt state: values_save writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Sqlite_store.instruction_fork_seed store ~parent_id:"ses00001"
    ~child_id:"ses00200" ~copied_seq:0;
  check "corrupt state: fork_seed writes nothing"
    (read_file duck_path = before);
  Instruction_store.blob_put store "newhash" (Some "\"v\"");
  check "corrupt state: no partial fork entries leak into persist"
    ((match Instruction_store.entries store "ses00200" with
      | Ok rows -> List.length rows = 1
      | Error _ -> false)
    && Instruction_store.blob_get store "newhash" = Some "\"v\"");

  (* ---- corrupt blob: read shape kept, put and
     values_save refuse without writing ---- *)
  let path = at "corrupt_blob.db" in
  let duck_path = corrupt_with path "ibval00042" in
  let before = read_file duck_path in
  let store = open_store path in
  check "corrupt blob: blob_get/values_load shapes kept"
    (Instruction_store.blob_get store "ibhash00042" = None
    && Sqlite_store.instruction_values_load store "ses00042" = []);
  Instruction_store.blob_put store "ibhash00042" (Some "\"new\"");
  check "corrupt blob: blob_put writes nothing"
    (read_file duck_path = before);
  let before = read_file duck_path in
  Sqlite_store.instruction_values_save store "ses00042"
    [ ("k2", Json.String "hello") ];
  check "corrupt blob: values_save writes nothing"
    (read_file duck_path = before);
  Instruction_store.entry_put store "ses00042" "newkey"
    (Some "\"v\"") |> ignore;
  check "corrupt blob: no partial values state leaks into persist"
    (match Instruction_store.state_get store "ses00042" with
     | Some r ->
         find_sub r.Duck_domain.is_current "iscur00042" <> None
     | None -> false);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  let location =
    { Sqlite_store.project_id = "prj111"; directory = dir;
      slug = "p111"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  ignore (Sqlite_store.upsert_project store ~id:"prj111" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session store ~id:"ses111" ~location ());
  ignore
    (Sqlite_store.create_session store ~id:"ses112" ~location ());
  check "sqlite entry/state/blob/values/fork semantics"
    (Instruction_store.entry_put store "ses111" "k1"
       (Some "\"v1\"")
     = Ok ()
    && (Instruction_store.entries_copy store ~parent_id:"ses111"
          ~child_id:"ses112";
        match Instruction_store.entries store "ses112" with
        | Ok [ r ] -> r.Duck_domain.ie_key = "k1"
        | _ -> false)
    && (Instruction_store.blob_put store "h111" (Some "\"bv\"");
        Instruction_store.blob_get store "h111" = Some "\"bv\"")
    && (Sqlite_store.instruction_values_save store "ses111"
          [ ("k", Json.String "hello") ];
        Sqlite_store.instruction_values_load store "ses111"
        = [ ("k", Json.String "hello") ])
    && (Sqlite_store.instruction_fork_seed store
          ~parent_id:"ses111" ~child_id:"ses112" ~copied_seq:0;
        Instruction_store.state_get store "ses112" <> None));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 122: machine_link caller rewiring to the classified
   twins (real caller server_gap attach_db + invite/join/
   remove write-through).

   Grep of lib/ after phase 121: the classified twins exist
   (phases 87/95), but every duck call inside Machine_link
   still runs on the plain forms.  attach_db reads machine_all
   / kv_scan_prefix plain, so a corrupt segment silently
   reloads as no known machines and no pending invitations
   (paired keys forgotten, a printed join string dishonoured
   after restart).  persist_invitation writes through plain
   kv_set, whose internal reads swallow corruption: on a
   corrupt kv segment it blind-inserts a duplicate
   machine.invite:<id> row and reports success silently.
   The other writes (machine_insert_ignore / set_key /
   delete, kv_delete) already refuse via the classified
   mapping inside their plain forms, but duck_persist logs
   every refusal with the caller-shape "write dropped"
   wording, so a storage failure is indistinguishable from a
   dropped oversize write.  This phase rewires every
   machine_link duck call to the classified twins: shapes
   keep their historical form (unit writes, [] reload),
   corrupt reads/writes keep the default plus a stderr
   classified-failure line, writes refuse with zero writes,
   caller-shape refusals keep the historical "write dropped"
   wording verbatim.  Sqlite path unchanged.  Synthetic data
   only, isolated temp dir.

     dune build -j 2 test/test_duck_phase122.exe
     _build/default/test/test_duck_phase122.exe *)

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

let corrupt_marker duck_path marker =
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt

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

let fresh_registry () =
  Machine_link.make_registry
    (Option.get (Machine_link.identity_of_seed (String.make 32 'h')))

let listed registry =
  match Machine_link.list_json registry with
  | Json.Array entries ->
      List.filter_map
        (fun entry ->
          match Json.find "id" entry with
          | Some (Json.String id) -> Some id
          | _ -> None)
        entries
  | _ -> []

let future_expiry () =
  int_of_float (Unix.gettimeofday () *. 1000.) + 3_600_000

let () =
  let dir = temp_dir "duck_phase122" in
  let at name = Filename.concat dir name in

  (* ---- clean duck: invite persists, reload honours the
     invitation, join pairs, remove forgets ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let clean_path = at "clean.db" in
  let store = open_store clean_path in
  let registry = fresh_registry () in
  Machine_link.attach_db registry store;
  check "clean duck invite ok, listed"
    (Result.is_ok
       (Machine_link.invite registry ~name:"box" ~reach:[]
          ~replace:false)
     && listed registry = [ "box" ]);
  (* deterministic invitation through the persist surface, so
     the reload+join path can be exercised end to end *)
  Machine_link.persist_machine_row registry "crate";
  Machine_link.persist_invitation registry "crate"
    (Machine_link.secret_digest "crate-secret", future_expiry (),
     false);
  let registry2 = fresh_registry () in
  Machine_link.attach_db registry2 store;
  check "clean duck reload lists machines"
    (listed registry2 = [ "box"; "crate" ]);
  check "clean duck reloaded invitation joins and pairs"
    (Machine_link.join registry2 ~secret:"crate-secret"
       ~key:(String.make 32 'k')
     = Some "crate"
     && Machine_link.is_paired registry2 "crate");
  let registry3 = fresh_registry () in
  Machine_link.attach_db registry3 store;
  check "clean duck paired key survives reload"
    (Machine_link.is_paired registry3 "crate"
     && Machine_link.identify registry3 (String.make 32 'k')
        = Some "crate");
  check "clean duck remove forgets after reload"
    (Machine_link.remove registry3 "crate"
     &&
     let registry4 = fresh_registry () in
     Machine_link.attach_db registry4 store;
     listed registry4 = [ "box" ]);
  Sqlite_store.close store;

  (* ---- corrupt machine segment: reload is [] but no
     longer silent; writes refuse with zero writes ---- *)
  let mach_path = at "mach.db" in
  let mach_duck = mach_path ^ ".duck" in
  (let db = Duck_db.open_db () in
   die (Duck_db.machine_init db);
   die (Duck_db.kv_init db);
   for i = 1 to 200 do
     die
       (Duck_db.machine_insert_ignore db ~now_ms:1L
          (Printf.sprintf "mach%05d" i))
   done;
   die (Duck_db.save db mach_duck));
  corrupt_marker mach_duck "mach00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store mach_path in
  let registry = fresh_registry () in
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.attach_db registry store)
  in
  check "corrupt machine: reload [] but stderr reports failure"
    (listed registry = [] && contains err "machine duck backend"
     && contains err "failed");
  let before = read_file mach_duck in
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.persist_machine_row registry "mach00001")
  in
  check "corrupt machine: persist row refused, zero writes"
    (contains err "machine duck backend" && contains err "failed"
     && read_file mach_duck = before);
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.persist_key registry "mach00001"
          (String.make 32 'k'))
  in
  check "corrupt machine: persist key refused, zero writes"
    (contains err "machine duck backend" && contains err "failed"
     && read_file mach_duck = before);
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.persist_machine_delete registry "mach00001")
  in
  check "corrupt machine: persist delete refused, zero writes"
    (contains err "machine duck backend" && contains err "failed"
     && read_file mach_duck = before);
  Sqlite_store.close store;

  (* ---- corrupt kv segment holding a pending invitation:
     attach loses it loudly, persist_invitation refuses
     instead of blind-inserting a duplicate invite row ---- *)
  let kv_path = at "kv.db" in
  let kv_duck = kv_path ^ ".duck" in
  (let db = Duck_db.open_db () in
   die (Duck_db.machine_init db);
   die
     (Duck_db.machine_insert_ignore db ~now_ms:1L "box");
   die (Duck_db.kv_init db);
   die
     (Duck_db.kv_set db ~now_ms:1L "machine.invite:box"
        (Json.to_string
           (Json.Object
              [
                ( "hash",
                  Json.String
                    (Machine_link.secret_digest "box-secret") );
                ("expires", Json.Number (string_of_int (future_expiry ())));
                ("replace", Json.Bool false);
              ])));
   for i = 1 to 200 do
     die
       (Duck_db.kv_set db ~now_ms:1L
          (Printf.sprintf "filler%05d" i)
          (Printf.sprintf "kvval%05d" i))
   done;
   die (Duck_db.save db kv_duck));
  corrupt_marker kv_duck "kvval00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store kv_path in
  let registry = fresh_registry () in
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.attach_db registry store)
  in
  check "corrupt kv: invitation reload lost but stderr reports"
    (listed registry = [ "box" ]
     && Machine_link.join registry ~secret:"box-secret"
          ~key:(String.make 32 'k')
        = None
     && contains err "machine duck backend"
     && contains err "failed");
  let before = read_file kv_duck in
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.persist_invitation registry "box"
          (Machine_link.secret_digest "new-secret",
           future_expiry (), false))
  in
  check "corrupt kv: persist invitation refused, zero writes"
    (contains err "machine duck backend" && contains err "failed"
     && read_file kv_duck = before);
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.persist_invitation_remove registry "box")
  in
  check "corrupt kv: invitation remove refused, zero writes"
    (contains err "machine duck backend" && contains err "failed"
     && read_file kv_duck = before);
  Sqlite_store.close store;

  (* ---- caller-shape refusal keeps the historical dropped
     wording (oversize name, clean duck) ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let shape_path = at "shape.db" in
  let store = open_store shape_path in
  let registry = fresh_registry () in
  Machine_link.attach_db registry store;
  let (), err =
    capture_stderr dir (fun () ->
        Machine_link.persist_machine_row registry
          (String.make (Duck_db.max_cell_bytes + 1) 'x'))
  in
  check "caller-shape: oversize write dropped verbatim"
    (contains err "machine duck backend: write dropped:"
     && not (contains err "failed"));
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let sql_path = at "sqlite.db" in
  let store = open_store sql_path in
  let registry = fresh_registry () in
  Machine_link.attach_db registry store;
  check "sqlite invite ok, listed"
    (Result.is_ok
       (Machine_link.invite registry ~name:"box" ~reach:[]
          ~replace:false)
     && listed registry = [ "box" ]);
  Machine_link.persist_machine_row registry "crate";
  Machine_link.persist_invitation registry "crate"
    (Machine_link.secret_digest "crate-secret", future_expiry (),
     false);
  let registry2 = fresh_registry () in
  Machine_link.attach_db registry2 store;
  check "sqlite reload + join pairs"
    (listed registry2 = [ "box"; "crate" ]
     && Machine_link.join registry2 ~secret:"crate-secret"
          ~key:(String.make 32 'k')
        = Some "crate"
     && Machine_link.is_paired registry2 "crate");
  check "sqlite remove forgets after reload"
    (Machine_link.remove registry2 "crate"
     &&
     let registry3 = fresh_registry () in
     Machine_link.attach_db registry3 store;
     listed registry3 = [ "box" ]);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

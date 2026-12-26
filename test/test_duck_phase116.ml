(* Phase 116: permission_saved + env_secret caller rewiring
   to the classified twins.

   Last two store families with real callers (cli
   permission list/insert + env_secret rows/set/remove,
   server_gap permission list/update/remove + secret
   persist/delete/load) still on the plain swallowing
   surface.  Phase 91/101 prepared the permission twins,
   phase 89/105 the env_secret twins, but the callers never
   moved: permission list reads a corrupt segment as []
   silently (saved permissions re-prompt, no trace),
   env_secret list_all reads it as Ok [] silently (secrets
   vanish from the resolved environment, no trace), the
   set_preserving/set_full probes (get_key/all) swallow a
   failed read and only the put's materialize backstops a
   blind insert, and both families probe the project
   parent through plain [fk_project], so a corrupt project
   segment is misreported as a plain FK failure.  Writes
   already refuse on a corrupt own segment (classified
   wrappers / materializing put) -- this phase rewires
   every duck call in both files to the classified twins
   and the FK probe to a classified parent check: shapes
   kept ([] / Ok [] / unit / result with verbatim
   message), failures log to stderr, writes refuse with
   zero writes.  Sqlite path unchanged.

   Synthetic data only (fake secret values), isolated
   temp dir.

     dune build -j 2 test/test_duck_phase116.exe
     _build/default/test/test_duck_phase116.exe *)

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

(* run [f] with stderr redirected to a temp file; returns
   the value and everything written to stderr *)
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

(* 200 projects; 200 permission rows under prj00001
   (permNNNNN / actNNNNN / resNNNNN, created = row number);
   200 env_secret rows NAME00001..NAME00200, odd global,
   even project prj00001, fake values fakevalNNNNN *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.project_upsert db
         ~id:(Printf.sprintf "prj%05d" i)
         ~worktree:(Printf.sprintf "/root%05d" i) ~vcs:None
         ~name:(Some (Printf.sprintf "pname%05d" i)) ~now_ms:1L)
  done;
  die (Duck_domain.permission_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.permission_insert_ignore db
         { Duck_domain.p_id = Printf.sprintf "perm%05d" i;
           p_project_id = "prj00001";
           p_action = Printf.sprintf "act%05d" i;
           p_resource = Printf.sprintf "res%05d" i;
           p_created = Int64.of_int i; p_updated = Int64.of_int i })
  done;
  die (Duck_domain.env_secret_init db);
  for i = 1 to 200 do
    let global = i mod 2 = 1 in
    die
      (Duck_domain.env_secret_put db
         { Duck_domain.es_id = Printf.sprintf "esid%05d" i;
           es_name = Printf.sprintf "NAME%05d" i;
           es_scope = (if global then "global" else "project");
           es_scope_key =
             (if global then "global" else "project:prj00001");
           es_project_id = (if global then None else Some "prj00001");
           es_value = Printf.sprintf "fakeval%05d" i;
           es_created = Int64.of_int i; es_updated = Int64.of_int i })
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

let perm_row id project resource created =
  { Duck_domain.p_id = id; p_project_id = project; p_action = "actnew";
    p_resource = resource; p_created = created; p_updated = created }

let secret_row id name scope scope_key project value created updated =
  { Duck_domain.es_id = id; es_name = name; es_scope = scope;
    es_scope_key = scope_key; es_project_id = project;
    es_value = value; es_created = created; es_updated = updated }

let () =
  let dir = temp_dir "duck_phase116" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean permission list 200 created-asc order"
    (let rows = Permission_saved.list store "prj00001" in
     List.length rows = 200
     && (List.hd rows).Duck_domain.p_id = "perm00001"
     && (List.nth rows 199).p_id = "perm00200"
     && Permission_saved.list store "prj00002" = []);
  Permission_saved.insert_ignore store
    (perm_row "perm99999" "prj00001" "resnew" 99999L);
  Permission_saved.insert_ignore store
    (perm_row "perm99999" "prj00001" "resdup" 88888L);
  check "clean permission insert lands, duplicate id ignored"
    (let rows = Permission_saved.list store "prj00001" in
     List.length rows = 201
     && (List.nth rows 200).p_resource = "resnew");
  Permission_saved.insert_ignore store
    (perm_row "permmiss" "prjmissing" "resmiss" 77777L);
  check "clean permission insert missing project dropped"
    (Permission_saved.list store "prjmissing" = []
     && List.length (Permission_saved.list store "prj00001") = 201);
  Permission_saved.update store ~id:"perm00042" ~action:"actupd"
    ~resource:"resupd";
  check "clean permission update lands"
    (match
       List.find_opt
         (fun (r : Duck_domain.permission_row) -> r.p_id = "perm00042")
         (Permission_saved.list store "prj00001")
     with
     | Some r -> r.p_action = "actupd" && r.p_resource = "resupd"
     | None -> false);
  Permission_saved.remove store "perm99999";
  check "clean permission remove lands"
    (List.length (Permission_saved.list store "prj00001") = 200);
  check "clean env list_all 200 sorted, list_for_project filter"
    (match
       ( Env_secret_store.list_all store,
         Env_secret_store.list_for_project store "prj00001",
         Env_secret_store.list_for_project store "prj00002" )
     with
     | Ok all, Ok for1, Ok for2 ->
         List.length all = 200
         && (List.hd all).Duck_domain.es_name = "NAME00001"
         && (List.nth all 199).es_name = "NAME00200"
         && List.length for1 = 200 && List.length for2 = 100
         && List.for_all
              (fun (r : Duck_domain.env_secret_row) ->
                r.es_scope = "global")
              for2
     | _ -> false);
  check "clean env set_preserving keeps id/created, new lands"
    (Env_secret_store.set_preserving store
       (secret_row "esid99999" "NAME00001" "global" "global" None
          "fakenew1" 9999L 8888L)
     = Ok ()
     && Env_secret_store.set_preserving store
          (secret_row "esid90001" "NAME90001" "global" "global" None
             "fakenew2" 9001L 9001L)
        = Ok ()
     &&
     match Env_secret_store.list_all store with
     | Ok rows -> (
         List.length rows = 201
         &&
         match
           List.find_opt
             (fun (r : Duck_domain.env_secret_row) ->
               r.es_name = "NAME00001")
             rows
         with
         | Some r ->
             r.es_id = "esid00001" && r.es_created = 1L
             && r.es_value = "fakenew1" && r.es_updated = 8888L
         | None -> false)
     | Error _ -> false);
  check "clean env set_full replaces id/created"
    (Env_secret_store.set_full store
       (secret_row "esid77777" "NAME00003" "global" "global" None
          "fakenew3" 7777L 7777L)
     = Ok ()
     &&
     match Env_secret_store.list_all store with
     | Ok rows -> (
         match
           List.find_opt
             (fun (r : Duck_domain.env_secret_row) ->
               r.es_name = "NAME00003")
             rows
         with
         | Some r ->
             r.es_id = "esid77777" && r.es_created = 7777L
             && r.es_value = "fakenew3"
         | None -> false)
     | Error _ -> false);
  check "clean env PK conflict message verbatim"
    (Env_secret_store.set_preserving store
       (secret_row "esid00005" "NAME99999" "global" "global" None
          "fakeconflict" 5L 5L)
     = Error
         (Sqlite_store.Invalid
            "UNIQUE constraint failed: env_secret.id: esid00005"));
  check "clean env missing project FK message verbatim"
    (let row =
       secret_row "esidmiss" "NAMEMISS" "project"
         "project:prjmissing" (Some "prjmissing") "fakemiss" 1L 1L
     in
     let fk =
       Error
         (Sqlite_store.Invalid
            "FOREIGN KEY constraint failed: env_secret.project_id \
             -> project")
     in
     Env_secret_store.set_preserving store row = fk
     && Env_secret_store.set_full store row = fk);
  check "clean env remove existing/missing, delete_project scope"
    (Env_secret_store.remove store ~scope_key:"global"
       ~name:"NAME90001"
     = Ok true
     && Env_secret_store.remove store ~scope_key:"global"
          ~name:"NAME90001"
        = Ok false
     && Env_secret_store.delete_project store "prj00001" = Ok true
     &&
     match Env_secret_store.list_all store with
     | Ok rows ->
         List.length rows = 100
         && List.for_all
              (fun (r : Duck_domain.env_secret_row) ->
                r.es_scope = "global")
              rows
     | Error _ -> false);

  (* ---- corrupt permission segment: list shape kept but
     no longer silent; writes refuse with zero writes ---- *)
  let path = at "corrupt_perm.db" in
  let duck_path = corrupt_with path "res00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let rows, err =
    capture_stderr dir (fun () ->
        Permission_saved.list store "prj00001")
  in
  check "corrupt permission: list [] shape, stderr reports failure"
    (rows = [] && contains err "permission" && contains err "failed");
  Permission_saved.insert_ignore store
    (perm_row "perm88888" "prj00001" "res88888" 88888L);
  Permission_saved.update store ~id:"perm00001" ~action:"x"
    ~resource:"y";
  Permission_saved.remove store "perm00001";
  check "corrupt permission: insert/update/remove zero writes"
    (read_file duck_path = before);

  (* ---- corrupt env_secret segment: list_all Ok [] shape
     but no longer silent; every write refuses zero-write
     (no blind insert past the swallowing probes) ---- *)
  let path = at "corrupt_env.db" in
  let duck_path = corrupt_with path "fakeval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let listed, err =
    capture_stderr dir (fun () -> Env_secret_store.list_all store)
  in
  check "corrupt env: list_all Ok [] shape, stderr reports failure"
    (listed = Ok [] && contains err "env_secret"
     && contains err "failed"
     && Env_secret_store.list_for_project store "prj00001" = Ok []);
  check "corrupt env: set_preserving/set_full refuse, zero writes"
    (is_error
       (Env_secret_store.set_preserving store
          (secret_row "esid88888" "NAME00001" "global" "global" None
             "fakeblind" 1L 2L))
     && is_error
          (Env_secret_store.set_full store
             (secret_row "esid88889" "NAME88889" "global" "global"
                None "fakeblind" 1L 2L))
     && read_file duck_path = before);
  check "corrupt env: remove/delete_project refuse, zero writes"
    (is_error
       (Env_secret_store.remove store ~scope_key:"global"
          ~name:"NAME00001")
     && is_error (Env_secret_store.delete_project store "prj00001")
     && read_file duck_path = before);

  (* ---- corrupt project segment: FK probe reports the
     corruption, not a plain FK failure; zero writes ---- *)
  let path = at "corrupt_prj.db" in
  let duck_path = corrupt_with path "pname00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let fk_msg =
    "FOREIGN KEY constraint failed: env_secret.project_id -> project"
  in
  let row =
    secret_row "esid66666" "NAME66666" "project" "project:prj00042"
      (Some "prj00042") "fake66666" 1L 1L
  in
  check "corrupt project: env set_preserving reports corruption"
    (match Env_secret_store.set_preserving store row with
     | Error (Sqlite_store.Invalid msg) ->
         msg <> fk_msg && read_file duck_path = before
     | _ -> false);
  check "corrupt project: env set_full reports corruption"
    (match Env_secret_store.set_full store row with
     | Error (Sqlite_store.Invalid msg) ->
         msg <> fk_msg && read_file duck_path = before
     | _ -> false);
  let (), err =
    capture_stderr dir (fun () ->
        Permission_saved.insert_ignore store
          (perm_row "perm66666" "prj00042" "res66666" 66666L))
  in
  check "corrupt project: permission insert reports corruption"
    (contains err "permission" && not (contains err "FOREIGN KEY")
     && read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"prj116" ~worktree:dir ());
  Permission_saved.insert_ignore store
    (perm_row "perm116" "prj116" "res116" 116L);
  Permission_saved.update store ~id:"perm116" ~action:"act116b"
    ~resource:"res116b";
  check "sqlite permission insert/list/update/remove unchanged"
    (match Permission_saved.list store "prj116" with
     | [ r ] -> r.p_action = "act116b" && r.p_resource = "res116b"
     | _ -> false);
  Permission_saved.remove store "perm116";
  check "sqlite permission remove unchanged"
    (Permission_saved.list store "prj116" = []);
  check "sqlite env set/list/remove unchanged"
    (Env_secret_store.set_preserving store
       (secret_row "esid116" "NAME116" "project" "project:prj116"
          (Some "prj116") "fake116" 116L 116L)
     = Ok ()
     && Env_secret_store.set_preserving store
          (secret_row "esid116b" "NAME116" "project" "project:prj116"
             (Some "prj116") "fake116b" 999L 117L)
        = Ok ()
     &&
     match Env_secret_store.list_all store with
     | Ok [ r ] ->
         r.es_id = "esid116" && r.es_created = 116L
         && r.es_value = "fake116b"
         && Env_secret_store.remove store
              ~scope_key:"project:prj116" ~name:"NAME116"
            = Ok true
         && Env_secret_store.list_all store = Ok []
     | _ -> false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

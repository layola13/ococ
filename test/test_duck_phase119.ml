(* Phase 119: session_v2 caller rewiring to the classified
   twins (sqlite_store inline session_v2 family).

   Grep of lib/ after phase 118: the session_v2 classified
   twins exist since phase 99, but the core session surface
   in sqlite_store still runs on the plain swallowing forms:
   get_session / get_session_metadata read a corrupt segment
   as Ok None silently (the session is forgotten, and
   create_session then re-creates over it), list_sessions
   reads it as Ok [] silently (every session vanishes; the
   parent/project keyed probe swallows too),
   session_v2_update_columns answers Ok false (misreported
   as not-found), put_session's existence probe sees None
   and either misreports "session_location is required" or
   blind-inserts a duplicate id row over the corrupt segment
   (its fk_project probe likewise misreports corruption as
   a missing project), and the plain-shape readers
   (location rows, environment-ready, stats scan, asset
   revert probe, session location, append touch) swallow
   with no trace.  This phase rewires every session_v2 duck
   call in sqlite_store to the classified twins: result
   shapes keep their form with a classified Error plus a
   stderr line, plain shapes keep their default plus the
   stderr line, writes refuse with zero writes.  Messages
   verbatim, sqlite path unchanged.  Synthetic data only,
   isolated temp dir.

     dune build -j 2 test/test_duck_phase119.exe
     _build/default/test/test_duck_phase119.exe *)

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

(* 200 session_v2 rows under one project, titles sestitleNNNNN *)
let ses_cells i =
  List.mapi
    (fun idx _ ->
      match idx with
      | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
      | 1 -> Duck_db.Text "proj00001"
      | 6 -> Duck_db.Text (Printf.sprintf "slug%05d" i)
      | 7 -> Duck_db.Text "/tmp/duck119"
      | 9 -> Duck_db.Text (Printf.sprintf "sestitle%05d" i)
      | 10 -> Duck_db.Text "2.5.1"
      | 27 | 28 -> Duck_db.Int (Int64.of_int i)
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.project_init db);
  die
    (Duck_db.project_upsert db ~id:"proj00001" ~worktree:"/tmp/duck119"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_db.session_v2_init db);
  for i = 1 to 200 do
    die (Duck_db.session_v2_upsert db (ses_cells i))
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

let location =
  { Sqlite_store.project_id = "proj00001";
    directory = "/tmp/duck119";
    slug = "slugnew";
    version = "2.5.1";
    workspace_id = None;
    path = None }

let () =
  let dir = temp_dir "duck_phase119" in
  let at name = Filename.concat dir name in
  Duck_backend.set_backend (Some Duck_backend.Duck);

  (* ---- clean duck: shapes and semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean get_session/metadata/missing"
    ((match Sqlite_store.get_session store "ses00042" with
      | Ok (Some s) -> s.Session.id = "ses00042"
      | _ -> false)
     && (match Sqlite_store.get_session_metadata store "ses00042" with
         | Ok (Some s) -> s.Session.id = "ses00042"
         | _ -> false)
     && Sqlite_store.get_session store "sesmissing" = Ok None);
  check "clean list_sessions unscoped/project-scoped order"
    ((match Sqlite_store.list_sessions store ~limit:300 () with
      | Ok rows ->
          List.length rows = 200
          && (List.hd rows).Session.id = "ses00200"
      | Error _ -> false)
     && (match
           Sqlite_store.list_sessions store ~project_id:"proj00001"
             ~limit:300 ()
         with
         | Ok rows -> List.length rows = 200
         | Error _ -> false)
     && (match
           Sqlite_store.list_sessions store ~project_id:"projmissing"
             ~limit:300 ()
         with
         | Ok rows -> rows = []
         | Error _ -> false));
  check "clean put_session new/existing, update_columns true/false"
    (Result.is_ok
       (Sqlite_store.put_session store ~location
          (Session.create ~title:"newone" "sesnew01"))
     && Result.is_ok
          (Sqlite_store.put_session store
             (Session.create ~title:"renamed" "ses00042"))
     && Sqlite_store.session_v2_update_columns store "ses00042"
          [ ("title", Some "sestitle-upd") ]
        = Ok true
     && Sqlite_store.session_v2_update_columns store "sesmissing"
          [ ("title", Some "x") ]
        = Ok false
     && List.length (Sqlite_store.session_v2_location_rows store) = 201
     && Sqlite_store.session_environment_ready store "ses00042");
  check "clean put_session orphan project FK message verbatim"
    (match
       Sqlite_store.put_session store
         ~location:{ location with project_id = "projmissing" }
         (Session.create ~title:"orphan" "sesorphan")
     with
     | Error (Sqlite_store.Invalid msg) ->
         contains msg "FOREIGN KEY"
     | _ -> false);

  (* ---- corrupt session_v2 segment: reads Error + stderr,
     writes refuse zero-write, no Ok false/None/[] misreport ---- *)
  let path = at "corrupt.db" in
  let duck_path = corrupt_with path "sestitle00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let got, err =
    capture_stderr dir (fun () ->
        Sqlite_store.get_session store "ses00042")
  in
  check "corrupt session_v2: get_session Error, stderr reports failure"
    (is_error got && contains err "session_v2" && contains err "failed");
  let got, err =
    capture_stderr dir (fun () ->
        Sqlite_store.get_session_metadata store "ses00042")
  in
  check "corrupt session_v2: metadata Error, stderr reports failure"
    (is_error got && contains err "session_v2" && contains err "failed");
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.list_sessions store ~limit:300 ())
  in
  check "corrupt session_v2: list Error, stderr reports failure"
    (is_error rows && contains err "session_v2"
     && contains err "failed");
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.list_sessions store ~project_id:"proj00001"
          ~limit:300 ())
  in
  check "corrupt session_v2: project list Error, stderr reports"
    (is_error rows && contains err "session_v2"
     && contains err "failed");
  let locs, err =
    capture_stderr dir (fun () ->
        Sqlite_store.session_v2_location_rows store)
  in
  check "corrupt session_v2: location_rows [] but stderr reports"
    (locs = [] && contains err "session_v2" && contains err "failed");
  check "corrupt session_v2: put existing/new refuse, zero writes"
    (is_error
       (Sqlite_store.put_session store
          (Session.create ~title:"renamed" "ses00042"))
     && is_error
          (Sqlite_store.put_session store ~location
             (Session.create ~title:"renamed" "ses00042"))
     && is_error
          (Sqlite_store.put_session store ~location
             (Session.create ~title:"newone" "sesnew02"))
     && read_file duck_path = before);
  check "corrupt session_v2: update_columns Error, zero writes"
    (is_error
       (Sqlite_store.session_v2_update_columns store "ses00042"
          [ ("title", Some "sestitle-upd") ])
     && read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let store = open_store (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"proj00001"
       ~worktree:"/tmp/duck119" ());
  check "sqlite put/get/list/update_columns unchanged"
    (Result.is_ok
       (Sqlite_store.put_session store ~location
          (Session.create ~title:"sqliteone" "ses00119"))
     && (match Sqlite_store.get_session store "ses00119" with
         | Ok (Some s) -> s.Session.id = "ses00119"
         | _ -> false)
     && Sqlite_store.get_session store "sesmissing" = Ok None
     && (match Sqlite_store.list_sessions store ~limit:10 () with
         | Ok [ s ] -> s.Session.id = "ses00119"
         | _ -> false)
     && Sqlite_store.session_v2_update_columns store "ses00119"
          [ ("title", Some "sqlite-upd") ]
        = Ok true);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

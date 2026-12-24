(* Phase 118: credential caller rewiring to the classified
   twins (sqlite_store inline credential family).

   Grep of lib/ after phase 117: account/job/event/
   workspace/project_directory stores have no OCaml caller,
   but the credential family in sqlite_store has real
   callers everywhere (cli auth, server_gap credential
   routes, migrations, store_wiring) and still runs on the
   plain swallowing surface.  Classified twins were
   prepared earlier, yet the callers never moved:
   credential_all / credential_list read a corrupt segment
   as Ok [] silently (every credential vanishes),
   credential_get / credential_active read it as Ok None
   silently (the active credential is forgotten), and the
   read-modify-write probes swallow too: create's
   duplicate-id / current-active probe sees [], update /
   activate / remove answer Ok false (misreported as
   not-found).  Writes are backstopped only by the put /
   delete materialize.  This phase rewires every duck call
   in the family to the classified twins: the API already
   returns a result, so a corrupt read is now an Error
   (like the broken-backend and sqlite paths) plus a
   stderr classified-failure line, and writes refuse with
   zero writes.  Messages verbatim, sqlite path unchanged.
   Synthetic fake values only, isolated temp dir.

     dune build -j 2 test/test_duck_phase118.exe
     _build/default/test/test_duck_phase118.exe *)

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

let fake_value i =
  Credential.Key
    { key = Printf.sprintf "fakekey%05d" i; metadata = None }

(* 200 credential rows, one integration, cred00200 active *)
let cred_row i =
  { Duck_db.cr_id = Printf.sprintf "cred%05d" i;
    cr_integration_id = Some "intg00001";
    cr_label = Printf.sprintf "credlabel%05d" i;
    cr_value = Credential.value_to_string (fake_value i);
    cr_connector_id = None; cr_method_id = None;
    cr_active = Some (if i = 200 then 1L else 0L);
    cr_created = Int64.of_int i; cr_updated = Int64.of_int i }

let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.credential_init db);
  for i = 1 to 200 do die (Duck_db.credential_put db (cred_row i)) done;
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

let entry_id = function
  | Ok (Some e) -> Some e.Credential.id
  | _ -> None

let () =
  let dir = temp_dir "duck_phase118" in
  let at name = Filename.concat dir name in
  Duck_backend.set_backend (Some Duck_backend.Duck);

  (* ---- clean duck: shapes and semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean credential_all 200, inactive-asc then active last"
    (match Sqlite_store.credential_all store with
     | Ok rows ->
         List.length rows = 200
         && (List.hd rows).Credential.id = "cred00001"
         && (List.nth rows 199).id = "cred00200"
         && (List.nth rows 199).active
     | Error _ -> false);
  check "clean credential_list/get/active/missing"
    ((match Sqlite_store.credential_list store "intg00001" with
      | Ok rows -> List.length rows = 200
      | Error _ -> false)
     && entry_id (Sqlite_store.credential_get store "cred00042")
        = Some "cred00042"
     && Sqlite_store.credential_get store "credmissing" = Ok None
     && entry_id (Sqlite_store.credential_active store "intg00001")
        = Some "cred00200"
     && Sqlite_store.credential_active store "intgmissing" = Ok None);
  check "clean create duplicate id verbatim, new active deactivates"
    (Sqlite_store.credential_create store ~id:"cred00042"
       ~integration_id:"intg00001" (fake_value 999)
     = Error (Sqlite_store.Invalid "credential already exists: cred00042")
     && (match
           Sqlite_store.credential_create store ~id:"crednew01"
             ~integration_id:"intg00001" (fake_value 999)
         with
         | Ok e -> e.Credential.active
         | Error _ -> false)
     && entry_id (Sqlite_store.credential_active store "intg00001")
        = Some "crednew01"
     && (match Sqlite_store.credential_get store "cred00200" with
         | Ok (Some e) -> not e.active
         | _ -> false));
  check "clean activate/update/remove promotion"
    (Sqlite_store.credential_activate store "cred00042" = Ok true
     && entry_id (Sqlite_store.credential_active store "intg00001")
        = Some "cred00042"
     && Sqlite_store.credential_activate store "credmissing" = Ok false
     && Sqlite_store.credential_update store "cred00042"
          ~label:"credlabel-upd" ()
        = Ok true
     && (match Sqlite_store.credential_get store "cred00042" with
         | Ok (Some e) -> e.label = "credlabel-upd"
         | _ -> false)
     && Sqlite_store.credential_update store "credmissing"
          ~label:"x" ()
        = Ok false
     && Sqlite_store.credential_remove store "cred00042" = Ok true
     && Sqlite_store.credential_get store "cred00042" = Ok None
     && entry_id (Sqlite_store.credential_active store "intg00001")
        <> None
     && Sqlite_store.credential_remove store "cred00042" = Ok false);

  (* ---- corrupt credential segment: reads Error + stderr,
     writes refuse zero-write, no Ok false misreport ---- *)
  let path = at "corrupt.db" in
  let duck_path = corrupt_with path "credlabel00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let rows, err =
    capture_stderr dir (fun () -> Sqlite_store.credential_all store)
  in
  check "corrupt credential: all Error, stderr reports failure"
    (is_error rows && contains err "credential"
     && contains err "failed");
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.credential_list store "intg00001")
  in
  check "corrupt credential: list Error, stderr reports failure"
    (is_error rows && contains err "credential"
     && contains err "failed");
  let got, err =
    capture_stderr dir (fun () ->
        Sqlite_store.credential_get store "cred00042")
  in
  check "corrupt credential: get Error, stderr reports failure"
    (is_error got && contains err "credential"
     && contains err "failed");
  let active, err =
    capture_stderr dir (fun () ->
        Sqlite_store.credential_active store "intg00001")
  in
  check "corrupt credential: active Error, stderr reports failure"
    (is_error active && contains err "credential"
     && contains err "failed");
  check "corrupt credential: create existing/new refuse, zero writes"
    (is_error
       (Sqlite_store.credential_create store ~id:"cred00042"
          ~integration_id:"intg00001" (fake_value 999))
     && is_error
          (Sqlite_store.credential_create store ~id:"crednew02"
             ~integration_id:"intg00001" (fake_value 999))
     && read_file duck_path = before);
  check "corrupt credential: update/activate/remove Error, zero writes"
    (is_error
       (Sqlite_store.credential_update store "cred00042"
          ~label:"credlabel-upd" ())
     && is_error (Sqlite_store.credential_activate store "cred00042")
     && is_error (Sqlite_store.credential_remove store "cred00042")
     && read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let store = open_store (at "sqlite.db") in
  check "sqlite credential create/all/active/activate unchanged"
    ((match
        Sqlite_store.credential_create store ~id:"cred00118"
          ~integration_id:"intg00001" (fake_value 118)
      with
      | Ok e -> e.Credential.active
      | Error _ -> false)
     && (match Sqlite_store.credential_all store with
         | Ok [ e ] -> e.id = "cred00118"
         | _ -> false)
     && entry_id (Sqlite_store.credential_active store "intg00001")
        = Some "cred00118"
     && Sqlite_store.credential_create store ~id:"cred00118"
          ~integration_id:"intg00001" (fake_value 118)
        = Error
            (Sqlite_store.Invalid
               "credential already exists: cred00118"));
  check "sqlite credential update/remove unchanged"
    (Sqlite_store.credential_update store "cred00118"
       ~label:"credlabel-sqlite" ()
     = Ok true
     && Sqlite_store.credential_remove store "cred00118" = Ok true
     && Sqlite_store.credential_all store = Ok []);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

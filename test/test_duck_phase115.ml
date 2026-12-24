(* Phase 115: worktree inline caller rewiring to the
   classified twins.

   Remaining caller families after phase 114 were weighed by
   real callers and data-loss shape.  project_directory /
   workspace have no OCaml caller (wiring points only, and
   [exists] "workspace" has no caller at all);
   permission_saved and env_secret have real callers
   (cli/server_gap) but their writes already refuse on a
   corrupt segment (permission insert/update/delete are
   classified wrappers, env_secret put materializes the
   table), leaving only silent list reads -- saved
   permissions re-prompt and secrets vanish from the
   resolved environment, both fail-safe directions.  The
   worktree inline surface in Sqlite_store is the last
   family with a blind-write shape behind real callers
   (Worktree.store_*_row via Worktree_wire.make_sqlite,
   cli's permission-exempt worktree list): phase 100
   prepared the classified twins, but list/find still
   swallow through the plain forms and create probes
   through the swallowing [worktree_find] plus the plain
   [fk_project].  On a corrupt worktree segment an existing
   owned row reads as absent, so create blind-inserts a
   duplicate (project_id, directory) row and reports
   landed -- bypassing the never-replace-another-strategy's
   -ownership rule -- and a brand-new directory blind-
   inserts into the corrupt table; list/find silently
   report no worktrees; a corrupt project segment is
   misreported as a plain FK failure.  This phase rewires
   list/find/create/remove and the FK probe to the
   classified twins: shapes kept (Ok [] / Ok None / Ok
   bool / Error (Sqlite_error msg) verbatim), failures log
   to stderr, writes refuse with zero writes.  Sqlite path
   unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase115.exe
     _build/default/test/test_duck_phase115.exe *)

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

(* 200 projects; 200 worktree rows under prj00001
   (/wt00001../wt00200, strategy stratNNNNN, row 199
   unowned), time_created = row number *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.project_init db);
  for i = 1 to 200 do
    die
      (Duck_db.project_upsert db
         ~id:(Printf.sprintf "prj%05d" i)
         ~worktree:(Printf.sprintf "/root%05d" i) ~vcs:None
         ~name:(Some (Printf.sprintf "pname%05d" i)) ~now_ms:1L)
  done;
  die (Duck_db.worktree_init db);
  for i = 1 to 200 do
    let landed =
      die
        (Duck_db.worktree_create db ~project_id:"prj00001"
           ~directory:(Printf.sprintf "/wt%05d" i)
           ~strategy:
             (if i = 199 then None
              else Some (Printf.sprintf "strat%05d" i))
           ~replace:false ~now_ms:(Int64.of_int i))
    in
    if not landed then failwith "seed worktree_create not landed"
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
  let dir = temp_dir "duck_phase115" in
  let at name = Filename.concat dir name in
  Duck_backend.set_backend (Some Duck_backend.Duck);

  (* ---- clean duck: shapes and ownership semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean list 200 desc-created order"
    (match Sqlite_store.worktree_list store ~project_id:"prj00001" with
     | Ok rows ->
         List.length rows = 200
         && (List.hd rows).Sqlite_store.directory = "/wt00200"
         && (List.nth rows 199).directory = "/wt00001"
     | Error _ -> false);
  check "clean find existing/missing shapes"
    (Sqlite_store.worktree_find store ~project_id:"prj00001"
       ~directory:"/wt00042"
     = Ok
         (Some
            { Sqlite_store.directory = "/wt00042";
              strategy = Some "strat00042" })
     && Sqlite_store.worktree_find store ~project_id:"prj00001"
          ~directory:"/wtmissing"
        = Ok None);
  check "clean create owned row never replaces ownership"
    (Sqlite_store.worktree_create store ~project_id:"prj00001"
       ~directory:"/wt00042" ~strategy:"other" ()
     = Ok false
     && Sqlite_store.worktree_find store ~project_id:"prj00001"
          ~directory:"/wt00042"
        = Ok
            (Some
               { Sqlite_store.directory = "/wt00042";
                 strategy = Some "strat00042" }));
  check "clean create claims unowned row"
    (Sqlite_store.worktree_create store ~project_id:"prj00001"
       ~directory:"/wt00199" ~strategy:"claimed" ()
     = Ok true
     && Sqlite_store.worktree_find store ~project_id:"prj00001"
          ~directory:"/wt00199"
        = Ok
            (Some
               { Sqlite_store.directory = "/wt00199";
                 strategy = Some "claimed" }));
  check "clean create new row lands, list grows"
    (Sqlite_store.worktree_create store ~project_id:"prj00001"
       ~directory:"/wt99999" ~strategy:"newstrat" ()
     = Ok true
     && (match
           Sqlite_store.worktree_list store ~project_id:"prj00001"
         with
         | Ok rows -> List.length rows = 201
         | Error _ -> false));
  check "clean create missing project FK message verbatim"
    (Sqlite_store.worktree_create store ~project_id:"prjmissing"
       ~directory:"/wt88888" ~strategy:"s" ()
     = Error
         (Sqlite_store.Sqlite_error
            "FOREIGN KEY constraint failed: worktree.project_id \
             -> project"));
  check "clean relative directory rejected verbatim"
    (Sqlite_store.worktree_create store ~project_id:"prj00001"
       ~directory:"relative" ()
     = Error (Sqlite_store.Invalid "Path is not absolute: relative"));
  check "clean remove existing then missing"
    (Sqlite_store.worktree_remove store ~project_id:"prj00001"
       ~directory:"/wt99999"
     = Ok true
     && Sqlite_store.worktree_remove store ~project_id:"prj00001"
          ~directory:"/wt99999"
        = Ok false);

  (* ---- corrupt worktree segment: reads keep shape, every
     write refuses with zero writes (no blind duplicate, no
     ownership bypass) ---- *)
  let path = at "corrupt_wt.db" in
  let duck_path = corrupt_with path "strat00042" in
  let store = open_store path in
  let before = read_file duck_path in
  check "corrupt worktree: list/find shapes kept"
    (Sqlite_store.worktree_list store ~project_id:"prj00001" = Ok []
     && Sqlite_store.worktree_find store ~project_id:"prj00001"
          ~directory:"/wt00042"
        = Ok None);
  check "corrupt worktree: remove refuses, zero writes"
    (is_error
       (Sqlite_store.worktree_remove store ~project_id:"prj00001"
          ~directory:"/wt00042")
     && read_file duck_path = before);
  check "corrupt worktree: create owned refuses, zero writes"
    (is_error
       (Sqlite_store.worktree_create store ~project_id:"prj00001"
          ~directory:"/wt00042" ~strategy:"other" ())
     && read_file duck_path = before);
  check "corrupt worktree: create replace refuses, zero writes"
    (is_error
       (Sqlite_store.worktree_create store ~project_id:"prj00001"
          ~directory:"/wt00042" ~strategy:"other" ~replace:true ())
     && read_file duck_path = before);
  check "corrupt worktree: create new refuses, zero writes"
    (is_error
       (Sqlite_store.worktree_create store ~project_id:"prj00001"
          ~directory:"/wt77777" ~strategy:"newstrat" ())
     && read_file duck_path = before);

  (* ---- corrupt project segment: FK probe reports the
     corruption, not a plain FK failure; zero writes ---- *)
  let path = at "corrupt_prj.db" in
  let duck_path = corrupt_with path "pname00042" in
  let store = open_store path in
  let before = read_file duck_path in
  check "corrupt project: create reports corruption, zero writes"
    (match
       Sqlite_store.worktree_create store ~project_id:"prj00042"
         ~directory:"/wt66666" ~strategy:"s" ()
     with
     | Error (Sqlite_store.Sqlite_error msg) ->
         msg
         <> "FOREIGN KEY constraint failed: worktree.project_id \
             -> project"
         && read_file duck_path = before
     | _ -> false);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let store = open_store (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"prj115" ~worktree:dir ());
  check "sqlite worktree create/list/find/remove unchanged"
    (Sqlite_store.worktree_create store ~project_id:"prj115"
       ~directory:"/wt115a" ~strategy:"owned" ()
     = Ok true
     && Sqlite_store.worktree_create store ~project_id:"prj115"
          ~directory:"/wt115a" ~strategy:"other" ()
        = Ok false
     && Sqlite_store.worktree_find store ~project_id:"prj115"
          ~directory:"/wt115a"
        = Ok
            (Some
               { Sqlite_store.directory = "/wt115a";
                 strategy = Some "owned" })
     && (match Sqlite_store.worktree_list store ~project_id:"prj115" with
         | Ok [ _ ] -> true
         | _ -> false)
     && Sqlite_store.worktree_remove store ~project_id:"prj115"
          ~directory:"/wt115a"
        = Ok true
     && Sqlite_store.worktree_remove store ~project_id:"prj115"
          ~directory:"/wt115a"
        = Ok false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

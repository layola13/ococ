(* Phase 113: project caller rewiring to the classified
   twins.

   Phase 99 added classified twins for the project writes
   and pinned the plain forms swallowing: insert_ignore /
   upsert / ensure probe through the swallowing
   [project_get], so a corrupt project segment reads as
   "no such project" and an existing id is blind-inserted
   as a duplicate (resetting time_created/time_active).
   The real callers still used the plain forms:
   [Project_store] (ensure / ensure_global / ensure_owner /
   insert_ignore_full blind-duplicate, get / all_id_worktree
   silently miss/[]), [Sqlite_store.upsert_project /
   get_project / exists] (same blind duplicate / silent
   miss), and [Project_store.remove] -- the worst shape:
   it lists sessions through the swallowing
   [session_v2_all] and children through swallowing
   permission/project_directory/worktree lists, deletes
   the project row, and [ignore]s every child delete
   error, so a corrupt session/permission segment reads
   as "no children" and the project is deleted leaving
   orphan sessions/permissions behind; a corrupt project
   segment is only discovered after the sessions are
   already removed (partial cascade).  This phase rewires
   every project duck call in those callers to the
   classified twins and preflights every table the remove
   cascade touches before mutating anything.  Shapes and
   messages are kept; failures log to stderr.  Sqlite path
   unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase113.exe
     _build/default/test/test_duck_phase113.exe *)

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

(* 200 projects (name pname%05d), [children] sessions and
   permission rows under prj00001, one project_directory /
   worktree / env_secret row under prj00001 *)
let seed_duck store_path ~children =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.project_upsert db
         ~id:(Printf.sprintf "prj%05d" i)
         ~worktree:(Printf.sprintf "/wt%05d" i) ~vcs:None
         ~name:(Some (Printf.sprintf "pname%05d" i)) ~now_ms:1L)
  done;
  die (Duck_domain.session_v2_init db);
  for i = 1 to children do
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
          | 1 -> Duck_db.Text "prj00001"
          | 6 -> Duck_db.Text (Printf.sprintf "sesslug%05d" i)
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  die (Duck_domain.permission_init db);
  for i = 1 to children do
    die
      (Duck_domain.permission_insert_ignore db
         { Duck_domain.p_id = Printf.sprintf "perm%05d" i;
           p_project_id = "prj00001";
           p_action = Printf.sprintf "permact%05d" i;
           p_resource = "/res"; p_created = 1L; p_updated = 1L })
  done;
  die (Duck_domain.project_directory_init db);
  die
    (Duck_domain.project_directory_upsert db
       { Duck_domain.pd_project_id = "prj00001";
         pd_directory = "/wt00001"; pd_type = None;
         pd_strategy = None; pd_created = 1L });
  die (Duck_domain.worktree_init db);
  die
    (Duck_domain.worktree_create db ~project_id:"prj00001"
       ~directory:"/wt00001" ~strategy:None ~replace:false
       ~now_ms:1L
     |> Result.map ignore);
  die (Duck_domain.env_secret_init db);
  die
    (Duck_domain.env_secret_put db
       { Duck_domain.es_id = "sec00001"; es_name = "SYNTHETIC";
         es_scope = "project"; es_scope_key = "prj00001";
         es_project_id = Some "prj00001";
         es_value = "synthetic-value-113"; es_created = 1L;
         es_updated = 1L });
  die (Duck_db.create_index db "project" "id");
  die (Duck_db.create_index db "permission" "project_id");
  die (Duck_db.create_index db "session_v2" "id");
  die (Duck_db.create_index db "session_v2" "project_id");
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path ~children marker =
  let duck_path = seed_duck store_path ~children in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path

let () =
  let dir = temp_dir "duck_phase113" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and semantics unchanged ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path ~children:3);
  let store = open_store path in
  check "clean all_id_worktree 200"
    (let rows = Project_store.all_id_worktree store in
     List.length rows = 200 && List.hd rows = ("prj00001", "/wt00001"));
  check "clean get / commands"
    (match Project_store.get store "prj00042" with
     | Some r ->
         r.Duck_domain.pr_worktree = "/wt00042"
         && r.pr_name = Some "pname00042"
         && Project_store.commands store "prj00042" = None
     | None -> false);
  check "clean get_project / exists"
    (match Sqlite_store.get_project store "prj00042" with
     | Ok (Some p) ->
         p.Sqlite_store.project_id = "prj00042"
         && p.worktree = "/wt00042" && p.name = Some "pname00042"
         && Sqlite_store.exists store "project" "prj00042" = Ok true
         && Sqlite_store.exists store "project" "prjmissing" = Ok false
     | _ -> false);
  check "clean ensure existing ignored, new inserts"
    (Project_store.ensure_result store ~id:"prj00042"
       ~worktree:"/elsewhere"
     = Ok ()
     && (match Project_store.get store "prj00042" with
         | Some r -> r.Duck_domain.pr_worktree = "/wt00042"
         | None -> false)
     && Project_store.ensure_result store ~id:"prjnew01"
          ~worktree:"/wtnew"
        = Ok ()
     && Project_store.get store "prjnew01" <> None);
  check "clean ensure_global/owner/full existing ignored, new inserts"
    (Project_store.ensure_global store ~id:"prj00042"
       ~worktree:"/elsewhere" ~now:2
     = Ok ()
     && Project_store.ensure_owner store ~id:"prj00042"
          ~worktree:"/elsewhere" ~vcs:None ~time_active:"2"
        = Ok ()
     && Project_store.insert_ignore_full store ~id:(Some "prj00042")
          ~worktree:(Some "/elsewhere") ~vcs:None ~name:None
          ~icon_url:None ~icon_url_override:None ~icon_color:None
          ~time_created:None ~time_updated:None
          ~time_initialized:None ~time_active:None ~sandboxes:None
          ~commands:None
        = Ok ()
     && (match Project_store.get store "prj00042" with
         | Some r -> r.Duck_domain.pr_worktree = "/wt00042"
         | None -> false)
     && Project_store.ensure_global store ~id:"prjnew02"
          ~worktree:"/wtnew2" ~now:2
        = Ok ()
     && Project_store.get store "prjnew02" <> None);
  check "clean upsert_project updates vcs, keeps worktree/name"
    (Sqlite_store.upsert_project store ~id:"prj00042"
       ~worktree:"/elsewhere" ~vcs:"git" ~name:"renamed" ()
     = Ok ()
     && match Sqlite_store.get_project store "prj00042" with
        | Ok (Some p) ->
            p.Sqlite_store.worktree = "/wt00042" && p.vcs = Some "git"
            && p.name = Some "pname00042"
        | _ -> false);
  Project_store.remove store "prj00001";
  check "clean remove cascades project/sessions/children"
    (let duck = die (Duck_db.load (path ^ ".duck")) in
     Project_store.get store "prj00001" = None
     && Sqlite_store.exists store "session_v2" "ses00001" = Ok false
     && Duck_domain.permission_list duck "prj00001" = []
     && Duck_domain.project_directory_all duck = []
     && Duck_domain.worktree_all duck = []
     && Duck_domain.env_secret_all duck = []);

  (* ---- corrupt project segment: read shapes kept, every
     write refuses without writing (no blind duplicate) ---- *)
  let path = at "corrupt.db" in
  let duck_path = corrupt_with path ~children:3 "pname00042" in
  let store = open_store path in
  check "corrupt project: get/all/get_project/exists shapes kept"
    (Project_store.get store "prj00042" = None
     && Project_store.all_id_worktree store = []
     && Sqlite_store.get_project store "prj00042" = Ok None
     && Sqlite_store.exists store "project" "prj00042" = Ok false);
  let unchanged label f =
    let before = read_file duck_path in
    let refused = f () in
    check label (refused && read_file duck_path = before)
  in
  unchanged "corrupt project: ensure_result existing refuses, no write"
    (fun () ->
      match
        Project_store.ensure_result store ~id:"prj00042"
          ~worktree:"/elsewhere"
      with
      | Error _ -> true
      | Ok () -> false);
  unchanged "corrupt project: ensure existing writes nothing" (fun () ->
      Project_store.ensure store ~id:"prj00042" ~worktree:"/elsewhere";
      true);
  unchanged "corrupt project: ensure_global existing refuses, no write"
    (fun () ->
      match
        Project_store.ensure_global store ~id:"prj00042"
          ~worktree:"/elsewhere" ~now:2
      with
      | Error _ -> true
      | Ok () -> false);
  unchanged "corrupt project: ensure_owner existing refuses, no write"
    (fun () ->
      match
        Project_store.ensure_owner store ~id:"prj00042"
          ~worktree:"/elsewhere" ~vcs:None ~time_active:"2"
      with
      | Error _ -> true
      | Ok () -> false);
  unchanged "corrupt project: insert_ignore_full existing refuses"
    (fun () ->
      match
        Project_store.insert_ignore_full store ~id:(Some "prj00042")
          ~worktree:(Some "/elsewhere") ~vcs:None ~name:None
          ~icon_url:None ~icon_url_override:None ~icon_color:None
          ~time_created:None ~time_updated:None
          ~time_initialized:None ~time_active:None ~sandboxes:None
          ~commands:None
      with
      | Error _ -> true
      | Ok () -> false);
  unchanged "corrupt project: upsert_project existing refuses, no write"
    (fun () ->
      match
        Sqlite_store.upsert_project store ~id:"prj00042"
          ~worktree:"/elsewhere" ~vcs:"git" ()
      with
      | Error _ -> true
      | Ok () -> false);
  unchanged "corrupt project: remove refuses before any cascade"
    (fun () ->
      Project_store.remove store "prj00001";
      true);

  (* ---- corrupt child segment: remove must not delete the
     project and orphan the children ---- *)
  let path = at "corrupt_perm.db" in
  let duck_path = corrupt_with path ~children:200 "permact00042" in
  let store = open_store path in
  let before = read_file duck_path in
  Project_store.remove store "prj00001";
  check "corrupt permission: remove writes nothing (no orphans)"
    (read_file duck_path = before);

  let path = at "corrupt_ses.db" in
  let duck_path = corrupt_with path ~children:200 "sesslug00042" in
  let store = open_store path in
  let before = read_file duck_path in
  Project_store.remove store "prj00001";
  check "corrupt session_v2: remove writes nothing (no orphans)"
    (read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  check "sqlite upsert/get/exists/ensure/remove semantics"
    (Sqlite_store.upsert_project store ~id:"prj113" ~worktree:dir ()
     = Ok ()
     && Project_store.ensure_result store ~id:"prj113"
          ~worktree:"/elsewhere"
        = Ok ()
     && (match Sqlite_store.get_project store "prj113" with
         | Ok (Some p) -> p.Sqlite_store.worktree = dir
         | _ -> false)
     && Sqlite_store.exists store "project" "prj113" = Ok true
     && (Project_store.remove store "prj113";
         Sqlite_store.exists store "project" "prj113" = Ok false));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

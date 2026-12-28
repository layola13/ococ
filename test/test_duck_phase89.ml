(* Phase 89: structure/identity domain-getter classified
   errors.

   Phase 88 classified the core domain getters
   (session_message / session_v2 / project / account /
   control_account).  The next tier still swallowed every
   failure as missing/empty: a corrupt credential table
   answered [credential_get = None] and [credential_all =
   []], exactly like no such credential -- the shape that
   invites a caller to re-login and overwrite.  Same for
   workspace / project_directory / worktree / space /
   env_secret.

   This phase adds [_classified] twins for workspace
   (all/get), project_directory (all/list/get), worktree
   (all/list/find), space (all/get/meta_rows/data_rows),
   credential (all/get/list_integration) and env_secret
   (all/get_key), on the phase-88 classified
   keyed_first/keyed_list cores plus a classified p15_all
   core (kind at the raise site, historical message
   verbatim; the option/list forms keep their exact
   historical behaviour, swallowing included).  Missing
   rows stay [Ok None] / [Ok []].

   Synthetic data only (fake credential/env values),
   isolated temp dir.

     dune build -j 2 test/test_duck_phase89.exe
     _build/default/test/test_duck_phase89.exe *)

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

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let die = function Ok x -> x | Error e -> failwith e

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

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.workspace_init db);
  die (Duck_domain.project_directory_init db);
  die (Duck_domain.worktree_init db);
  die (Duck_domain.space_init db);
  die (Duck_domain.credential_init db);
  die (Duck_domain.env_secret_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.workspace_upsert db
         { Duck_domain.ws_id = Printf.sprintf "wks%05d" i;
           ws_provider = Printf.sprintf "wsprov%05d" i;
           ws_binding = Some "bind";
           ws_created_at = Int64.of_int i;
           ws_last_used_at = Int64.of_int i });
    die
      (Duck_domain.project_directory_upsert db
         { Duck_domain.pd_project_id = "prj00001";
           pd_directory = Printf.sprintf "/pd/dir%05d" i;
           pd_type = None;
           pd_strategy = None;
           pd_created = Int64.of_int i });
    ignore
      (die
         (Duck_domain.worktree_create db ~project_id:"prj00001"
            ~directory:(Printf.sprintf "/wt/dir%05d" i)
            ~strategy:None ~replace:false
            ~now_ms:(Int64.of_int i)));
    die
      (Duck_domain.space_upsert db
         { Duck_domain.sp_space = "spcA";
           sp_key = Printf.sprintf "key%05d" i;
           sp_value = Some (Printf.sprintf "spval%05d" i);
           sp_revision = Int64.of_int i });
    die
      (Duck_domain.credential_put db
         { Duck_domain.cr_id = Printf.sprintf "cred%05d" i;
           cr_integration_id = Some "integ00001";
           cr_label = "synthetic";
           cr_value = Printf.sprintf "credval%05d" i;
           cr_connector_id = None;
           cr_method_id = None;
           cr_active = Some 1L;
           cr_created = Int64.of_int i;
           cr_updated = Int64.of_int i });
    die
      (Duck_domain.env_secret_put db
         { Duck_domain.es_id = Printf.sprintf "env%05d" i;
           es_name = Printf.sprintf "NAME%05d" i;
           es_scope = "global";
           es_scope_key = "scope00001";
           es_project_id = None;
           es_value = Printf.sprintf "envval%05d" i;
           es_created = Int64.of_int i;
           es_updated = Int64.of_int i })
  done;
  for i = 1 to 3 do
    die
      (Duck_domain.space_upsert db
         { Duck_domain.sp_space = "";
           sp_key = Printf.sprintf "meta%d" i;
           sp_value = Some (Printf.sprintf "metaval%d" i);
           sp_revision = Int64.of_int i })
  done;
  die (Duck_db.create_index db "workspace" "id");
  die (Duck_db.create_index db "project_directory" "project_id");
  die (Duck_db.create_index db "worktree" "project_id");
  die (Duck_db.create_index db "space" "key");
  die (Duck_db.create_index db "space" "space");
  die (Duck_db.create_index db "credential" "id");
  die (Duck_db.create_index db "credential" "integration_id");
  die (Duck_db.create_index db "env_secret" "scope_key");
  die (Duck_db.save db path)


let () =
  let dir = temp_dir "duck_phase89" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "workspace_get_classified hit = workspace_get"
    (match Duck_domain.workspace_get_classified db "wks00042" with
     | Ok (Some r) ->
         r.Duck_domain.ws_provider = "wsprov00042"
         && Duck_domain.workspace_get db "wks00042" = Some r
     | _ -> false);
  check "workspace_get_classified missing is Ok None"
    (Duck_domain.workspace_get_classified db "missing" = Ok None);
  check "workspace_all_classified = workspace_all (200)"
    (match Duck_domain.workspace_all_classified db with
     | Ok rows ->
         rows = Duck_domain.workspace_all db && List.length rows = 200
     | Error _ -> false);
  check "project_directory get/all/list_classified = plain"
    (match
       ( Duck_domain.project_directory_get_classified db "prj00001"
           "/pd/dir00042",
         Duck_domain.project_directory_all_classified db,
         Duck_domain.project_directory_list_classified db "prj00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         Duck_domain.project_directory_get db "prj00001" "/pd/dir00042"
         = Some r
         && all = Duck_domain.project_directory_all db
         && list = Duck_domain.project_directory_list db "prj00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.pd_directory = "/pd/dir00200"
     | _ -> false);
  check "project_directory_list_classified empty is Ok []"
    (Duck_domain.project_directory_list_classified db "missing" = Ok []);
  check "worktree find/all/list_classified = plain"
    (match
       ( Duck_domain.worktree_find_classified db "prj00001"
           "/wt/dir00042",
         Duck_domain.worktree_all_classified db,
         Duck_domain.worktree_list_classified db "prj00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         Duck_domain.worktree_find db "prj00001" "/wt/dir00042" = Some r
         && all = Duck_domain.worktree_all db
         && list = Duck_domain.worktree_list db "prj00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.wt_directory = "/wt/dir00200"
     | _ -> false);
  check "space get/all/meta/data_classified = plain"
    (match
       ( Duck_domain.space_get_classified db "spcA" "key00042",
         Duck_domain.space_all_classified db,
         Duck_domain.space_meta_rows_classified db,
         Duck_domain.space_data_rows_classified db )
     with
     | Ok (Some r), Ok all, Ok meta, Ok data ->
         r.Duck_domain.sp_value = Some "spval00042"
         && Duck_domain.space_get db "spcA" "key00042" = Some r
         && all = Duck_domain.space_all db
         && meta = Duck_domain.space_meta_rows db
         && List.length meta = 3
         && data = Duck_domain.space_data_rows db
         && List.length data = 200
         && (List.hd data).Duck_domain.sp_key = "key00001"
     | _ -> false);
  check "space_get_classified missing is Ok None"
    (Duck_domain.space_get_classified db "spcA" "missing" = Ok None);
  check "credential get/all/list_integration_classified = plain"
    (match
       ( Duck_domain.credential_get_classified db "cred00042",
         Duck_domain.credential_all_classified db,
         Duck_domain.credential_list_integration_classified db
           "integ00001" )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.cr_value = "credval00042"
         && Duck_domain.credential_get db "cred00042" = Some r
         && all = Duck_domain.credential_all db
         && list = Duck_domain.credential_list_integration db "integ00001"
         && List.length list = 200
     | _ -> false);
  check "credential_get_classified missing is Ok None"
    (Duck_domain.credential_get_classified db "missing" = Ok None
    && Duck_domain.credential_list_integration_classified db "missing"
       = Ok []);
  check "env_secret get_key/all_classified = plain"
    (match
       ( Duck_domain.env_secret_get_key_classified db "scope00001"
           "NAME00042",
         Duck_domain.env_secret_all_classified db )
     with
     | Ok (Some r), Ok all ->
         r.Duck_domain.es_value = "envval00042"
         && Duck_domain.env_secret_get_key db "scope00001" "NAME00042"
            = Some r
         && all = Duck_domain.env_secret_all db
         && List.length all = 200
     | _ -> false);
  check "env_secret_get_key_classified missing is Ok None"
    (Duck_domain.env_secret_get_key_classified db "scope00001" "missing"
     = Ok None);

  (* ---- other: no such table (plain still swallows) ---- *)
  let empty = Duck_db.open_db () in
  let r = Duck_domain.workspace_get_classified empty "x" in
  check "workspace_get no table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && (match r with
        | Error e -> e.Duck_db.message = "no such table: workspace"
        | Ok _ -> false)
    && Duck_domain.workspace_get empty "x" = None);
  check "workspace/project_directory/worktree all/list no table = other"
    (kind_of (Duck_domain.workspace_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.project_directory_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.project_directory_list_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.project_directory_get_classified empty "x" "y")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.worktree_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.worktree_list_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.worktree_find_classified empty "x" "y")
       = Some Duck_db.Other_error
    && Duck_domain.workspace_all empty = []
    && Duck_domain.project_directory_list empty "x" = []
    && Duck_domain.worktree_list empty "x" = []);
  check "space all/get/meta/data no table = other (plain swallows)"
    (kind_of (Duck_domain.space_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_get_classified empty "s" "k")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_meta_rows_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_data_rows_classified empty)
       = Some Duck_db.Other_error
    && Duck_domain.space_all empty = []
    && Duck_domain.space_meta_rows empty = []
    && Duck_domain.space_data_rows empty = []);
  check "credential/env_secret all/get/list no table = other"
    (kind_of (Duck_domain.credential_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.credential_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.credential_list_integration_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.env_secret_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.env_secret_get_key_classified empty "s" "n")
       = Some Duck_db.Other_error
    && Duck_domain.credential_all empty = []
    && Duck_domain.env_secret_all empty = []);

  (* ---- corrupt: one table's segment row byte ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f (die (Duck_db.load p))
  in
  corrupt_case "wsprov00042" "corrupt_workspace" (fun db ->
      check "corrupt workspace get/all = corrupt (plain swallows)"
        (kind_of (Duck_domain.workspace_get_classified db "wks00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.workspace_all_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.workspace_get db "wks00042" = None
        && Duck_domain.workspace_all db = []));
  corrupt_case "/pd/dir00042" "corrupt_pd" (fun db ->
      check "corrupt project_directory get/all/list = corrupt"
        (kind_of
           (Duck_domain.project_directory_get_classified db "prj00001"
              "/pd/dir00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.project_directory_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.project_directory_list_classified db "prj00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.project_directory_list db "prj00001" = []));
  corrupt_case "/wt/dir00042" "corrupt_worktree" (fun db ->
      check "corrupt worktree find/all/list = corrupt"
        (kind_of
           (Duck_domain.worktree_find_classified db "prj00001"
              "/wt/dir00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.worktree_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.worktree_list_classified db "prj00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.worktree_list db "prj00001" = []));
  corrupt_case "spval00042" "corrupt_space" (fun db ->
      check "corrupt space get/all/data = corrupt (plain swallows)"
        (kind_of (Duck_domain.space_get_classified db "spcA" "key00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.space_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.space_data_rows_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.space_get db "spcA" "key00042" = None
        && Duck_domain.space_data_rows db = []));
  corrupt_case "metaval2" "corrupt_space_meta" (fun db ->
      check "corrupt space meta_rows = corrupt (plain [])"
        (kind_of (Duck_domain.space_meta_rows_classified db)
         = Some Duck_db.Corrupt_file
        && Duck_domain.space_meta_rows db = []));
  corrupt_case "credval00042" "corrupt_credential" (fun db ->
      check "corrupt credential get/all/list = corrupt"
        (kind_of (Duck_domain.credential_get_classified db "cred00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.credential_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.credential_list_integration_classified db
                "integ00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.credential_get db "cred00042" = None
        && Duck_domain.credential_all db = []));
  corrupt_case "envval00042" "corrupt_env" (fun db ->
      check "corrupt env_secret get_key/all = corrupt"
        (kind_of
           (Duck_domain.env_secret_get_key_classified db "scope00001"
              "NAME00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.env_secret_all_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.env_secret_get_key db "scope00001" "NAME00042"
           = None
        && Duck_domain.env_secret_all db = []));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base workspace/pd/worktree = io (plain swallows)"
    (kind_of (Duck_domain.workspace_get_classified db "wks00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.workspace_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.project_directory_list_classified db "prj00001")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.worktree_list_classified db "prj00001")
       = Some Duck_db.Io_error
    && Duck_domain.workspace_get db "wks00042" = None
    && Duck_domain.worktree_list db "prj00001" = []);
  check "deleted base space get/meta/data = io"
    (kind_of (Duck_domain.space_get_classified db "spcA" "key00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.space_meta_rows_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.space_data_rows_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.space_get db "spcA" "key00042" = None);
  check "deleted base credential/env_secret = io"
    (kind_of (Duck_domain.credential_get_classified db "cred00042")
     = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.credential_list_integration_classified db
            "integ00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.env_secret_get_key_classified db "scope00001"
            "NAME00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.env_secret_all_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.credential_get db "cred00042" = None
    && Duck_domain.env_secret_all db = []);

  (* ---- other: base file replaced under us ---- *)
  let p = at "replaced.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  let other = at "other.duck" in
  seed other;
  (* phase 288: an identical-copy rename now rebinds
     (phase 287/288), so the replaced-base refusal
     pin uses different content: same size, middle
     byte flipped *)
  let other_data = read_file other in
  write_file other
    (flip other_data (String.length other_data / 2));
  Unix.rename other p;
  check "replaced base credential_get = other"
    (kind_of (Duck_domain.credential_get_classified db "cred00042")
     = Some Duck_db.Other_error);

  (* ---- threads: classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun _ ->
        Thread.create
          (fun () ->
            for _ = 1 to 250 do
              (match Duck_domain.credential_get_classified db "cred00042" with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              match Duck_domain.space_get_classified db "spcA" "key00042" with
              | Ok (Some _) -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified credential_get+space_get hammer clean"
    (!errors = 0);

  Printf.printf "phase89: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

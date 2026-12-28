(* Phase 88: core domain-getter classified errors.

   Phase 87 classified the identity getters (kv / machine /
   account_state).  The core domain getters behind every
   session/project/account read still swallowed every
   failure as missing/empty/false: a corrupt or unreadable
   project table answered [project_get = None] and
   [project_all = []], exactly like no such project.

   This phase adds [_classified] twins for session_message
   (all/get/list), session_v2 (all/get/exists), project
   (all/get), account (all/get/list) and control_account
   (all/get/list), on classified keyed_first/keyed_list/
   scan_list_by cores plus a classified meta hook (kind at
   the raise site, historical message verbatim; the
   option/list/bool forms keep their exact historical
   behaviour, swallowing included).  Missing rows stay
   [Ok None] / [Ok []] / [Ok false].

   Synthetic data only (fake account tokens), isolated
   temp dir.

     dune build -j 2 test/test_duck_phase88.exe
     _build/default/test/test_duck_phase88.exe *)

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

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_message_init db);
  die (Duck_domain.account_init db);
  die (Duck_domain.control_account_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.project_upsert db
         ~id:(Printf.sprintf "prj%05d" i)
         ~worktree:(Printf.sprintf "wtbody%05d" i)
         ~vcs:None ~name:None ~now_ms:(Int64.of_int i))
  done;
  for i = 1 to 200 do
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
          | 1 -> Duck_db.Text "prj00001"
          | 9 -> Duck_db.Text (Printf.sprintf "sestitle%05d" i)
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  for i = 1 to 200 do
    die
      (Duck_domain.session_message_insert_unchecked db
         { Duck_db.sm_id = Printf.sprintf "msg%05d" i;
           sm_session_id = "ses00001";
           sm_type = "user";
           sm_seq = i;
           sm_created = Int64.of_int i;
           sm_updated = Int64.of_int i;
           sm_data = Printf.sprintf "msgbody%05d" i })
  done;
  for i = 1 to 200 do
    die
      (Duck_domain.account_insert db
         { Duck_domain.ac_id = Printf.sprintf "acct%05d" i;
           ac_email = Printf.sprintf "acct%05d@example.invalid" i;
           ac_url = "https://example.invalid";
           ac_access_token = Printf.sprintf "synthetic-access%05d" i;
           ac_refresh_token = "synthetic-refresh";
           ac_token_expiry = None;
           ac_created = Int64.of_int i;
           ac_updated = Int64.of_int i });
    die
      (Duck_domain.control_account_insert db
         { Duck_domain.ca_email =
             Printf.sprintf "ctrl%05d@example.invalid" i;
           ca_url = "https://example.invalid";
           ca_access_token = Printf.sprintf "synthetic-ctrl%05d" i;
           ca_refresh_token = "synthetic-refresh";
           ca_token_expiry = None;
           ca_active = 0L;
           ca_created = Int64.of_int i;
           ca_updated = Int64.of_int i })
  done;
  die (Duck_db.create_index db "project" "id");
  die (Duck_db.create_index db "session_v2" "id");
  die (Duck_db.create_index db "session_message" "id");
  die (Duck_db.create_index db "session_message" "session_id");
  die (Duck_db.create_index db "account" "id");
  die (Duck_db.create_index db "control_account" "email");
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase88" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "project_get_classified hit = project_get"
    (match Duck_domain.project_get_classified db "prj00042" with
     | Ok (Some r) ->
         r.Duck_domain.pr_worktree = "wtbody00042"
         && Duck_domain.project_get db "prj00042" = Some r
     | _ -> false);
  check "project_get_classified missing is Ok None"
    (Duck_domain.project_get_classified db "missing" = Ok None);
  check "project_all_classified = project_all (200)"
    (match Duck_domain.project_all_classified db with
     | Ok rows -> rows = Duck_domain.project_all db && List.length rows = 200
     | Error _ -> false);
  check "session_v2_get_classified hit = session_v2_get"
    (match Duck_domain.session_v2_get_classified db "ses00042" with
     | Ok (Some cells) ->
         cells = Option.get (Duck_domain.session_v2_get db "ses00042")
     | _ -> false);
  check "session_v2_exists_classified true/false"
    (Duck_domain.session_v2_exists_classified db "ses00042" = Ok true
    && Duck_domain.session_v2_exists_classified db "missing" = Ok false
    && Duck_domain.session_v2_exists db "ses00042");
  check "session_v2_all_classified = session_v2_all (200)"
    (match Duck_domain.session_v2_all_classified db with
     | Ok rows ->
         rows = Duck_domain.session_v2_all db && List.length rows = 200
     | Error _ -> false);
  check "session_message_get_classified hit = session_message_get"
    (match Duck_domain.session_message_get_classified db "msg00042" with
     | Ok (Some r) ->
         r.Duck_db.sm_data = "msgbody00042"
         && Duck_domain.session_message_get db "msg00042" = Some r
     | _ -> false);
  check "session_message_get_classified missing is Ok None"
    (Duck_domain.session_message_get_classified db "missing" = Ok None);
  check "session_message_all_classified = all (200)"
    (match Duck_domain.session_message_all_classified db with
     | Ok rows ->
         rows = Duck_domain.session_message_all db
         && List.length rows = 200
     | Error _ -> false);
  check "session_message_list_classified = list (200, seq order)"
    (match
       Duck_domain.session_message_list_classified db "ses00001" ()
     with
     | Ok rows ->
         rows = Duck_domain.session_message_list db "ses00001" ()
         && List.length rows = 200
         && (List.hd rows).Duck_db.sm_seq = 1
     | Error _ -> false);
  check "session_message_list_classified empty session is Ok []"
    (Duck_domain.session_message_list_classified db "ses99999" () = Ok []);
  check "account_get_classified hit = account_get"
    (match Duck_domain.account_get_classified db "acct00042" with
     | Ok (Some r) -> Duck_domain.account_get db "acct00042" = Some r
     | _ -> false);
  check "account_all/list_classified = all/list (200)"
    (match
       ( Duck_domain.account_all_classified db,
         Duck_domain.account_list_classified db )
     with
     | Ok all, Ok list ->
         all = Duck_domain.account_all db
         && list = Duck_domain.account_list db
         && List.length list = 200
     | _ -> false);
  check "control_account_get_classified hit = get"
    (match
       Duck_domain.control_account_get_classified db
         "ctrl00042@example.invalid" "https://example.invalid"
     with
     | Ok (Some r) ->
         Duck_domain.control_account_get db "ctrl00042@example.invalid"
           "https://example.invalid"
         = Some r
     | _ -> false);
  check "control_account_all/list_classified = all/list (200)"
    (match
       ( Duck_domain.control_account_all_classified db,
         Duck_domain.control_account_list_classified db )
     with
     | Ok all, Ok list ->
         all = Duck_domain.control_account_all db
         && list = Duck_domain.control_account_list db
         && List.length list = 200
     | _ -> false);

  (* ---- other: no such table (plain still swallows) ---- *)
  let empty = Duck_db.open_db () in
  let r = Duck_domain.project_get_classified empty "x" in
  check "project_get no table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && (match r with
        | Error e -> e.Duck_db.message = "no such table: project"
        | Ok _ -> false)
    && Duck_domain.project_get empty "x" = None);
  check "project_all/session_v2_all no table = other (plain [])"
    (kind_of (Duck_domain.project_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_v2_all_classified empty)
       = Some Duck_db.Other_error
    && Duck_domain.project_all empty = []
    && Duck_domain.session_v2_all empty = []);
  check "session_v2_get/exists no table = other (plain None/false)"
    (kind_of (Duck_domain.session_v2_get_classified empty "x")
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_v2_exists_classified empty "x")
       = Some Duck_db.Other_error
    && Duck_domain.session_v2_get empty "x" = None
    && not (Duck_domain.session_v2_exists empty "x"));
  check "session_message all/get/list no table = other"
    (kind_of (Duck_domain.session_message_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_message_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_message_list_classified empty "x" ())
       = Some Duck_db.Other_error
    && Duck_domain.session_message_all empty = []
    && Duck_domain.session_message_list empty "x" () = []);
  check "account/control all/get/list no table = other"
    (kind_of (Duck_domain.account_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_list_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.control_account_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.control_account_get_classified empty "e" "u")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.control_account_list_classified empty)
       = Some Duck_db.Other_error
    && Duck_domain.account_list empty = []
    && Duck_domain.control_account_list empty = []);

  (* ---- corrupt: one table's segment row byte ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f (die (Duck_db.load p))
  in
  corrupt_case "wtbody00042" "corrupt_project" (fun db ->
      check "corrupt project_get = corrupt (plain still None)"
        (kind_of (Duck_domain.project_get_classified db "prj00042")
         = Some Duck_db.Corrupt_file
        && Duck_domain.project_get db "prj00042" = None);
      check "corrupt project_all = corrupt (plain still [])"
        (kind_of (Duck_domain.project_all_classified db)
         = Some Duck_db.Corrupt_file
        && Duck_domain.project_all db = []));
  corrupt_case "sestitle00042" "corrupt_session" (fun db ->
      check "corrupt session_v2_get = corrupt (plain still None)"
        (kind_of (Duck_domain.session_v2_get_classified db "ses00042")
         = Some Duck_db.Corrupt_file
        && Duck_domain.session_v2_get db "ses00042" = None);
      check "corrupt session_v2_all = corrupt (plain still [])"
        (kind_of (Duck_domain.session_v2_all_classified db)
         = Some Duck_db.Corrupt_file
        && Duck_domain.session_v2_all db = []);
      (* covering meta does not read row bytes: exists
         stays Ok true (phase-29 visibility) *)
      check "row-corrupt session_v2_exists meta still Ok true"
        (Duck_domain.session_v2_exists_classified db "ses00042"
         = Ok true));
  corrupt_case "msgbody00042" "corrupt_message" (fun db ->
      check "corrupt session_message_get = corrupt (plain None)"
        (kind_of (Duck_domain.session_message_get_classified db "msg00042")
         = Some Duck_db.Corrupt_file
        && Duck_domain.session_message_get db "msg00042" = None);
      check "corrupt session_message_get repeats (no empty cache)"
        (kind_of (Duck_domain.session_message_get_classified db "msg00042")
         = Some Duck_db.Corrupt_file);
      check "corrupt session_message all/list = corrupt"
        (kind_of (Duck_domain.session_message_all_classified db)
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_message_list_classified db "ses00001" ())
           = Some Duck_db.Corrupt_file
        && Duck_domain.session_message_list db "ses00001" () = []));
  corrupt_case "synthetic-access00042" "corrupt_account" (fun db ->
      check "corrupt account get/all/list = corrupt (plain swallows)"
        (kind_of (Duck_domain.account_get_classified db "acct00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.account_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.account_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.account_get db "acct00042" = None
        && Duck_domain.account_list db = []));
  corrupt_case "synthetic-ctrl00042" "corrupt_control" (fun db ->
      check "corrupt control_account get/all/list = corrupt"
        (kind_of
           (Duck_domain.control_account_get_classified db
              "ctrl00042@example.invalid" "https://example.invalid")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.control_account_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.control_account_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.control_account_list db = []));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base project get/all = io (plain swallows)"
    (kind_of (Duck_domain.project_get_classified db "prj00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.project_all_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.project_get db "prj00042" = None
    && Duck_domain.project_all db = []);
  check "deleted base session_v2 get/all/exists = io"
    (kind_of (Duck_domain.session_v2_get_classified db "ses00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_v2_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_v2_exists_classified db "ses00042")
       = Some Duck_db.Io_error
    && not (Duck_domain.session_v2_exists db "ses00042"));
  check "deleted base session_message get/all/list = io"
    (kind_of (Duck_domain.session_message_get_classified db "msg00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_message_all_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_message_list_classified db "ses00001" ())
       = Some Duck_db.Io_error
    && Duck_domain.session_message_get db "msg00042" = None);
  check "deleted base account/control get/list = io"
    (kind_of (Duck_domain.account_get_classified db "acct00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.account_list_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.control_account_get_classified db
            "ctrl00042@example.invalid" "https://example.invalid")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.control_account_list_classified db)
       = Some Duck_db.Io_error);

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
  check "replaced base project_get = other"
    (kind_of (Duck_domain.project_get_classified db "prj00042")
     = Some Duck_db.Other_error);

  (* ---- threads: classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun _ ->
        Thread.create
          (fun () ->
            for _ = 1 to 250 do
              (match Duck_domain.project_get_classified db "prj00042" with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              match
                Duck_domain.session_v2_exists_classified db "ses00042"
              with
              | Ok true -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified project_get+exists hammer clean"
    (!errors = 0);

  Printf.printf "phase88: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

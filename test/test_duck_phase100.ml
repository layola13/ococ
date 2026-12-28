(* Phase 100: workspace / project_directory / worktree /
   space domain-write classified errors.

   Nine plain writes probe through a swallowing getter and
   act on the empty answer: on a corrupt segment
   [workspace_upsert], [project_directory_upsert],
   [project_directory_insert_ignore], [worktree_create],
   [space_upsert], [space_insert_ignore], [space_set_value]
   and each row of [space_upsert_batch] blind-insert a
   duplicate PK row (200 -> 201 ..., space 203 -> 208);
   [workspace_touch] answers [Ok false] for an existing row
   on a corrupt segment, a missing table and a deleted base
   alike.  On a deleted base the FK-less workspace/space
   writes still blind-insert; project_directory/worktree
   are only stopped by the FK parent read, as a bare
   string.  The three deletes and [space_purge_tombstones]
   answer corrupt / io refusals as indistinguishable bare
   strings.

   This phase adds [_classified] twins for all thirteen
   writes.  Kind at the raise site, historical message
   verbatim.  Plain forms keep their exact historical
   behaviour, swallowing included -- the twins are the safe
   shape: they refuse on a failed internal read and write
   nothing.  This test pins both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase100.exe
     _build/default/test/test_duck_phase100.exe *)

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

let msg_of = function
  | Error (e : Duck_db.classified_error) -> Some e.message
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

let ws i =
  { Duck_domain.ws_id = Printf.sprintf "ws%05d" i; ws_provider = "prov";
    ws_binding = Some (Printf.sprintf "wsbind%05d" i);
    ws_created_at = Int64.of_int i; ws_last_used_at = Int64.of_int i }

let pd i =
  { Duck_domain.pd_project_id = "prj00001";
    pd_directory = Printf.sprintf "/pd%05d" i;
    pd_type = Some (Printf.sprintf "pdtype%05d" i);
    pd_strategy = Some "s"; pd_created = Int64.of_int i }

let sp i =
  { Duck_domain.sp_space = "spc"; sp_key = Printf.sprintf "spkey%05d" i;
    sp_value = Some (Printf.sprintf "spval%05d" i);
    sp_revision = Int64.of_int i }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.workspace_init db);
  die (Duck_domain.project_directory_init db);
  die (Duck_domain.worktree_init db);
  die (Duck_domain.space_init db);
  die (Duck_domain.project_ensure db ~id:"prj00001" ~worktree:"/wt" ~now_ms:1L);
  for i = 1 to 200 do die (Duck_domain.workspace_upsert db (ws i)) done;
  for i = 1 to 200 do die (Duck_domain.project_directory_upsert db (pd i)) done;
  for i = 1 to 200 do
    die
      (Result.map (fun _ -> ())
         (Duck_domain.worktree_create db ~project_id:"prj00001"
            ~directory:(Printf.sprintf "/wt%05d" i)
            ~strategy:(Some (Printf.sprintf "wtstrat%05d" i))
            ~replace:false ~now_ms:(Int64.of_int i)))
  done;
  for i = 1 to 200 do die (Duck_domain.space_upsert db (sp i)) done;
  for i = 1 to 3 do
    die
      (Duck_domain.space_upsert db
         { Duck_domain.sp_space = "spc"; sp_key = Printf.sprintf "tomb%d" i;
           sp_value = None; sp_revision = Int64.of_int i })
  done;
  die (Duck_db.save db path)

let find_index pred l =
  let rec go i = function
    | [] -> None
    | x :: xs -> if pred x then Some i else go (i + 1) xs
  in
  go 0 l

let () =
  let dir = temp_dir "duck_phase100" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in
  let ws_rows db = Duck_db.table_row_count db "workspace" in
  let pd_rows db = Duck_db.table_row_count db "project_directory" in
  let wt_rows db = Duck_db.table_row_count db "worktree" in
  let sp_rows db = Duck_db.table_row_count db "space" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  let pos_before =
    find_index (fun r -> r.Duck_domain.ws_id = "ws00042")
      (Duck_domain.workspace_all db)
  in
  check "workspace upsert/touch/delete_classified success"
    (Duck_domain.workspace_upsert_classified db (ws 201) = Ok ()
    && ws_rows db = 201
    && Duck_domain.workspace_upsert_classified db
         { (ws 42) with ws_provider = "p2"; ws_binding = Some "b2";
           ws_created_at = 9999L; ws_last_used_at = 9999L }
       = Ok ()
    && ws_rows db = 201
    && (match Duck_domain.workspace_get db "ws00042" with
        | Some r ->
            r.ws_provider = "p2" && r.ws_binding = Some "b2"
            && r.ws_created_at = 42L && r.ws_last_used_at = 9999L
        | None -> false)
    && find_index (fun r -> r.Duck_domain.ws_id = "ws00042")
         (Duck_domain.workspace_all db)
       = pos_before
    && Duck_domain.workspace_touch_classified db "ws00042" 7777L = Ok true
    && (match Duck_domain.workspace_get db "ws00042" with
        | Some r -> r.ws_last_used_at = 7777L && r.ws_created_at = 42L
        | None -> false)
    && Duck_domain.workspace_touch_classified db "ws99999" 7777L = Ok false
    && Duck_domain.workspace_delete_classified db "ws00201" = Ok true
    && Duck_domain.workspace_delete_classified db "ws00201" = Ok false
    && ws_rows db = 200);
  let db = load_clean () in
  check "project_directory upsert/ii/delete_classified success"
    (Duck_domain.project_directory_upsert_classified db (pd 201) = Ok ()
    && pd_rows db = 201
    && Duck_domain.project_directory_upsert_classified db
         { (pd 42) with pd_type = Some "t2"; pd_strategy = Some "s2";
           pd_created = 9999L }
       = Ok ()
    && pd_rows db = 201
    && (match Duck_domain.project_directory_get db "prj00001" "/pd00042" with
        | Some r ->
            r.pd_type = Some "t2" && r.pd_strategy = Some "s2"
            && r.pd_created = 42L
        | None -> false)
    && Duck_domain.project_directory_insert_ignore_classified db
         { (pd 42) with pd_type = Some "t3" }
       = Ok ()
    && pd_rows db = 201
    && (match Duck_domain.project_directory_get db "prj00001" "/pd00042" with
        | Some r -> r.pd_type = Some "t2"
        | None -> false)
    && Duck_domain.project_directory_delete_classified db "prj00001"
         "/pd00201"
       = Ok true
    && Duck_domain.project_directory_delete_classified db "prj00001"
         "/pd00201"
       = Ok false
    && pd_rows db = 200);
  let db = load_clean () in
  let wt_create directory strategy replace =
    Duck_domain.worktree_create_classified db ~project_id:"prj00001"
      ~directory ~strategy ~replace ~now_ms:9999L
  in
  check "worktree create/delete_classified success"
    (wt_create "/wt00042" (Some "new") false = Ok false
    && wt_create "/wt00201" None false = Ok true
    && wt_rows db = 201
    && wt_create "/wt00201" (Some "x") false = Ok true
    && wt_create "/wt00201" (Some "y") false = Ok false
    && wt_create "/wt00201" None false = Ok false
    && (match Duck_domain.worktree_find db "prj00001" "/wt00201" with
        | Some r -> r.wt_strategy = Some "x" && r.wt_created = 9999L
        | None -> false)
    && wt_create "/wt00201" None true = Ok true
    && (match Duck_domain.worktree_find db "prj00001" "/wt00201" with
        | Some r -> r.wt_strategy = None
        | None -> false)
    && Duck_domain.worktree_delete_classified db "prj00001" "/wt00201"
       = Ok true
    && Duck_domain.worktree_delete_classified db "prj00001" "/wt00201"
       = Ok false
    && wt_rows db = 200);
  let db = load_clean () in
  check "space upsert/ii/set_value/batch_classified success"
    (Duck_domain.space_upsert_classified db (sp 201) = Ok ()
    && sp_rows db = 204
    && Duck_domain.space_upsert_classified db
         { (sp 42) with sp_value = Some "v2"; sp_revision = 4242L }
       = Ok ()
    && sp_rows db = 204
    && Duck_domain.space_insert_ignore_classified db
         { (sp 42) with sp_value = Some "v3" }
       = Ok ()
    && (match Duck_domain.space_get db "spc" "spkey00042" with
        | Some r -> r.sp_value = Some "v2" && r.sp_revision = 4242L
        | None -> false)
    && Duck_domain.space_set_value_classified db ~space:"spc"
         ~key:"spkey00042" ~value:(Some "v4")
       = Ok ()
    && (match Duck_domain.space_get db "spc" "spkey00042" with
        | Some r -> r.sp_value = Some "v4" && r.sp_revision = 4242L
        | None -> false)
    && Duck_domain.space_upsert_batch_classified db
         [ { (sp 202) with sp_value = Some "a" };
           { (sp 202) with sp_value = Some "b"; sp_revision = 999L };
           { (sp 43) with sp_value = Some "v43" } ]
       = Ok ()
    && sp_rows db = 205
    && (match Duck_domain.space_get db "spc" "spkey00202" with
        | Some r -> r.sp_value = Some "b" && r.sp_revision = 999L
        | None -> false));
  let db = load_clean () in
  check "space purge_classified success (floor meta, repeat)"
    (Duck_domain.space_purge_tombstones_classified db ~space:"spc"
       ~highest:2L
     = Ok 2
    && sp_rows db = 202
    && (match Duck_domain.space_get db "" "floor:spc" with
        | Some r -> r.sp_value = Some "2" && r.sp_revision = 0L
        | None -> false)
    && Duck_domain.space_get db "spc" "tomb3" <> None
    && Duck_domain.space_purge_tombstones_classified db ~space:"spc"
         ~highest:2L
       = Ok 0
    && sp_rows db = 202
    && Duck_domain.space_purge_tombstones_classified db ~space:"spc"
         ~highest:3L
       = Ok 1
    && sp_rows db = 201
    && (match Duck_domain.space_get db "" "floor:spc" with
        | Some r -> r.sp_value = Some "3" && r.sp_revision = 0L
        | None -> false));

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let e = Duck_db.open_db () in
  check "all thirteen writes no table = other"
    (kind_of (Duck_domain.workspace_upsert_classified e (ws 1))
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.workspace_upsert_classified e (ws 1))
       = Some "no such table: workspace"
    && kind_of (Duck_domain.workspace_touch_classified e "ws00001" 1L)
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.workspace_touch_classified e "ws00001" 1L)
       = Some "no such table: workspace"
    && kind_of (Duck_domain.workspace_delete_classified e "ws00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.project_directory_upsert_classified e (pd 1))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.project_directory_insert_ignore_classified e (pd 1))
       = Some Duck_db.Other_error
    && msg_of
         (Duck_domain.project_directory_insert_ignore_classified e (pd 1))
       = Some "no such table: project_directory"
    && kind_of
         (Duck_domain.project_directory_delete_classified e "prj00001"
            "/pd00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.worktree_create_classified e ~project_id:"prj00001"
            ~directory:"/wt00001" ~strategy:None ~replace:false
            ~now_ms:1L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.worktree_delete_classified e "prj00001" "/wt00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_upsert_classified e (sp 1))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_upsert_batch_classified e [ sp 1 ])
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_insert_ignore_classified e (sp 1))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.space_insert_ignore_classified e (sp 1))
       = Some "no such table: space"
    && kind_of
         (Duck_domain.space_set_value_classified e ~space:"spc" ~key:"k"
            ~value:(Some "v"))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.space_purge_tombstones_classified e ~space:"spc"
            ~highest:2L)
       = Some Duck_db.Other_error
    && msg_of
         (Duck_domain.space_purge_tombstones_classified e ~space:"spc"
            ~highest:2L)
       = Some "no such table: space");
  check "plain no-table shapes unchanged (touch Ok false pinned)"
    (Duck_domain.workspace_upsert e (ws 1) = Error "no such table: workspace"
    && Duck_domain.workspace_touch e "ws00001" 1L = Ok false
    && Duck_domain.workspace_delete e "ws00001"
       = Error "no such table: workspace"
    && Duck_domain.project_directory_upsert e (pd 1)
       = Error "no such table: project_directory"
    && Duck_domain.project_directory_insert_ignore e (pd 1)
       = Error "no such table: project_directory"
    && Duck_domain.project_directory_delete e "prj00001" "/pd00001"
       = Error "no such table: project_directory"
    && Duck_domain.worktree_create e ~project_id:"prj00001"
         ~directory:"/wt00001" ~strategy:None ~replace:false ~now_ms:1L
       = Error "no such table: worktree"
    && Duck_domain.worktree_delete e "prj00001" "/wt00001"
       = Error "no such table: worktree"
    && Duck_domain.space_upsert e (sp 1) = Error "no such table: space"
    && Duck_domain.space_upsert_batch e [ sp 1 ] = Error "no such table: space"
    && Duck_domain.space_insert_ignore e (sp 1) = Error "no such table: space"
    && Duck_domain.space_set_value e ~space:"spc" ~key:"k" ~value:(Some "v")
       = Error "no such table: space"
    && Duck_domain.space_purge_tombstones e ~space:"spc" ~highest:2L
       = Error "no such table: space");

  (* ---- other: cell bound / FK, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  check "cell bound = other, message = plain, nothing written"
    (kind_of
       (Duck_domain.workspace_upsert_classified db
          { (ws 201) with ws_binding = Some big })
     = Some Duck_db.Other_error
    && Duck_domain.workspace_upsert db { (ws 201) with ws_binding = Some big }
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.space_upsert_batch_classified db
            [ sp 201; { (sp 202) with sp_value = Some big } ])
       = Some Duck_db.Other_error
    && Duck_domain.space_upsert_batch db
         [ sp 201; { (sp 202) with sp_value = Some big } ]
       = Error "cell over 16777216 bytes"
    && ws_rows db = 200 && sp_rows db = 203
    && Duck_domain.space_get db "spc" "spkey00201" = None);
  let db = load_clean () in
  let fk_pd =
    Duck_domain.project_directory_upsert_classified db
      { (pd 201) with pd_project_id = "prj99999" }
  in
  let fk_wt =
    Duck_domain.worktree_create_classified db ~project_id:"prj99999"
      ~directory:"/wt00201" ~strategy:None ~replace:false ~now_ms:1L
  in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk_pd = Some Duck_db.Other_error
    && Duck_domain.project_directory_upsert db
         { (pd 201) with pd_project_id = "prj99999" }
       = Error (Option.get (msg_of fk_pd))
    && kind_of fk_wt = Some Duck_db.Other_error
    && Duck_domain.worktree_create db ~project_id:"prj99999"
         ~directory:"/wt00201" ~strategy:None ~replace:false ~now_ms:1L
       = Error (Option.get (msg_of fk_wt))
    && pd_rows db = 200 && wt_rows db = 200);

  (* ---- corrupt segments ---- *)
  let corrupt_case needle name f =
    match find_sub clean_data needle with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + 5));
        f p
  in
  corrupt_case "wsbind00042" "corrupt_ws" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt ws: upsert/touch/delete = corrupt, zero write"
        (kind_of (Duck_domain.workspace_upsert_classified db (ws 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.workspace_upsert_classified db (ws 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of (Duck_domain.workspace_touch_classified db "ws00042" 9999L)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.workspace_delete_classified db "ws00042")
           = Some Duck_db.Corrupt_file
        && ws_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ws: plain touch Ok false + dup upsert (pinned)"
        (Duck_domain.workspace_touch db "ws00042" 9999L = Ok false
        && Duck_domain.workspace_upsert db (ws 42) = Ok ()
        && ws_rows db = 201
        && Duck_domain.workspace_delete db "ws00042"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "pdtype00042" "corrupt_pd" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt pd: upsert/ii/delete = corrupt, zero write"
        (kind_of (Duck_domain.project_directory_upsert_classified db (pd 42))
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.project_directory_insert_ignore_classified db (pd 42))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.project_directory_delete_classified db "prj00001"
                "/pd00042")
           = Some Duck_db.Corrupt_file
        && pd_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt pd: plain upsert/ii each duplicate (pinned)"
        (Duck_domain.project_directory_upsert db (pd 42) = Ok ()
        && pd_rows db = 201
        && Duck_domain.project_directory_insert_ignore db (pd 42) = Ok ()
        && pd_rows db = 202
        && Duck_domain.project_directory_delete db "prj00001" "/pd00042"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "wtstrat00042" "corrupt_wt" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt wt: create/delete = corrupt, zero write"
        (kind_of
           (Duck_domain.worktree_create_classified db ~project_id:"prj00001"
              ~directory:"/wt00042" ~strategy:(Some "new") ~replace:true
              ~now_ms:9999L)
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.worktree_delete_classified db "prj00001" "/wt00042")
           = Some Duck_db.Corrupt_file
        && wt_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt wt: plain create duplicates Ok true (pinned)"
        (Duck_domain.worktree_create db ~project_id:"prj00001"
           ~directory:"/wt00042" ~strategy:(Some "new") ~replace:true
           ~now_ms:9999L
         = Ok true
        && wt_rows db = 201
        && Duck_domain.worktree_delete db "prj00001" "/wt00042"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "spval00042" "corrupt_sp" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt sp: five twins = corrupt, zero write"
        (kind_of (Duck_domain.space_upsert_classified db (sp 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.space_upsert_classified db (sp 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of (Duck_domain.space_upsert_batch_classified db [ sp 42; sp 43 ])
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.space_insert_ignore_classified db (sp 42))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.space_set_value_classified db ~space:"spc"
                ~key:"spkey00042" ~value:(Some "v2"))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.space_purge_tombstones_classified db ~space:"spc"
                ~highest:2L)
           = Some Duck_db.Corrupt_file
        && sp_rows db = 203);
      let db = die (Duck_db.load p) in
      check "corrupt sp: plain writes each duplicate (pinned)"
        (Duck_domain.space_upsert db (sp 42) = Ok ()
        && sp_rows db = 204
        && Duck_domain.space_insert_ignore db (sp 42) = Ok ()
        && sp_rows db = 205
        && Duck_domain.space_set_value db ~space:"spc" ~key:"spkey00042"
             ~value:(Some "v2")
           = Ok ()
        && sp_rows db = 206
        && Duck_domain.space_upsert_batch db [ sp 42; sp 43 ] = Ok ()
        && sp_rows db = 208
        && Duck_domain.space_purge_tombstones db ~space:"spc" ~highest:2L
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: all thirteen twins = io, zero write"
    (kind_of (Duck_domain.workspace_upsert_classified db (ws 42))
     = Some Duck_db.Io_error
    && msg_of (Duck_domain.workspace_upsert_classified db (ws 42))
       = Some "load: No such file or directory"
    && kind_of (Duck_domain.workspace_touch_classified db "ws00042" 9999L)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.workspace_delete_classified db "ws00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.project_directory_upsert_classified db (pd 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.project_directory_insert_ignore_classified db (pd 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.project_directory_delete_classified db "prj00001"
            "/pd00042")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.worktree_create_classified db ~project_id:"prj00001"
            ~directory:"/wt00042" ~strategy:(Some "new") ~replace:true
            ~now_ms:9999L)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.worktree_delete_classified db "prj00001" "/wt00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.space_upsert_classified db (sp 42))
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.space_upsert_batch_classified db [ sp 42; sp 43 ])
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.space_insert_ignore_classified db (sp 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.space_set_value_classified db ~space:"spc"
            ~key:"spkey00042" ~value:(Some "v2"))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.space_purge_tombstones_classified db ~space:"spc"
            ~highest:2L)
       = Some Duck_db.Io_error
    && ws_rows db = 200 && pd_rows db = 200 && wt_rows db = 200
    && sp_rows db = 203);
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain ws/sp duplicate, pd/wt bare io (pinned)"
    (Duck_domain.workspace_touch db "ws00042" 9999L = Ok false
    && Duck_domain.workspace_upsert db (ws 42) = Ok ()
    && ws_rows db = 201
    && Duck_domain.project_directory_upsert db (pd 42)
       = Error "load: No such file or directory"
    && Duck_domain.worktree_create db ~project_id:"prj00001"
         ~directory:"/wt00042" ~strategy:(Some "new") ~replace:true
         ~now_ms:9999L
       = Error "load: No such file or directory"
    && Duck_domain.space_upsert db (sp 42) = Ok ()
    && Duck_domain.space_insert_ignore db (sp 42) = Ok ()
    && Duck_domain.space_set_value db ~space:"spc" ~key:"spkey00042"
         ~value:(Some "v2")
       = Ok ()
    && Duck_domain.space_upsert_batch db [ sp 42; sp 43 ] = Ok ()
    && sp_rows db = 208
    && Duck_domain.space_purge_tombstones db ~space:"spc" ~highest:2L
       = Error "load: No such file or directory"
    && pd_rows db = 200 && wt_rows db = 200);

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
  check "replaced base: four-table twins = other, zero write"
    (kind_of (Duck_domain.workspace_upsert_classified db (ws 42))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.workspace_touch_classified db "ws00042" 9999L)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.project_directory_insert_ignore_classified db (pd 42))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.worktree_create_classified db ~project_id:"prj00001"
            ~directory:"/wt00042" ~strategy:(Some "new") ~replace:true
            ~now_ms:9999L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.space_upsert_classified db (sp 42))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.space_purge_tombstones_classified db ~space:"spc"
            ~highest:2L)
       = Some Duck_db.Other_error
    && ws_rows db = 200 && pd_rows db = 200 && wt_rows db = 200
    && sp_rows db = 203);

  (* ---- threads: classified upserts under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              match
                Duck_domain.space_upsert_classified db
                  { Duck_domain.sp_space = "thr";
                    sp_key = Printf.sprintf "t%dk%03d" t i;
                    sp_value = Some "v"; sp_revision = Int64.of_int i }
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified space upsert hammer clean"
    (!errors = 0 && sp_rows db = 603);

  Printf.printf "phase100: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

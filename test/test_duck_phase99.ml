(* Phase 99: session_v2 / project domain-write classified
   errors.

   Five plain writes swallow their internal reads and act on
   the empty answer.  [session_v2_upsert] probes existence
   through the swallowing exists: with no persisted index
   segment a corrupt session segment blind-inserts a
   duplicate id row (200 -> 201); [session_v2_touch] answers
   [Ok false] for an existing row on a corrupt segment, a
   missing table and a deleted base alike.
   [project_insert_ignore] / [project_upsert] /
   [project_ensure] probe through the swallowing getter: on
   a corrupt project segment or a deleted base each
   blind-inserts a duplicate id row (200 -> 201 -> 202 ->
   203), resetting time_created/time_active.  The two
   deletes answered corrupt / io refusals as
   indistinguishable bare strings.

   This phase adds [_classified] twins for all seven
   writes.  Kind at the raise site, historical message
   verbatim.  Plain upsert/touch/insert_ignore/ensure keep
   their exact historical behaviour, swallowing included --
   the twins are the safe shape: they refuse on a failed
   internal read and write nothing.  This test pins both
   shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase99.exe
     _build/default/test/test_duck_phase99.exe *)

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

let proj i =
  { Duck_domain.pr_id = Printf.sprintf "prj%05d" i;
    pr_worktree = Printf.sprintf "/wt%05d" i; pr_vcs = Some "git";
    pr_name = Some (Printf.sprintf "prjtitle%05d" i);
    pr_icon_url = None; pr_icon_url_override = None; pr_icon_color = None;
    pr_created = Int64.of_int i; pr_updated = Int64.of_int i;
    pr_initialized = None; pr_active = Int64.of_int i;
    pr_archived = None; pr_sandboxes = "[]"; pr_commands = None }

let ses_cells i =
  List.init 37 (fun j ->
      match j with
      | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
      | 1 -> Duck_db.Text "prj00001"
      | 9 -> Duck_db.Text (Printf.sprintf "sestitle%05d" i)
      | 27 -> Duck_db.Int (Int64.of_int i)
      | 28 -> Duck_db.Int (Int64.of_int i)
      | _ -> Duck_db.Null)

let find_index pred l =
  let rec go i = function
    | [] -> None
    | x :: xs -> if pred x then Some i else go (i + 1) xs
  in
  go 0 l

let ses_title db id =
  match Duck_domain.session_v2_get db id with
  | Some cells -> (
      match List.nth cells 9 with Duck_db.Text s -> Some s | _ -> None)
  | None -> None

let seed ~indexes path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.session_v2_init db);
  for i = 1 to 200 do
    die (Duck_domain.project_insert_ignore db (proj i))
  done;
  for i = 1 to 200 do
    die (Duck_domain.session_v2_upsert db (ses_cells i))
  done;
  if indexes then begin
    die (Duck_db.create_index db "project" "id");
    die (Duck_db.create_index db "session_v2" "id")
  end;
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase99" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed ~indexes:false clean;
  let clean_data = read_file clean in
  let clean_idx = at "clean_idx.duck" in
  seed ~indexes:true clean_idx;
  let clean_idx_data = read_file clean_idx in
  let load_clean () = die (Duck_db.load clean) in
  let ses_rows db = Duck_db.table_row_count db "session_v2" in
  let prj_rows db = Duck_db.table_row_count db "project" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  let pos_before =
    find_index
      (function Duck_db.Text "ses00042" :: _ -> true | _ -> false)
      (Duck_domain.session_v2_all db)
  in
  let replaced =
    List.mapi
      (fun j c -> if j = 9 then Duck_db.Text "sestitle-changed" else c)
      (ses_cells 42)
  in
  check "session upsert/touch/delete_classified success"
    (Duck_domain.session_v2_upsert_classified db (ses_cells 201) = Ok ()
    && ses_rows db = 201
    && Duck_domain.session_v2_upsert_classified db replaced = Ok ()
    && ses_rows db = 201
    && ses_title db "ses00042" = Some "sestitle-changed"
    && find_index
         (function Duck_db.Text "ses00042" :: _ -> true | _ -> false)
         (Duck_domain.session_v2_all db)
       = pos_before
    && Duck_domain.session_v2_touch_classified db "ses00042" 9999L = Ok true
    && (match Duck_domain.session_v2_get db "ses00042" with
        | Some cells -> List.nth cells 28 = Duck_db.Int 9999L
        | None -> false)
    && Duck_domain.session_v2_touch_classified db "ses99999" 9999L = Ok false
    && Duck_domain.session_v2_delete_classified db "ses00201" = Ok true
    && Duck_domain.session_v2_delete_classified db "ses00201" = Ok false
    && ses_rows db = 200);
  let db = load_clean () in
  check "project insert_ignore/upsert/ensure/delete_classified success"
    (Duck_domain.project_insert_ignore_classified db
       { (proj 42) with pr_name = Some "prjtitle-changed" }
     = Ok ()
    && prj_rows db = 200
    && (match Duck_domain.project_get db "prj00042" with
        | Some r -> r.pr_name = Some "prjtitle00042"
        | None -> false)
    && Duck_domain.project_upsert_classified db ~id:"prj00042"
         ~worktree:"/other" ~vcs:(Some "hg") ~name:(Some "changed")
         ~now_ms:9999L
       = Ok ()
    && prj_rows db = 200
    && (match Duck_domain.project_get db "prj00042" with
        | Some r ->
            r.pr_worktree = "/wt00042" && r.pr_name = Some "prjtitle00042"
            && r.pr_vcs = Some "hg" && r.pr_created = 42L
            && r.pr_updated = 9999L
        | None -> false)
    && Duck_domain.project_upsert_classified db ~id:"prj00201"
         ~worktree:"/wt00201" ~vcs:None ~name:None ~now_ms:201L
       = Ok ()
    && Duck_domain.project_ensure_classified db ~id:"prj00042"
         ~worktree:"/other" ~now_ms:9999L
       = Ok ()
    && prj_rows db = 201
    && Duck_domain.project_ensure_classified db ~id:"prj00202"
         ~worktree:"/wt00202" ~now_ms:202L
       = Ok ()
    && (match Duck_domain.project_get db "prj00202" with
        | Some r -> r.pr_active = 0L && r.pr_sandboxes = "[]"
        | None -> false)
    && Duck_domain.project_delete_classified db "prj00202" = Ok true
    && Duck_domain.project_delete_classified db "prj00202" = Ok false
    && prj_rows db = 201);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let empty = Duck_db.open_db () in
  check "all seven writes no table = other"
    (kind_of (Duck_domain.session_v2_upsert_classified empty (ses_cells 1))
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_v2_upsert_classified empty (ses_cells 1))
       = Some "no such table: session_v2"
    && kind_of (Duck_domain.session_v2_touch_classified empty "ses00001" 1L)
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_v2_touch_classified empty "ses00001" 1L)
       = Some "no such table: session_v2"
    && kind_of (Duck_domain.session_v2_delete_classified empty "ses00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.project_insert_ignore_classified empty (proj 1))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.project_insert_ignore_classified empty (proj 1))
       = Some "no such table: project"
    && kind_of
         (Duck_domain.project_upsert_classified empty ~id:"prj00001"
            ~worktree:"/w" ~vcs:None ~name:None ~now_ms:1L)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.project_ensure_classified empty ~id:"prj00001"
            ~worktree:"/w" ~now_ms:1L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.project_delete_classified empty "prj00001")
       = Some Duck_db.Other_error);
  check "plain no-table shapes unchanged (touch Ok false pinned)"
    (Duck_domain.session_v2_upsert empty (ses_cells 1)
     = Error "no such table: session_v2"
    && Duck_domain.session_v2_touch empty "ses00001" 1L = Ok false
    && Duck_domain.session_v2_delete empty "ses00001"
       = Error "no such table: session_v2"
    && Duck_domain.project_insert_ignore empty (proj 1)
       = Error "no such table: project"
    && Duck_domain.project_upsert empty ~id:"prj00001" ~worktree:"/w"
         ~vcs:None ~name:None ~now_ms:1L
       = Error "no such table: project"
    && Duck_domain.project_ensure empty ~id:"prj00001" ~worktree:"/w"
         ~now_ms:1L
       = Error "no such table: project"
    && Duck_domain.project_delete empty "prj00001"
       = Error "no such table: project");

  (* ---- other: shape / cell bound / FK, message = plain ---- *)
  let db = load_clean () in
  let short = List.filteri (fun j _ -> j < 36) (ses_cells 201) in
  let bad_id =
    List.mapi (fun j c -> if j = 0 then Duck_db.Int 1L else c) (ses_cells 201)
  in
  check "session shape refusals = other, message = plain"
    (kind_of (Duck_domain.session_v2_upsert_classified db short)
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_v2_upsert_classified db short)
       = Some "session_v2 column count mismatch"
    && Duck_domain.session_v2_upsert db short
       = Error "session_v2 column count mismatch"
    && kind_of (Duck_domain.session_v2_upsert_classified db bad_id)
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_v2_upsert_classified db bad_id)
       = Some "session_v2 id must be text"
    && Duck_domain.session_v2_upsert db bad_id
       = Error "session_v2 id must be text"
    && ses_rows db = 200);
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let big_ses =
    List.mapi (fun j c -> if j = 9 then Duck_db.Text big else c) (ses_cells 201)
  in
  check "cell bound = other, message = plain, nothing written"
    (kind_of (Duck_domain.session_v2_upsert_classified db big_ses)
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_v2_upsert_classified db big_ses)
       = Some "cell over 16777216 bytes"
    && Duck_domain.session_v2_upsert db big_ses
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.project_insert_ignore_classified db
            { (proj 201) with pr_name = Some big })
       = Some Duck_db.Other_error
    && Duck_domain.project_insert_ignore db
         { (proj 201) with pr_name = Some big }
       = Error "cell over 16777216 bytes"
    && ses_rows db = 200 && prj_rows db = 200);
  let db = load_clean () in
  let orphan =
    List.mapi
      (fun j c -> if j = 1 then Duck_db.Text "prj99999" else c)
      (ses_cells 201)
  in
  let fk = Duck_domain.session_v2_upsert_classified db orphan in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.session_v2_upsert db orphan = Error (Option.get (msg_of fk))
    && ses_rows db = 200);

  (* ---- corrupt session segment, no index ---- *)
  let corrupt_case data needle name f =
    match find_sub data needle with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip data (pos + 12));
        f p
  in
  corrupt_case clean_data "sestitle00042" "corrupt_ses" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt ses noidx: upsert/touch/delete = corrupt, zero write"
        (kind_of (Duck_domain.session_v2_upsert_classified db (ses_cells 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.session_v2_upsert_classified db (ses_cells 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of (Duck_domain.session_v2_touch_classified db "ses00042" 9999L)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_v2_delete_classified db "ses00042")
           = Some Duck_db.Corrupt_file
        && ses_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ses noidx: plain touch Ok false + dup upsert (pinned)"
        (Duck_domain.session_v2_touch db "ses00042" 9999L = Ok false
        && Duck_domain.session_v2_upsert db (ses_cells 42) = Ok ()
        && ses_rows db = 201
        && Duck_domain.session_v2_delete db "ses00042"
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- corrupt session segment, persisted index ---- *)
  corrupt_case clean_idx_data "sestitle00042" "corrupt_ses_idx" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt ses idx: upsert/touch/delete = corrupt, zero write"
        (Duck_domain.session_v2_exists db "ses00042"
        && kind_of (Duck_domain.session_v2_upsert_classified db (ses_cells 42))
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_v2_touch_classified db "ses00042" 9999L)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_v2_delete_classified db "ses00042")
           = Some Duck_db.Corrupt_file
        && ses_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ses idx: plain touch Ok false, upsert bare (pinned)"
        (Duck_domain.session_v2_touch db "ses00042" 9999L = Ok false
        && Duck_domain.session_v2_upsert db (ses_cells 42)
           = Error "corrupt db file: frame checksum mismatch"
        && ses_rows db = 200));

  (* ---- corrupt project segment ---- *)
  corrupt_case clean_data "prjtitle00042" "corrupt_prj" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt prj: ii/upsert/ensure/delete = corrupt, zero write"
        (kind_of (Duck_domain.project_insert_ignore_classified db (proj 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.project_insert_ignore_classified db (proj 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of
             (Duck_domain.project_upsert_classified db ~id:"prj00042"
                ~worktree:"/wt00042" ~vcs:None ~name:None ~now_ms:9999L)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.project_ensure_classified db ~id:"prj00042"
                ~worktree:"/wt00042" ~now_ms:9999L)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.project_delete_classified db "prj00042")
           = Some Duck_db.Corrupt_file
        && prj_rows db = 200);
      let db = die (Duck_db.load p) in
      let fk = Duck_domain.session_v2_upsert_classified db (ses_cells 201) in
      check "corrupt prj: session upsert FK parent read = corrupt"
        (kind_of fk = Some Duck_db.Corrupt_file
        && Duck_domain.session_v2_upsert db (ses_cells 201)
           = Error (Option.get (msg_of fk))
        && ses_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt prj: plain ii/upsert/ensure each duplicate (pinned)"
        (Duck_domain.project_insert_ignore db (proj 42) = Ok ()
        && prj_rows db = 201
        && Duck_domain.project_upsert db ~id:"prj00042" ~worktree:"/wt00042"
             ~vcs:None ~name:None ~now_ms:9999L
           = Ok ()
        && prj_rows db = 202
        && Duck_domain.project_ensure db ~id:"prj00042" ~worktree:"/wt00042"
             ~now_ms:9999L
           = Ok ()
        && prj_rows db = 203
        && Duck_domain.project_delete db "prj00042"
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: all seven twins = io, zero write"
    (kind_of (Duck_domain.session_v2_upsert_classified db (ses_cells 201))
     = Some Duck_db.Io_error
    && msg_of (Duck_domain.session_v2_upsert_classified db (ses_cells 201))
       = Some "load: No such file or directory"
    && kind_of (Duck_domain.session_v2_touch_classified db "ses00042" 9999L)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_v2_delete_classified db "ses00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.project_insert_ignore_classified db (proj 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.project_upsert_classified db ~id:"prj00042"
            ~worktree:"/wt00042" ~vcs:None ~name:None ~now_ms:9999L)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.project_ensure_classified db ~id:"prj00042"
            ~worktree:"/wt00042" ~now_ms:9999L)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.project_delete_classified db "prj00042")
       = Some Duck_db.Io_error
    && ses_rows db = 200 && prj_rows db = 200);
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain touch Ok false + project dup (pinned)"
    (Duck_domain.session_v2_touch db "ses00042" 9999L = Ok false
    && Duck_domain.session_v2_upsert db (ses_cells 201)
       = Error "load: No such file or directory"
    && Duck_domain.project_insert_ignore db (proj 42) = Ok ()
    && prj_rows db = 201
    && Duck_domain.project_delete db "prj00042"
       = Error "load: No such file or directory");

  (* ---- other: base file replaced under us ---- *)
  let p = at "replaced.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  let other = at "other.duck" in
  seed ~indexes:false other;
  (* phase 288: identical-copy rename rebinds
     (phase 287/288); refusal pin uses different
     content, same size, middle byte flipped *)
  let other_data = read_file other in
  write_file other
    (flip other_data (String.length other_data / 2));
  Unix.rename other p;
  check "replaced base: ses/prj twins = other, zero write"
    (kind_of (Duck_domain.session_v2_upsert_classified db (ses_cells 201))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_v2_touch_classified db "ses00042" 9999L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.project_insert_ignore_classified db (proj 42))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.project_upsert_classified db ~id:"prj00042"
            ~worktree:"/wt00042" ~vcs:None ~name:None ~now_ms:9999L)
       = Some Duck_db.Other_error
    && ses_rows db = 200 && prj_rows db = 200);

  (* ---- threads: classified upserts under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              let cells =
                List.mapi
                  (fun j c ->
                    if j = 0 then
                      Duck_db.Text (Printf.sprintf "thr%dses%03d" t i)
                    else c)
                  (ses_cells 201)
              in
              match Duck_domain.session_v2_upsert_classified db cells with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified session upsert hammer clean"
    (!errors = 0 && ses_rows db = 600);

  Printf.printf "phase99: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

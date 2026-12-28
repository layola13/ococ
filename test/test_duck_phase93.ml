(* Phase 93: codemode_repl domain-getter classified
   errors.

   Phase 85-92 classified the query, keyed-write, sync,
   generic-write, identity, core, structure/identity,
   instruction/inbox/job/event, session-content/
   permission/event-sequence and artifact/automation/
   blob-family getters.  The codemode_repl family was
   the last domain-getter group still swallowing every
   failure as missing/empty: a corrupt
   codemode_repl_session answered [session_get = None]
   (no persisted REPL state; a later commit then has no
   old row to hold visible_seq monotonic against), a
   corrupt codemode_repl_blob as no such blob, and a
   corrupt codemode_repl_blob_ref as no references --
   the shape [codemode_repl_blob_delete_unreferenced]
   would read as "every blob is garbage".  Deleted base
   file and missing table answered identically to a
   genuinely missing row.

   This phase adds [_classified] twins for
   codemode_repl_blob (all/get/list),
   codemode_repl_blob_ref (all/list_session) and
   codemode_repl_session (all/get/list), on the
   phase-88/89 classified keyed_first/keyed_list/
   p15_all cores (kind at the raise site, historical
   message verbatim; the option/list forms keep their
   exact historical behaviour, swallowing included).
   Missing rows stay [Ok None] / [Ok []].

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase93.exe
     _build/default/test/test_duck_phase93.exe *)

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

(* The ref row's hash repeats the blob row's hash; in the
   seeded file the marker occurs as blob segment row,
   then blob_ref segment row, then blob hash-index meta.
   The ref corrupt case flips the second occurrence. *)
let find_second_sub data needle =
  match find_sub data needle with
  | None -> None
  | Some first ->
      let rest =
        String.sub data (first + 1) (String.length data - first - 1)
      in
      Option.map (fun i -> first + 1 + i) (find_sub rest needle)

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
  die (Duck_domain.session_v2_init db);
  for i = 1 to 200 do
    let sid = Printf.sprintf "ses%05d" i in
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text sid
          | 1 -> Duck_db.Text "prj00001"
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  die (Duck_domain.codemode_repl_blob_init db);
  die (Duck_domain.codemode_repl_blob_ref_init db);
  die (Duck_domain.codemode_repl_session_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.codemode_repl_blob_put db
         { Duck_domain.crb_hash = Printf.sprintf "crbhash%05d" i;
           crb_bytes = 10L;
           crb_data = Printf.sprintf "crbval%05d" i });
    die
      (Duck_domain.codemode_repl_blob_ref_put db
         { Duck_domain.crr_session_id = "ses00001";
           crr_hash = Printf.sprintf "crbhash%05d" i });
    die
      (Duck_domain.codemode_repl_session_commit db
         { Duck_domain.crs_session_id = Printf.sprintf "ses%05d" i;
           crs_visible_seq = Int64.of_int i;
           crs_root_blob = Printf.sprintf "crsval%05d" i;
           crs_bytes = 10L;
           crs_metadata = Some (Printf.sprintf "crsmeta%05d" i);
           crs_updated = Int64.of_int i })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("codemode_repl_blob", "hash");
      ("codemode_repl_blob_ref", "session_id");
      ("codemode_repl_session", "session_id") ];
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase93" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "codemode_repl_blob get/all/list_classified = plain"
    (match
       ( Duck_domain.codemode_repl_blob_get_classified db "crbhash00042",
         Duck_domain.codemode_repl_blob_all_classified db,
         Duck_domain.codemode_repl_blob_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.crb_data = "crbval00042"
         && Duck_domain.codemode_repl_blob_get db "crbhash00042" = Some r
         && all = Duck_domain.codemode_repl_blob_all db
         && list = Duck_domain.codemode_repl_blob_list db
         && List.length list = 200
         && (List.hd list).Duck_domain.crb_hash = "crbhash00001"
     | _ -> false);
  check "codemode_repl_blob_ref all/list_session_classified = plain"
    (match
       ( Duck_domain.codemode_repl_blob_ref_all_classified db,
         Duck_domain.codemode_repl_blob_ref_list_session_classified db
           "ses00001" )
     with
     | Ok all, Ok list ->
         all = Duck_domain.codemode_repl_blob_ref_all db
         && list
            = Duck_domain.codemode_repl_blob_ref_list_session db "ses00001"
         && List.length list = 200
         && (List.hd list).Duck_domain.crr_hash = "crbhash00001"
     | _ -> false);
  check "codemode_repl_session get/all/list_classified = plain"
    (match
       ( Duck_domain.codemode_repl_session_get_classified db "ses00042",
         Duck_domain.codemode_repl_session_all_classified db,
         Duck_domain.codemode_repl_session_list_classified db )
     with
     | Ok (Some r), Ok all, Ok list ->
         r.Duck_domain.crs_root_blob = "crsval00042"
         && r.Duck_domain.crs_visible_seq = 42L
         && Duck_domain.codemode_repl_session_get db "ses00042" = Some r
         && all = Duck_domain.codemode_repl_session_all db
         && list = Duck_domain.codemode_repl_session_list db
         && List.length list = 200
         && (List.hd list).Duck_domain.crs_session_id = "ses00001"
     | _ -> false);
  check "missing rows Ok None/[], not errors"
    (Duck_domain.codemode_repl_blob_get_classified db "missing" = Ok None
    && Duck_domain.codemode_repl_session_get_classified db "missing"
       = Ok None
    && Duck_domain.codemode_repl_blob_ref_list_session_classified db
         "missing"
       = Ok []);

  (* ---- other: no such table (plain still swallows) ---- *)
  let empty = Duck_db.open_db () in
  let r = Duck_domain.codemode_repl_session_get_classified empty "x" in
  check "codemode_repl_session_get no table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && (match r with
        | Error e ->
            e.Duck_db.message = "no such table: codemode_repl_session"
        | Ok _ -> false)
    && Duck_domain.codemode_repl_session_get empty "x" = None);
  check "codemode_repl blob/ref/session all/list/get no table = other"
    (kind_of (Duck_domain.codemode_repl_blob_all_classified empty)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.codemode_repl_blob_get_classified empty "x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.codemode_repl_blob_list_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.codemode_repl_blob_ref_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_list_session_classified empty
            "s")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.codemode_repl_session_all_classified empty)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.codemode_repl_session_list_classified empty)
       = Some Duck_db.Other_error
    && Duck_domain.codemode_repl_blob_all empty = []
    && Duck_domain.codemode_repl_blob_ref_all empty = []
    && Duck_domain.codemode_repl_session_list empty = []);

  (* ---- corrupt: one table's segment row byte ---- *)
  let corrupt_case find marker name f =
    match find clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f (die (Duck_db.load p))
  in
  corrupt_case find_sub "crbval00042" "corrupt_blob" (fun db ->
      check "corrupt codemode_repl_blob get/all/list = corrupt"
        (kind_of
           (Duck_domain.codemode_repl_blob_get_classified db "crbhash00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.codemode_repl_blob_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.codemode_repl_blob_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.codemode_repl_blob_get db "crbhash00042" = None
        && Duck_domain.codemode_repl_blob_list db = []
        && List.length (Duck_domain.codemode_repl_blob_ref_all db) = 200));
  corrupt_case find_second_sub "crbhash00042" "corrupt_ref" (fun db ->
      check "corrupt codemode_repl_blob_ref all/list_session = corrupt"
        (kind_of (Duck_domain.codemode_repl_blob_ref_all_classified db)
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.codemode_repl_blob_ref_list_session_classified db
                "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.codemode_repl_blob_ref_all db = []
        && Duck_domain.codemode_repl_blob_ref_list_session db "ses00001"
           = []
        && List.length (Duck_domain.codemode_repl_blob_all db) = 200));
  corrupt_case find_sub "crsval00042" "corrupt_session" (fun db ->
      check "corrupt codemode_repl_session get/all/list = corrupt"
        (kind_of
           (Duck_domain.codemode_repl_session_get_classified db "ses00042")
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.codemode_repl_session_all_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.codemode_repl_session_list_classified db)
           = Some Duck_db.Corrupt_file
        && Duck_domain.codemode_repl_session_get db "ses00042" = None
        && Duck_domain.codemode_repl_session_list db = []));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base codemode_repl blob/ref/session = io"
    (kind_of
       (Duck_domain.codemode_repl_blob_get_classified db "crbhash00042")
     = Some Duck_db.Io_error
    && kind_of (Duck_domain.codemode_repl_blob_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.codemode_repl_blob_list_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.codemode_repl_blob_ref_all_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_list_session_classified db
            "ses00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.codemode_repl_session_get_classified db "ses00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.codemode_repl_session_all_classified db)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.codemode_repl_session_list_classified db)
       = Some Duck_db.Io_error
    && Duck_domain.codemode_repl_session_get db "ses00042" = None
    && Duck_domain.codemode_repl_blob_ref_all db = []);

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
  check "replaced base codemode_repl_session_get = other"
    (kind_of
       (Duck_domain.codemode_repl_session_get_classified db "ses00042")
     = Some Duck_db.Other_error);

  (* ---- threads: classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun _ ->
        Thread.create
          (fun () ->
            for _ = 1 to 250 do
              (match
                 Duck_domain.codemode_repl_session_get_classified db
                   "ses00042"
               with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              (match
                 Duck_domain.codemode_repl_blob_get_classified db
                   "crbhash00042"
               with
               | Ok (Some _) -> ()
               | _ -> incr errors);
              match
                Duck_domain.codemode_repl_blob_ref_list_session_classified
                  db "ses00001"
              with
              | Ok rows when List.length rows = 200 -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified session_get+blob_get+ref_list hammer"
    (!errors = 0);

  Printf.printf "phase93: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

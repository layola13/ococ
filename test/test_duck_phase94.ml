(* Phase 94: codemode_repl domain-write classified
   errors.

   Phase 93 closed the domain-getter classified series;
   the codemode_repl writes were still string-faced, and
   three of them swallow an internal getter failure:
   on a corrupt codemode_repl_blob_ref table the plain
   [codemode_repl_blob_delete_unreferenced] read "no
   references" and deleted every (referenced) blob,
   [codemode_repl_blob_ref_copy_session] copied nothing
   and reported [Ok], and [codemode_repl_blob_ref_put]
   inserted a duplicate of an existing pair.  The other
   writes (blob put/delete, ref delete_session, session
   commit/put/delete) answered corrupt / io / shape
   refusals as indistinguishable bare strings.

   This phase adds [_classified] twins for all nine
   codemode_repl writes, on classified p15_put/p15_delete
   cores (which in turn close the phase-87 honesty item:
   [fk_check_parent_key] and [map_rows_journal] now have
   classified cores).  Kind at the raise site, historical
   message verbatim.  The plain forms keep their exact
   historical behaviour, swallowing included -- the twins
   are the safe shape: they refuse on a failed internal
   read and write nothing.  This test pins both.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase94.exe
     _build/default/test/test_duck_phase94.exe *)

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

let blob_row hash data =
  { Duck_domain.crb_hash = hash; crb_bytes = 10L; crb_data = data }

let session_row sid seq =
  { Duck_domain.crs_session_id = sid; crs_visible_seq = seq;
    crs_root_blob = "crsnew"; crs_bytes = 10L; crs_metadata = None;
    crs_updated = 999L }

let () =
  let dir = temp_dir "duck_phase94" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "blob_put/delete_classified success (new, replace, delete)"
    (Duck_domain.codemode_repl_blob_put_classified db
       (blob_row "newhash" "newval")
     = Ok ()
    && Duck_domain.codemode_repl_blob_put_classified db
         (blob_row "newhash" "newval2")
       = Ok ()
    && (match Duck_domain.codemode_repl_blob_get db "newhash" with
        | Some r -> r.Duck_domain.crb_data = "newval2"
        | None -> false)
    && Duck_domain.codemode_repl_blob_delete_classified db "newhash"
       = Ok true
    && Duck_domain.codemode_repl_blob_delete_classified db "newhash"
       = Ok false
    && Duck_domain.codemode_repl_blob_get db "newhash" = None);
  let db = load_clean () in
  check "ref_put/delete_session_classified success (ignore dup)"
    (Duck_domain.codemode_repl_blob_ref_put_classified db
       { Duck_domain.crr_session_id = "ses00001";
         crr_hash = "crbhash00042" }
     = Ok ()
    && Duck_db.table_row_count db "codemode_repl_blob_ref" = 200
    && Duck_domain.codemode_repl_blob_ref_put_classified db
         { Duck_domain.crr_session_id = "ses00002";
           crr_hash = "crbhash00042" }
       = Ok ()
    && Duck_db.table_row_count db "codemode_repl_blob_ref" = 201
    && Duck_domain.codemode_repl_blob_ref_delete_session_classified db
         "ses00002"
       = Ok 1
    && Duck_domain.codemode_repl_blob_ref_delete_session_classified db
         "ses00002"
       = Ok 0);
  let db = load_clean () in
  check "copy_session/delete_unreferenced_classified success"
    (Duck_domain.codemode_repl_blob_ref_copy_session_classified db
       ~source_id:"ses00001" ~target_id:"ses00002"
     = Ok ()
    && List.length
         (Duck_domain.codemode_repl_blob_ref_list_session db "ses00002")
       = 200
    && Duck_domain.codemode_repl_blob_ref_delete_session_classified db
         "ses00001"
       = Ok 200
    && Duck_domain.codemode_repl_blob_delete_unreferenced_classified db
       = Ok 0
    && Duck_domain.codemode_repl_blob_ref_delete_session_classified db
         "ses00002"
       = Ok 200
    && Duck_domain.codemode_repl_blob_delete_unreferenced_classified db
       = Ok 200
    && Duck_domain.codemode_repl_blob_all db = []);
  let db = load_clean () in
  check "session_commit/put/delete_classified success (monotonic)"
    (Duck_domain.codemode_repl_session_commit_classified db
       (session_row "ses00042" 1L)
     = Ok ()
    && (match Duck_domain.codemode_repl_session_get db "ses00042" with
        | Some r ->
            r.Duck_domain.crs_visible_seq = 42L
            && r.Duck_domain.crs_root_blob = "crsnew"
        | None -> false)
    && Duck_domain.codemode_repl_session_put_classified db
         (session_row "ses00042" 7L)
       = Ok ()
    && (match Duck_domain.codemode_repl_session_get db "ses00042" with
        | Some r -> r.Duck_domain.crs_visible_seq = 7L
        | None -> false)
    && Duck_domain.codemode_repl_session_delete_classified db "ses00042"
       = Ok true
    && Duck_domain.codemode_repl_session_delete_classified db "ses00042"
       = Ok false);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let empty = Duck_db.open_db () in
  check "all nine writes no table = other"
    (kind_of
       (Duck_domain.codemode_repl_blob_put_classified empty
          (blob_row "h" "v"))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.codemode_repl_blob_delete_classified empty "h")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_put_classified empty
            { Duck_domain.crr_session_id = "s"; crr_hash = "h" })
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_delete_session_classified
            empty "s")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_copy_session_classified empty
            ~source_id:"a" ~target_id:"b")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_blob_delete_unreferenced_classified
            empty)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_session_commit_classified empty
            (session_row "s" 1L))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_session_put_classified empty
            (session_row "s" 1L))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_session_delete_classified empty "s")
       = Some Duck_db.Other_error
    && msg_of
         (Duck_domain.codemode_repl_blob_put_classified empty
            (blob_row "h" "v"))
       = Some "no such table: codemode_repl_blob"
    && msg_of
         (Duck_domain.codemode_repl_session_commit_classified empty
            (session_row "s" 1L))
       = Some "no such table: codemode_repl_session");
  check "plain no-table shapes unchanged (copy still Ok ())"
    (Duck_domain.codemode_repl_blob_put empty (blob_row "h" "v")
     = Error "no such table: codemode_repl_blob"
    && Duck_domain.codemode_repl_blob_ref_copy_session empty
         ~source_id:"a" ~target_id:"b"
       = Ok ()
    && Duck_domain.codemode_repl_blob_delete_unreferenced empty
       = Error "no such table: codemode_repl_blob"
    && Duck_domain.codemode_repl_session_commit empty (session_row "s" 1L)
       = Error "no such table: codemode_repl_session");

  (* ---- other: FK refusal and cell bound, message = plain ---- *)
  let db = load_clean () in
  let fk_ref =
    Duck_domain.codemode_repl_blob_ref_put_classified db
      { Duck_domain.crr_session_id = "missing"; crr_hash = "crbhash00001" }
  in
  let fk_commit =
    Duck_domain.codemode_repl_session_commit_classified db
      (session_row "missing" 1L)
  in
  check "FK refusal = other, message = plain"
    (kind_of fk_ref = Some Duck_db.Other_error
    && kind_of fk_commit = Some Duck_db.Other_error
    && msg_of fk_ref
       = Some
           "FOREIGN KEY constraint failed: \
            codemode_repl_blob_ref.session_id -> session_v2"
    && msg_of fk_commit
       = Some
           "FOREIGN KEY constraint failed: \
            codemode_repl_session.session_id -> session_v2"
    && Duck_domain.codemode_repl_blob_ref_put db
         { Duck_domain.crr_session_id = "missing";
           crr_hash = "crbhash00001" }
       = Error (Option.get (msg_of fk_ref)));
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let over =
    Duck_domain.codemode_repl_blob_put_classified db (blob_row "big" big)
  in
  check "cell bound = other, message = plain, old row kept"
    (kind_of over = Some Duck_db.Other_error
    && msg_of over = Some "cell over 16777216 bytes"
    && Duck_domain.codemode_repl_blob_put db (blob_row "big" big)
       = Error "cell over 16777216 bytes"
    && Duck_domain.codemode_repl_blob_get db "big" = None);

  (* ---- corrupt ref: twins refuse, plain shapes pinned ---- *)
  let corrupt_case find marker name f =
    match find clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f p
  in
  corrupt_case find_second_sub "crbhash00042" "corrupt_ref" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt ref: GC_classified refuses, deletes nothing"
        (kind_of
           (Duck_domain.codemode_repl_blob_delete_unreferenced_classified
              db)
         = Some Duck_db.Corrupt_file
        && List.length (Duck_domain.codemode_repl_blob_all db) = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ref: plain GC still deletes all 200 (pinned)"
        (Duck_domain.codemode_repl_blob_delete_unreferenced db = Ok 200
        && Duck_domain.codemode_repl_blob_all db = []);
      let db = die (Duck_db.load p) in
      check "corrupt ref: copy_classified refuses, copies nothing"
        (kind_of
           (Duck_domain.codemode_repl_blob_ref_copy_session_classified db
              ~source_id:"ses00001" ~target_id:"ses00002")
         = Some Duck_db.Corrupt_file
        && Duck_db.table_row_count db "codemode_repl_blob_ref" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ref: plain copy still Ok, copies nothing"
        (Duck_domain.codemode_repl_blob_ref_copy_session db
           ~source_id:"ses00001" ~target_id:"ses00002"
         = Ok ()
        && Duck_db.table_row_count db "codemode_repl_blob_ref" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ref: ref_put_classified refuses, no duplicate"
        (kind_of
           (Duck_domain.codemode_repl_blob_ref_put_classified db
              { Duck_domain.crr_session_id = "ses00001";
                crr_hash = "crbhash00042" })
         = Some Duck_db.Corrupt_file
        && Duck_db.table_row_count db "codemode_repl_blob_ref" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt ref: plain ref_put still duplicates (pinned)"
        (Duck_domain.codemode_repl_blob_ref_put db
           { Duck_domain.crr_session_id = "ses00001";
             crr_hash = "crbhash00042" }
         = Ok ()
        && Duck_db.table_row_count db "codemode_repl_blob_ref" = 201));
  corrupt_case find_sub "crbval00042" "corrupt_blob" (fun p ->
      let db = die (Duck_db.load p) in
      let put =
        Duck_domain.codemode_repl_blob_put_classified db
          (blob_row "newhash" "v")
      in
      check "corrupt blob: put/delete_classified = corrupt = plain msg"
        (kind_of put = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.codemode_repl_blob_delete_classified db
                "crbhash00001")
           = Some Duck_db.Corrupt_file
        && Duck_domain.codemode_repl_blob_put db (blob_row "newhash" "v")
           = Error (Option.get (msg_of put))));
  corrupt_case find_sub "crsval00042" "corrupt_session" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt session: commit/put/delete_classified = corrupt"
        (kind_of
           (Duck_domain.codemode_repl_session_commit_classified db
              (session_row "ses00042" 1L))
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.codemode_repl_session_put_classified db
                (session_row "ses00042" 1L))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.codemode_repl_session_delete_classified db
                "ses00042")
           = Some Duck_db.Corrupt_file
        && (match
              Duck_domain.codemode_repl_session_commit db
                (session_row "ses00042" 1L)
            with
            | Error _ -> true
            | Ok () -> false)));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let put =
    Duck_domain.codemode_repl_blob_put_classified db (blob_row "n" "v")
  in
  check "deleted base writes = io, message = plain"
    (kind_of put = Some Duck_db.Io_error
    && msg_of put = Some "load: No such file or directory"
    && kind_of
         (Duck_domain.codemode_repl_blob_delete_unreferenced_classified db)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_copy_session_classified db
            ~source_id:"ses00001" ~target_id:"ses00002")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.codemode_repl_blob_ref_put_classified db
            { Duck_domain.crr_session_id = "ses00001"; crr_hash = "h" })
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.codemode_repl_session_commit_classified db
            (session_row "ses00042" 1L))
       = Some Duck_db.Io_error
    && Duck_domain.codemode_repl_blob_put db (blob_row "n" "v")
       = Error "load: No such file or directory");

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
  check "replaced base commit/blob_put_classified = other"
    (kind_of
       (Duck_domain.codemode_repl_session_commit_classified db
          (session_row "ses00042" 1L))
     = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.codemode_repl_blob_put_classified db
            (blob_row "n" "v"))
       = Some Duck_db.Other_error);

  (* ---- threads: classified writes under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              (match
                 Duck_domain.codemode_repl_blob_put_classified db
                   (blob_row
                      (Printf.sprintf "thr%dhash%03d" t i)
                      "v")
               with
               | Ok () -> ()
               | Error _ -> incr errors);
              match
                Duck_domain.codemode_repl_blob_ref_put_classified db
                  { Duck_domain.crr_session_id = "ses00001";
                    crr_hash = "crbhash00042" }
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified blob_put+ref_put hammer"
    (!errors = 0
    && List.length (Duck_domain.codemode_repl_blob_all db) = 600
    && Duck_db.table_row_count db "codemode_repl_blob_ref" = 200);

  Printf.printf "phase94: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

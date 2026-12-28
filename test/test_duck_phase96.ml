(* Phase 96: instruction domain-write classified errors
   (instruction_entry / instruction_state /
   instruction_blob).

   Six plain writes swallow their internal getter: on a
   corrupt entry table [instruction_entry_copy_session]
   copies 0 rows and reports [Ok] (fork seed silently
   empty), entry upsert / insert_ignore insert a
   duplicate (session_id, key) row (200 -> 201,
   time_created reset), state save_current /
   insert_ignore duplicate the session row (epoch /
   initial reset shape), and blob_put duplicates the
   hash row.  The other three writes (entry/state
   delete_session, state advance) answered corrupt / io
   / shape refusals as indistinguishable bare strings.

   This phase adds [_classified] twins for all nine
   instruction writes.  Kind at the raise site,
   historical message verbatim.  The plain forms keep
   their exact historical behaviour, swallowing
   included -- the twins are the safe shape: they refuse
   on a failed internal read and write nothing.  This
   test pins both.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase96.exe
     _build/default/test/test_duck_phase96.exe *)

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

let entry i =
  { Duck_domain.ie_session_id = "ses00001";
    ie_key = Printf.sprintf "key%05d" i;
    ie_value = Some (Printf.sprintf "ieval%05d" i);
    ie_removed = false;
    ie_created = Int64.of_int (1000 + i);
    ie_updated = Int64.of_int (1000 + i) }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.session_v2_upsert db
         (List.init 37 (fun j ->
              match j with
              | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
              | 1 -> Duck_db.Text "prj00001"
              | _ -> Duck_db.Null)))
  done;
  die (Duck_domain.instruction_entry_init db);
  die (Duck_domain.instruction_state_init db);
  die (Duck_domain.instruction_blob_init db);
  for i = 1 to 200 do
    die (Duck_domain.instruction_entry_upsert db (entry i));
    die
      (Duck_domain.instruction_state_insert_ignore db
         { Duck_domain.is_session_id = Printf.sprintf "ses%05d" i;
           is_epoch_start = 7;
           is_through_seq = 9;
           is_initial = Printf.sprintf "isinit%05d" i;
           is_current = Printf.sprintf "iscur%05d" i });
    die
      (Duck_domain.instruction_blob_put db
         { Duck_domain.ib_hash = Printf.sprintf "hash%05d" i;
           ib_value = Some (Printf.sprintf "ibval%05d" i) })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("instruction_entry", "session_id");
      ("instruction_state", "session_id");
      ("instruction_blob", "hash") ];
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase96" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "entry upsert/insert_ignore/copy/delete_classified success"
    (Duck_domain.instruction_entry_upsert_classified db
       { (entry 42) with ie_value = Some "newval"; ie_created = 9999L;
         ie_updated = 9999L }
     = Ok ()
    && (match Duck_domain.instruction_entry_get db "ses00001" "key00042" with
        | Some r ->
            r.ie_value = Some "newval" && r.ie_created = 1042L
            && r.ie_updated = 9999L
        | None -> false)
    && Duck_domain.instruction_entry_upsert_classified db
         { (entry 201) with ie_key = "newkey" }
       = Ok ()
    && Duck_db.table_row_count db "instruction_entry" = 201
    && Duck_domain.instruction_entry_insert_ignore_classified db
         { (entry 42) with ie_value = Some "ignored" }
       = Ok ()
    && (match Duck_domain.instruction_entry_get db "ses00001" "key00042" with
        | Some r -> r.ie_value = Some "newval"
        | None -> false)
    && Duck_domain.instruction_entry_copy_session_classified db
         ~parent_id:"ses00001" ~child_id:"ses00002" ~now_ms:8888L
       = Ok ()
    && List.length (Duck_domain.instruction_entry_list db "ses00002") = 201
    && (match Duck_domain.instruction_entry_get db "ses00002" "key00042" with
        | Some r -> r.ie_created = 8888L && r.ie_updated = 8888L
        | None -> false)
    && Duck_domain.instruction_entry_copy_session_classified db
         ~parent_id:"ses00001" ~child_id:"ses00002" ~now_ms:7777L
       = Ok ()
    && List.length (Duck_domain.instruction_entry_list db "ses00002") = 201
    && Duck_domain.instruction_entry_copy_session_classified db
         ~parent_id:"missing" ~child_id:"ses00003" ~now_ms:1L
       = Ok ()
    && Duck_domain.instruction_entry_delete_session_classified db "ses00002"
       = Ok 201
    && Duck_domain.instruction_entry_delete_session_classified db "ses00002"
       = Ok 0);
  let db = load_clean () in
  check "state save_current/advance/insert_ignore/delete success"
    (Duck_domain.instruction_state_save_current_classified db "ses00042"
       "newcur"
     = Ok ()
    && (match Duck_domain.instruction_state_get db "ses00042" with
        | Some r ->
            r.is_current = "newcur" && r.is_initial = "isinit00042"
            && r.is_epoch_start = 7 && r.is_through_seq = 9
        | None -> false)
    && Duck_domain.instruction_state_advance_classified db "ses00042" 10
       = Ok ()
    && (match Duck_domain.instruction_state_get db "ses00042" with
        | Some r ->
            r.is_epoch_start = 10 && r.is_through_seq = 10
            && r.is_initial = "newcur" && r.is_current = "newcur"
        | None -> false)
    && Duck_domain.instruction_state_advance_classified db "missing" 1
       = Ok ()
    && Duck_domain.instruction_state_insert_ignore_classified db
         { Duck_domain.is_session_id = "ses00042"; is_epoch_start = 0;
           is_through_seq = 0; is_initial = "x"; is_current = "x" }
       = Ok ()
    && Duck_db.table_row_count db "instruction_state" = 200
    && Duck_domain.instruction_state_delete_session_classified db "ses00042"
       = Ok 1
    && Duck_domain.instruction_state_delete_session_classified db "ses00042"
       = Ok 0
    && Duck_domain.instruction_state_save_current_classified db "ses00042"
         "fresh"
       = Ok ()
    && (match Duck_domain.instruction_state_get db "ses00042" with
        | Some r ->
            r.is_epoch_start = 0 && r.is_initial = "fresh"
            && r.is_current = "fresh"
        | None -> false));
  let db = load_clean () in
  check "blob_put_classified success"
    (Duck_domain.instruction_blob_put_classified db
       { Duck_domain.ib_hash = "hash00042"; ib_value = Some "newval" }
     = Ok ()
    && Duck_db.table_row_count db "instruction_blob" = 200
    && (match Duck_domain.instruction_blob_get db "hash00042" with
        | Some r -> r.ib_value = Some "newval"
        | None -> false)
    && Duck_domain.instruction_blob_put_classified db
         { Duck_domain.ib_hash = "hash00042"; ib_value = None }
       = Ok ()
    && (match Duck_domain.instruction_blob_get db "hash00042" with
        | Some r -> r.ib_value = None
        | None -> false)
    && Duck_domain.instruction_blob_put_classified db
         { Duck_domain.ib_hash = "newhash"; ib_value = Some "v" }
       = Ok ()
    && Duck_db.table_row_count db "instruction_blob" = 201);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let empty = Duck_db.open_db () in
  check "all nine writes no table = other"
    (kind_of (Duck_domain.instruction_entry_upsert_classified empty (entry 1))
     = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_entry_insert_ignore_classified empty
            (entry 1))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_entry_copy_session_classified empty
            ~parent_id:"a" ~child_id:"b" ~now_ms:1L)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_entry_delete_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_state_save_current_classified empty "s" "v")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_state_advance_classified empty "s" 1)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_state_insert_ignore_classified empty
            { Duck_domain.is_session_id = "s"; is_epoch_start = 0;
              is_through_seq = 0; is_initial = "x"; is_current = "x" })
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_state_delete_session_classified empty "s")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_blob_put_classified empty
            { Duck_domain.ib_hash = "h"; ib_value = None })
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.instruction_entry_upsert_classified empty (entry 1))
       = Some "no such table: instruction_entry"
    && msg_of
         (Duck_domain.instruction_entry_copy_session_classified empty
            ~parent_id:"a" ~child_id:"b" ~now_ms:1L)
       = Some "no such table: instruction_entry"
    && msg_of
         (Duck_domain.instruction_state_advance_classified empty "s" 1)
       = Some "no such table: instruction_state"
    && msg_of
         (Duck_domain.instruction_blob_put_classified empty
            { Duck_domain.ib_hash = "h"; ib_value = None })
       = Some "no such table: instruction_blob");
  check "plain no-table shapes unchanged (copy Ok ())"
    (Duck_domain.instruction_entry_copy_session empty ~parent_id:"a"
       ~child_id:"b" ~now_ms:1L
     = Ok ()
    && Duck_domain.instruction_entry_upsert empty (entry 1)
       = Error "no such table: instruction_entry"
    && Duck_domain.instruction_state_advance empty "s" 1
       = Error "no such table: instruction_state"
    && Duck_domain.instruction_blob_put empty
         { Duck_domain.ib_hash = "h"; ib_value = None }
       = Error "no such table: instruction_blob");

  (* ---- other: cell bound and FK refusal, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let over =
    Duck_domain.instruction_entry_upsert_classified db
      { (entry 1) with ie_key = "big"; ie_value = Some big }
  in
  check "cell bound = other, message = plain, nothing written"
    (kind_of over = Some Duck_db.Other_error
    && msg_of over = Some "cell over 16777216 bytes"
    && Duck_domain.instruction_entry_upsert db
         { (entry 1) with ie_key = "big"; ie_value = Some big }
       = Error "cell over 16777216 bytes"
    && Duck_domain.instruction_entry_get db "ses00001" "big" = None
    && kind_of
         (Duck_domain.instruction_blob_put_classified db
            { Duck_domain.ib_hash = "big"; ib_value = Some big })
       = Some Duck_db.Other_error);
  let fk =
    Duck_domain.instruction_entry_copy_session_classified db
      ~parent_id:"ses00001" ~child_id:"missing" ~now_ms:1L
  in
  check "FK refusal = other, message = plain, nothing copied"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.instruction_entry_copy_session db ~parent_id:"ses00001"
         ~child_id:"missing" ~now_ms:1L
       = Error (Option.get (msg_of fk))
    && Duck_db.table_row_count db "instruction_entry" = 200
    && kind_of
         (Duck_domain.instruction_state_save_current_classified db "missing"
            "v")
       = Some Duck_db.Other_error);

  (* ---- corrupt: twins refuse, plain shapes pinned ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f p
  in
  corrupt_case "ieval00042" "corrupt_entry" (fun p ->
      let db = die (Duck_db.load p) in
      let up = Duck_domain.instruction_entry_upsert_classified db (entry 42) in
      check "corrupt entry: upsert/insert_ignore/copy/delete = corrupt"
        (kind_of up = Some Duck_db.Corrupt_file
        && msg_of up
           = Some "corrupt db file: segment chunk checksum mismatch"
        && kind_of
             (Duck_domain.instruction_entry_insert_ignore_classified db
                (entry 42))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.instruction_entry_copy_session_classified db
                ~parent_id:"ses00001" ~child_id:"ses00002" ~now_ms:1L)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.instruction_entry_delete_session_classified db
                "ses00001")
           = Some Duck_db.Corrupt_file
        && Duck_db.table_row_count db "instruction_entry" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt entry: plain copy still Ok 0 rows (pinned)"
        (Duck_domain.instruction_entry_copy_session db
           ~parent_id:"ses00001" ~child_id:"ses00002" ~now_ms:1L
         = Ok ()
        && Duck_domain.instruction_entry_list db "ses00002" = []
        && Duck_db.table_row_count db "instruction_entry" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt entry: plain upsert still duplicates (pinned)"
        (Duck_domain.instruction_entry_upsert db (entry 42) = Ok ()
        && Duck_db.table_row_count db "instruction_entry" = 201);
      let db = die (Duck_db.load p) in
      check "corrupt entry: plain insert_ignore duplicates (pinned)"
        (Duck_domain.instruction_entry_insert_ignore db (entry 42) = Ok ()
        && Duck_db.table_row_count db "instruction_entry" = 201
        && Duck_domain.instruction_entry_delete_session db "ses00001"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "iscur00042" "corrupt_state" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt state: save/advance/insert_ignore/delete = corrupt"
        (kind_of
           (Duck_domain.instruction_state_save_current_classified db
              "ses00042" "newcur")
         = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.instruction_state_advance_classified db "ses00042"
                10)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.instruction_state_insert_ignore_classified db
                { Duck_domain.is_session_id = "ses00042"; is_epoch_start = 0;
                  is_through_seq = 0; is_initial = "x";
                  is_current = "x" })
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.instruction_state_delete_session_classified db
                "ses00042")
           = Some Duck_db.Corrupt_file
        && Duck_db.table_row_count db "instruction_state" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt state: plain save_current duplicates (pinned)"
        (Duck_domain.instruction_state_save_current db "ses00042" "newcur"
         = Ok ()
        && Duck_db.table_row_count db "instruction_state" = 201);
      let db = die (Duck_db.load p) in
      check "corrupt state: plain insert_ignore duplicates (pinned)"
        (Duck_domain.instruction_state_insert_ignore db
           { Duck_domain.is_session_id = "ses00042"; is_epoch_start = 0;
             is_through_seq = 0; is_initial = "x"; is_current = "x" }
         = Ok ()
        && Duck_db.table_row_count db "instruction_state" = 201
        && Duck_domain.instruction_state_advance db "ses00042" 10
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "ibval00042" "corrupt_blob" (fun p ->
      let db = die (Duck_db.load p) in
      let put =
        Duck_domain.instruction_blob_put_classified db
          { Duck_domain.ib_hash = "hash00042"; ib_value = Some "new" }
      in
      check "corrupt blob: put = corrupt, nothing written"
        (kind_of put = Some Duck_db.Corrupt_file
        && msg_of put
           = Some "corrupt db file: segment chunk checksum mismatch"
        && Duck_db.table_row_count db "instruction_blob" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt blob: plain put still duplicates (pinned)"
        (Duck_domain.instruction_blob_put db
           { Duck_domain.ib_hash = "hash00042"; ib_value = Some "new" }
         = Ok ()
        && Duck_db.table_row_count db "instruction_blob" = 201));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let copy =
    Duck_domain.instruction_entry_copy_session_classified db
      ~parent_id:"ses00001" ~child_id:"ses00002" ~now_ms:1L
  in
  check "deleted base writes = io, twins write nothing"
    (kind_of copy = Some Duck_db.Io_error
    && msg_of copy = Some "load: No such file or directory"
    && kind_of (Duck_domain.instruction_entry_upsert_classified db (entry 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.instruction_entry_delete_session_classified db
            "ses00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.instruction_state_save_current_classified db "ses00042"
            "newcur")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.instruction_state_advance_classified db "ses00042" 10)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.instruction_blob_put_classified db
            { Duck_domain.ib_hash = "hash00042"; ib_value = Some "new" })
       = Some Duck_db.Io_error
    && Duck_db.table_row_count db "instruction_entry" = 200
    && Duck_db.table_row_count db "instruction_state" = 200
    && Duck_db.table_row_count db "instruction_blob" = 200);
  check "deleted base: plain copy Ok 0, blob_put duplicates (pinned)"
    (Duck_domain.instruction_entry_copy_session db ~parent_id:"ses00001"
       ~child_id:"ses00002" ~now_ms:1L
     = Ok ()
    && Duck_domain.instruction_blob_put db
         { Duck_domain.ib_hash = "hash00042"; ib_value = Some "new" }
       = Ok ()
    && Duck_db.table_row_count db "instruction_blob" = 201
    && Duck_domain.instruction_entry_upsert db (entry 42)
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
  check "replaced base copy/upsert/blob_put_classified = other"
    (kind_of
       (Duck_domain.instruction_entry_copy_session_classified db
          ~parent_id:"ses00001" ~child_id:"ses00002" ~now_ms:1L)
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.instruction_entry_upsert_classified db (entry 42))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.instruction_blob_put_classified db
            { Duck_domain.ib_hash = "hash00042"; ib_value = Some "new" })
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
                 Duck_domain.instruction_entry_upsert_classified db
                   { (entry i) with
                     ie_key = Printf.sprintf "thr%dkey%03d" t i }
               with
               | Ok () -> ()
               | Error _ -> incr errors);
              match
                Duck_domain.instruction_blob_put_classified db
                  { Duck_domain.ib_hash =
                      Printf.sprintf "thr%dhash%03d" t i;
                    ib_value = Some "v" }
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified entry_upsert+blob_put hammer"
    (!errors = 0
    && Duck_db.table_row_count db "instruction_entry" = 600
    && Duck_db.table_row_count db "instruction_blob" = 600);

  Printf.printf "phase96: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

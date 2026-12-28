(* Phase 98: session_message domain-write classified errors.

   Two plain writes swallow their internal reads and act on
   the empty answer.  [session_message_insert] builds its
   duplicate checks on the swallowing index/scan: on a
   corrupt message segment it blind-inserts a duplicate id
   and a duplicate (session_id, seq) row (200 -> 202).
   [session_message_append] is defended by the covering-meta
   path when both index segments are persisted (duplicate
   refused, next seq still 201 on the same corrupt fixture),
   but with no meta path its fallback index build swallows
   the corruption and appends a duplicate id at seq 0 -- a
   seq reset.  The other four writes (insert_unchecked /
   update / delete / delete_session) answered corrupt / io /
   shape refusals as indistinguishable bare strings.

   This phase adds [_classified] twins for all six
   session_message writes.  Kind at the raise site,
   historical message verbatim.  Plain append/insert keep
   their exact historical behaviour, swallowing included --
   the twins are the safe shape: they refuse on a failed
   internal read and write nothing.  The append twin keeps
   the meta path's phase-29 visibility (covering metadata
   does not read row bytes), pinned below.  This test pins
   both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase98.exe
     _build/default/test/test_duck_phase98.exe *)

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

let msg i seq =
  { Duck_db.sm_id = Printf.sprintf "msg%05d" i;
    sm_session_id = "ses00001"; sm_type = "user"; sm_seq = seq;
    sm_created = Int64.of_int i; sm_updated = Int64.of_int i;
    sm_data = Printf.sprintf "msgbody%05d" i }

let seed ~indexes path =
  let db = Duck_db.open_db () in
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_message_init db);
  let cells =
    List.init 37 (fun j ->
        match j with
        | 0 -> Duck_db.Text "ses00001"
        | 9 -> Duck_db.Text "sestitle00001"
        | _ -> Duck_db.Null)
  in
  die (Duck_domain.session_v2_upsert db cells);
  for i = 1 to 200 do
    die (Duck_domain.session_message_insert_unchecked db (msg i i))
  done;
  if indexes then begin
    die (Duck_db.create_index db "session_v2" "id");
    die (Duck_db.create_index db "session_message" "id");
    die (Duck_db.create_index db "session_message" "session_id")
  end;
  die (Duck_db.save db path)

let append db id =
  Duck_domain.session_message_append_classified db ~id
    ~session_id:"ses00001" ~type_:"user" ~created:9999L
    ~data:"newbody"

let () =
  let dir = temp_dir "duck_phase98" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed ~indexes:true clean;
  let clean_data = read_file clean in
  let clean_noidx = at "clean_noidx.duck" in
  seed ~indexes:false clean_noidx;
  let clean_noidx_data = read_file clean_noidx in
  let load_clean () = die (Duck_db.load clean) in
  let rows db = Duck_db.table_row_count db "session_message" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  let dup = append db "msg00042" in
  check "append_classified success + dup id other, message = plain"
    (append db "msg00201" = Ok 201
    && rows db = 201
    && kind_of dup = Some Duck_db.Other_error
    && msg_of dup = Some "session_message id exists: msg00042"
    && Duck_domain.session_message_append db ~id:"msg00042"
         ~session_id:"ses00001" ~type_:"user" ~created:9999L
         ~data:"dupbody"
       = Error "session_message id exists: msg00042"
    && rows db = 201);
  let db = load_clean () in
  let dup_id = Duck_domain.session_message_insert_classified db (msg 42 999) in
  let dup_seq =
    Duck_domain.session_message_insert_classified db
      { (msg 201 42) with sm_data = "seqdup" }
  in
  check "insert_classified success + dup id/seq other, message = plain"
    (Duck_domain.session_message_insert_classified db (msg 201 201)
     = Ok ()
    && rows db = 201
    && kind_of dup_id = Some Duck_db.Other_error
    && msg_of dup_id = Some "session_message id exists: msg00042"
    && kind_of dup_seq = Some Duck_db.Other_error
    && msg_of dup_seq
       = Some "session_message (session_id, seq) exists"
    && Duck_domain.session_message_insert db (msg 42 999)
       = Error "session_message id exists: msg00042"
    && Duck_domain.session_message_insert db
         { (msg 202 42) with sm_data = "seqdup" }
       = Error "session_message (session_id, seq) exists"
    && rows db = 201);
  let db = load_clean () in
  check "insert_unchecked/update/delete_classified success"
    (Duck_domain.session_message_insert_unchecked_classified db
       (msg 201 201)
     = Ok ()
    && Duck_domain.session_message_update_classified db
         ~session_id:"ses00001" ~id:"msg00042" ~type_:"user"
         ~updated:9999L ~data:"upd-body"
       = Ok true
    && (match Duck_domain.session_message_get db "msg00042" with
        | Some r -> r.sm_data = "upd-body" && r.sm_updated = 9999L
        | None -> false)
    && Duck_domain.session_message_update_classified db
         ~session_id:"ses00001" ~id:"msg99999" ~type_:"user"
         ~updated:9999L ~data:"upd-body"
       = Ok false
    && Duck_domain.session_message_delete_classified db "msg00201"
       = Ok true
    && Duck_domain.session_message_delete_classified db "msg00201"
       = Ok false
    && rows db = 200);
  let db = load_clean () in
  check "delete_session_classified success"
    (Duck_domain.session_message_delete_session_classified db "ses00001"
     = Ok 200
    && rows db = 0
    && Duck_domain.session_message_delete_session_classified db "ses00001"
       = Ok 0);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let empty = Duck_db.open_db () in
  check "all six writes no table = other"
    (kind_of (append empty "msg00001") = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_message_insert_classified empty (msg 1 1))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_message_insert_unchecked_classified empty
            (msg 1 1))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_message_update_classified empty
            ~session_id:"ses00001" ~id:"msg00001" ~type_:"user"
            ~updated:1L ~data:"x")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_message_delete_classified empty "msg00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_message_delete_session_classified empty
            "ses00001")
       = Some Duck_db.Other_error
    && msg_of (append empty "msg00001")
       = Some "no such table: session_message"
    && msg_of (Duck_domain.session_message_insert_classified empty (msg 1 1))
       = Some "no such table: session_message"
    && msg_of (Duck_domain.session_message_delete_classified empty "msg00001")
       = Some "no such table: session_message");
  check "plain no-table shapes unchanged"
    (Duck_domain.session_message_append empty ~id:"msg00001"
       ~session_id:"ses00001" ~type_:"user" ~created:1L ~data:"x"
     = Error "no such table: session_message"
    && Duck_domain.session_message_insert empty (msg 1 1)
       = Error "no such table: session_message"
    && Duck_domain.session_message_insert_unchecked empty (msg 1 1)
       = Error "no such table: session_message"
    && Duck_domain.session_message_update empty ~session_id:"ses00001"
         ~id:"msg00001" ~type_:"user" ~updated:1L ~data:"x"
       = Error "no such table: session_message"
    && Duck_domain.session_message_delete empty "msg00001"
       = Error "no such table: session_message"
    && Duck_domain.session_message_delete_session empty "ses00001"
       = Error "no such table: session_message");

  (* ---- other: cell bound and FK, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let over =
    Duck_domain.session_message_append_classified db ~id:"msg00201"
      ~session_id:"ses00001" ~type_:"user" ~created:1L ~data:big
  in
  check "cell bound = other, message = plain, nothing written"
    (kind_of over = Some Duck_db.Other_error
    && msg_of over = Some "cell over 16777216 bytes"
    && Duck_domain.session_message_append db ~id:"msg00201"
         ~session_id:"ses00001" ~type_:"user" ~created:1L ~data:big
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.session_message_insert_classified db
            { (msg 201 201) with sm_data = big })
       = Some Duck_db.Other_error
    && rows db = 200);
  let db = load_clean () in
  let fk =
    Duck_domain.session_message_append_classified db ~id:"msg00201"
      ~session_id:"ses99999" ~type_:"user" ~created:1L ~data:"x"
  in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.session_message_append db ~id:"msg00201"
         ~session_id:"ses99999" ~type_:"user" ~created:1L ~data:"x"
       = Error (Option.get (msg_of fk))
    && rows db = 200);

  (* ---- corrupt, persisted indexes: insert scan refuses,
     append meta path keeps phase-29 visibility ---- *)
  let corrupt_case data name f =
    match find_sub data "msgbody00042" with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip data (pos + 11));
        f p
  in
  corrupt_case clean_data "corrupt_idx" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt idx: insert/update/delete/delete_session = corrupt"
        (kind_of (Duck_domain.session_message_insert_classified db (msg 42 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.session_message_insert_classified db (msg 42 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of
             (Duck_domain.session_message_update_classified db
                ~session_id:"ses00001" ~id:"msg00042" ~type_:"user"
                ~updated:9999L ~data:"upd")
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_message_delete_classified db "msg00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.session_message_delete_session_classified db
                "ses00001")
           = Some Duck_db.Corrupt_file
        && rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt idx: append meta dup refused, new seq 201 (pinned)"
        (kind_of (append db "msg00042") = Some Duck_db.Other_error
        && msg_of (append db "msg00042")
           = Some "session_message id exists: msg00042"
        && append db "msg00201" = Ok 201
        && rows db = 201);
      let db = die (Duck_db.load p) in
      check "corrupt idx: plain insert still duplicates id+seq (pinned)"
        (Duck_domain.session_message_insert db (msg 42 42) = Ok ()
        && Duck_domain.session_message_insert db
             { (msg 201 42) with sm_data = "seqdup" }
           = Ok ()
        && rows db = 202
        && Duck_domain.session_message_update db ~session_id:"ses00001"
             ~id:"msg00042" ~type_:"user" ~updated:9999L ~data:"upd"
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- corrupt, no index segments: append scan refuses ---- *)
  corrupt_case clean_noidx_data "corrupt_noidx" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt noidx: append/insert = corrupt, zero write"
        (kind_of (append db "msg00042") = Some Duck_db.Corrupt_file
        && kind_of (append db "msg00201") = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.session_message_insert_classified db (msg 42 42))
           = Some Duck_db.Corrupt_file
        && msg_of (append db "msg00201")
           = Some "corrupt db file: frame checksum mismatch"
        && rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt noidx: plain append dup at seq 0 (pinned)"
        (Duck_domain.session_message_append db ~id:"msg00042"
           ~session_id:"ses00001" ~type_:"user" ~created:9999L
           ~data:"dupbody"
         = Ok 0
        && rows db = 201);
      let db = die (Duck_db.load p) in
      check "corrupt noidx: plain append new at seq 0 (pinned)"
        (Duck_domain.session_message_append db ~id:"msg00201"
           ~session_id:"ses00001" ~type_:"user" ~created:9999L
           ~data:"newbody"
         = Ok 0
        && rows db = 201));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let app = append db "msg00201" in
  check "deleted base writes = io, twins write nothing"
    (kind_of app = Some Duck_db.Io_error
    && msg_of app = Some "load: No such file or directory"
    && kind_of (Duck_domain.session_message_insert_classified db (msg 201 201))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_message_insert_unchecked_classified db
            (msg 201 201))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_message_update_classified db
            ~session_id:"ses00001" ~id:"msg00042" ~type_:"user"
            ~updated:9999L ~data:"upd")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_message_delete_classified db "msg00042")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_message_delete_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && rows db = 200);
  check "deleted base: plain shapes bare strings (pinned)"
    (Duck_domain.session_message_append db ~id:"msg00201"
       ~session_id:"ses00001" ~type_:"user" ~created:9999L
       ~data:"newbody"
     = Error "load: No such file or directory"
    && Duck_domain.session_message_insert db (msg 201 201)
       = Error "load: No such file or directory"
    && Duck_domain.session_message_delete db "msg00042"
       = Error "load: No such file or directory"
    && rows db = 200);

  (* ---- other: base file replaced under us ---- *)
  let p = at "replaced.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  let other = at "other.duck" in
  seed ~indexes:true other;
  (* phase 288: identical-copy rename rebinds
     (phase 287/288); refusal pin uses different
     content, same size, middle byte flipped *)
  let other_data = read_file other in
  write_file other
    (flip other_data (String.length other_data / 2));
  Unix.rename other p;
  check "replaced base append/insert_classified = other"
    (kind_of (append db "msg00201") = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_message_insert_classified db (msg 201 201))
       = Some Duck_db.Other_error
    && rows db = 200);

  (* ---- threads: classified appends under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let seqs = Array.make 400 (-1) in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              match
                Duck_domain.session_message_append_classified db
                  ~id:(Printf.sprintf "thr%dmsg%03d" t i)
                  ~session_id:"ses00001" ~type_:"user"
                  ~created:9999L ~data:"thrbody"
              with
              | Ok seq -> seqs.((t * 100) + i - 1) <- seq
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  let sorted = Array.copy seqs in
  Array.sort compare sorted;
  check "4-thread classified append hammer, seqs 201..600 unique"
    (!errors = 0
    && rows db = 600
    && sorted = Array.init 400 (fun i -> 201 + i));

  Printf.printf "phase98: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

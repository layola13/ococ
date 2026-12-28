(* Phase 104: session_part domain-write classified errors
   (7 write twins) + the p15_insert classified core.

   [session_part_insert_unchecked] appends to the lazy
   overlay without materializing its own table: on a
   corrupt segment it answers Ok and blind-appends a
   duplicate PK.  [session_part_replace_message] counts
   old rows through the swallowing list getter (corrupt
   reads as 0 old rows; the delete step then refuses as a
   bare string).  The other five writes answer corrupt /
   io / no-table refusals as indistinguishable bare
   strings, and [p15_insert] was the last string-only p15
   core under them.

   This phase adds [_classified] twins for all seven
   writes plus [p15_insert_classified].  Kind at the raise
   site, historical message verbatim.  Plain forms keep
   their exact historical behaviour, swallowing included
   -- the twins are the safe shape: they materialize /
   read classified first, refuse, and write nothing.
   This test pins both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase104.exe
     _build/default/test/test_duck_phase104.exe *)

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

let part i =
  { Duck_domain.sp_message_id = "msg00001"; sp_session_id = "ses00001";
    sp_ordinal = i; sp_type = "text"; sp_call_id = None;
    sp_created = Int64.of_int i; sp_updated = Int64.of_int i;
    sp_data = Printf.sprintf "prt%05d" i }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_message_init db);
  die (Duck_domain.session_part_init db);
  die (Duck_domain.project_ensure db ~id:"prj00001" ~worktree:"/wt" ~now_ms:1L);
  die
    (Duck_domain.session_v2_upsert db
       (List.init 37 (fun j ->
            match j with
            | 0 -> Duck_db.Text "ses00001"
            | 1 -> Duck_db.Text "prj00001"
            | 9 -> Duck_db.Text "sestitle00001"
            | 27 -> Duck_db.Int 1L
            | 28 -> Duck_db.Int 1L
            | _ -> Duck_db.Null)));
  die
    (Duck_domain.session_message_insert db
       { Duck_db.sm_id = "msg00001"; sm_session_id = "ses00001";
         sm_type = "user"; sm_seq = 1; sm_created = 1L; sm_updated = 1L;
         sm_data = "msgdata00001" });
  for i = 1 to 200 do die (Duck_domain.session_part_insert db (part i)) done;
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase104" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in
  let rows db = Duck_db.table_row_count db "session_part" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "seven twins success"
    (Duck_domain.session_part_insert_classified db (part 201) = Ok ()
    && rows db = 201
    && kind_of (Duck_domain.session_part_insert_classified db (part 42))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_part_insert_classified db (part 42))
       = Some
           "UNIQUE constraint failed: session_part.message_id, \
            session_part.ordinal"
    && Duck_domain.session_part_insert db (part 42)
       = Error
           "UNIQUE constraint failed: session_part.message_id, \
            session_part.ordinal"
    && rows db = 201
    && Duck_domain.session_part_insert_unchecked_classified db (part 202)
       = Ok ()
    && rows db = 202
    && Duck_domain.session_part_put_classified db
         { (part 42) with sp_data = "renamed42" }
       = Ok ()
    && rows db = 202
    && (match Duck_domain.session_part_get db "msg00001" 42 with
        | Some r -> r.sp_data = "renamed42"
        | None -> false)
    && Duck_domain.session_part_delete_classified db "msg00001" 202 = Ok true
    && Duck_domain.session_part_delete_classified db "msg00001" 202 = Ok false
    && rows db = 201
    && Duck_domain.session_part_replace_message_classified db
         ~message_id:"msg00001" [ part 1; part 2; part 3 ]
       = Ok ()
    && rows db = 3
    && List.length (Duck_domain.session_part_list_message db "msg00001") = 3
    && Duck_domain.session_part_delete_message_classified db "msg00001"
       = Ok 3
    && rows db = 0
    && Duck_domain.session_part_insert_classified db (part 1) = Ok ()
    && Duck_domain.session_part_delete_session_classified db "ses00001"
       = Ok 1
    && rows db = 0);

  (* ---- other: no such table (plain shapes unchanged;
     replace validates FK parents first, as before) ---- *)
  let e = Duck_db.open_db () in
  check "seven writes no table = other"
    (kind_of (Duck_domain.session_part_insert_classified e (part 1))
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_part_insert_classified e (part 1))
       = Some "no such table: session_part"
    && kind_of (Duck_domain.session_part_insert_unchecked_classified e (part 1))
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.session_part_insert_unchecked_classified e (part 1))
       = Some "no such table: session_part"
    && kind_of (Duck_domain.session_part_put_classified e (part 1))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_delete_classified e "msg00001" 1)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_delete_message_classified e "msg00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_delete_session_classified e "ses00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_part_replace_message_classified e
            ~message_id:"msg00001" [ part 1 ])
       = Some Duck_db.Other_error
    && msg_of
         (Duck_domain.session_part_replace_message_classified e
            ~message_id:"msg00001" [ part 1 ])
       = Some
           "FOREIGN KEY constraint failed: session_part.message_id -> \
            session_message");
  check "plain no-table shapes unchanged"
    (Duck_domain.session_part_insert e (part 1)
     = Error "no such table: session_part"
    && Duck_domain.session_part_insert_unchecked e (part 1)
       = Error "no such table: session_part"
    && Duck_domain.session_part_put e (part 1)
       = Error "no such table: session_part"
    && Duck_domain.session_part_delete e "msg00001" 1
       = Error "no such table: session_part"
    && Duck_domain.session_part_delete_message e "msg00001"
       = Error "no such table: session_part"
    && Duck_domain.session_part_delete_session e "ses00001"
       = Error "no such table: session_part"
    && Duck_domain.session_part_replace_message e ~message_id:"msg00001"
         [ part 1 ]
       = Error
           "FOREIGN KEY constraint failed: session_part.message_id -> \
            session_message");

  (* ---- other: cell bound / FK / mismatch, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  check "cell bound = other, message = plain, nothing written"
    (kind_of
       (Duck_domain.session_part_insert_classified db
          { (part 201) with sp_data = big })
     = Some Duck_db.Other_error
    && Duck_domain.session_part_insert db { (part 201) with sp_data = big }
       = Error "cell over 16777216 bytes"
    && kind_of
         (Duck_domain.session_part_insert_unchecked_classified db
            { (part 201) with sp_data = big })
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_part_replace_message_classified db
            ~message_id:"msg00001" [ { (part 1) with sp_data = big } ])
       = Some Duck_db.Other_error
    && rows db = 200);
  let db = load_clean () in
  let fk =
    Duck_domain.session_part_insert_classified db
      { (part 201) with sp_message_id = "msg99999" }
  in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.session_part_insert db
         { (part 201) with sp_message_id = "msg99999" }
       = Error (Option.get (msg_of fk))
    && kind_of
         (Duck_domain.session_part_replace_message_classified db
            ~message_id:"msg00001"
            [ { (part 1) with sp_session_id = "ses99999" } ])
       = Some Duck_db.Other_error
    && rows db = 200);
  let db = load_clean () in
  check "replace mismatch/dup ordinal = other, message = plain"
    (kind_of
       (Duck_domain.session_part_replace_message_classified db
          ~message_id:"msg00001"
          [ { (part 1) with sp_message_id = "msg00002" } ])
     = Some Duck_db.Other_error
    && msg_of
         (Duck_domain.session_part_replace_message_classified db
            ~message_id:"msg00001"
            [ { (part 1) with sp_message_id = "msg00002" } ])
       = Some "session_part row message_id mismatch"
    && Duck_domain.session_part_replace_message db ~message_id:"msg00001"
         [ { (part 1) with sp_message_id = "msg00002" } ]
       = Error "session_part row message_id mismatch"
    && kind_of
         (Duck_domain.session_part_replace_message_classified db
            ~message_id:"msg00001" [ part 1; part 1 ])
       = Some Duck_db.Other_error
    && Duck_domain.session_part_replace_message db ~message_id:"msg00001"
         [ part 1; part 1 ]
       = Error
           "UNIQUE constraint failed: session_part.message_id, \
            session_part.ordinal"
    && rows db = 200);

  (* ---- corrupt segment ---- *)
  (match find_sub clean_data "prt00042" with
   | None -> check "corrupt fixture locates row" false
   | Some pos ->
       let p = at "corrupt.duck" in
       write_file p (flip clean_data (pos + 5));
       let db = die (Duck_db.load p) in
       check "corrupt: seven twins = corrupt, zero write"
         (kind_of (Duck_domain.session_part_insert_classified db (part 42))
          = Some Duck_db.Corrupt_file
         && msg_of (Duck_domain.session_part_insert_classified db (part 42))
            = Some "corrupt db file: frame checksum mismatch"
         && kind_of
              (Duck_domain.session_part_insert_unchecked_classified db
                 (part 42))
            = Some Duck_db.Corrupt_file
         && kind_of (Duck_domain.session_part_put_classified db (part 42))
            = Some Duck_db.Corrupt_file
         && kind_of
              (Duck_domain.session_part_delete_classified db "msg00001" 42)
            = Some Duck_db.Corrupt_file
         && kind_of
              (Duck_domain.session_part_delete_message_classified db
                 "msg00001")
            = Some Duck_db.Corrupt_file
         && kind_of
              (Duck_domain.session_part_delete_session_classified db
                 "ses00001")
            = Some Duck_db.Corrupt_file
         && kind_of
              (Duck_domain.session_part_replace_message_classified db
                 ~message_id:"msg00001" [ part 1; part 2 ])
            = Some Duck_db.Corrupt_file
         && rows db = 200);
       let db = die (Duck_db.load p) in
       check "corrupt: plain unchecked blind-Ok, rest bare (pinned)"
         (Duck_domain.session_part_insert_unchecked db (part 42) = Ok ()
         && Duck_domain.session_part_insert db (part 42)
            = Error "corrupt db file: frame checksum mismatch"
         && Duck_domain.session_part_put db (part 42)
            = Error "corrupt db file: frame checksum mismatch"
         && Duck_domain.session_part_delete db "msg00001" 42
            = Error "corrupt db file: frame checksum mismatch"
         && Duck_domain.session_part_delete_message db "msg00001"
            = Error "corrupt db file: frame checksum mismatch"
         && Duck_domain.session_part_delete_session db "ses00001"
            = Error "corrupt db file: frame checksum mismatch"
         && Duck_domain.session_part_replace_message db
              ~message_id:"msg00001" [ part 1; part 2 ]
            = Error "corrupt db file: frame checksum mismatch"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: seven twins = io, zero write"
    (kind_of (Duck_domain.session_part_insert_classified db (part 42))
     = Some Duck_db.Io_error
    && msg_of (Duck_domain.session_part_insert_classified db (part 42))
       = Some "load: No such file or directory"
    && kind_of
         (Duck_domain.session_part_insert_unchecked_classified db (part 42))
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_part_put_classified db (part 42))
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.session_part_delete_classified db "msg00001" 42)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_part_delete_message_classified db "msg00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_part_delete_session_classified db "ses00001")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.session_part_replace_message_classified db
            ~message_id:"msg00001" [ part 1; part 2 ])
       = Some Duck_db.Io_error
    && rows db = 200);
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain seven bare io (pinned)"
    (Duck_domain.session_part_insert db (part 42)
     = Error "load: No such file or directory"
    && Duck_domain.session_part_insert_unchecked db (part 42)
       = Error "load: No such file or directory"
    && Duck_domain.session_part_put db (part 42)
       = Error "load: No such file or directory"
    && Duck_domain.session_part_delete db "msg00001" 42
       = Error "load: No such file or directory"
    && Duck_domain.session_part_delete_message db "msg00001"
       = Error "load: No such file or directory"
    && Duck_domain.session_part_delete_session db "ses00001"
       = Error "load: No such file or directory"
    && Duck_domain.session_part_replace_message db ~message_id:"msg00001"
         [ part 1; part 2 ]
       = Error "load: No such file or directory"
    && rows db = 200);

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
  check "replaced base: seven twins = other, zero write"
    (kind_of (Duck_domain.session_part_insert_classified db (part 42))
     = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_part_insert_unchecked_classified db (part 42))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_put_classified db (part 42))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.session_part_delete_classified db "msg00001" 42)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_part_delete_message_classified db "msg00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_part_delete_session_classified db "ses00001")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.session_part_replace_message_classified db
            ~message_id:"msg00001" [ part 1; part 2 ])
       = Some Duck_db.Other_error
    && rows db = 200);

  (* ---- threads: classified insert under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 100 do
              let n = 1000 + (t * 100) + i in
              match
                Duck_domain.session_part_insert_classified db (part n)
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified session_part_insert hammer clean"
    (!errors = 0 && rows db = 600);

  Printf.printf "phase104: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

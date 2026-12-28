(* Phase 101: permission / event_sequence domain-write
   classified errors.

   Seven plain writes answer corrupt / io / no-table
   refusals as indistinguishable bare strings;
   [event_sequence_release] swallows the read failure into
   [Ok false] -- corrupt segment, missing table and deleted
   base all read as "not our claim".  claim/append/upsert
   probe through the swallowing getter and are only stopped
   from resetting seq / stealing the claim by
   [event_sequence_put] materializing first, again as a
   bare string; append's foreign-owner refusal has the
   same shape as a corrupt file.

   This phase adds [_classified] twins for all eight
   writes.  Kind at the raise site, historical message
   verbatim.  Plain forms keep their exact historical
   behaviour, swallowing included -- the twins are the safe
   shape: they refuse on a failed internal read and write
   nothing.  This test pins both shapes.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase101.exe
     _build/default/test/test_duck_phase101.exe *)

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

let perm i =
  { Duck_domain.p_id = Printf.sprintf "perm%05d" i; p_project_id = "prj00001";
    p_action = "allow"; p_resource = Printf.sprintf "permres%05d" i;
    p_created = Int64.of_int i; p_updated = Int64.of_int i }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die (Duck_domain.permission_init db);
  die (Duck_db.event_sequence_init db);
  die (Duck_domain.project_ensure db ~id:"prj00001" ~worktree:"/wt" ~now_ms:1L);
  for i = 1 to 200 do die (Duck_domain.permission_insert_ignore db (perm i)) done;
  for i = 1 to 200 do
    die
      (Duck_db.event_sequence_put db (Printf.sprintf "agg%05d" i) i
         (Some (Printf.sprintf "own%05d" i)))
  done;
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase101" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in
  let perm_rows db = Duck_db.table_row_count db "permission" in
  let es_rows db = Duck_db.table_row_count db "event_sequence" in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "permission insert_ignore/update/delete_classified success"
    (Duck_domain.permission_insert_ignore_classified db (perm 201) = Ok ()
    && perm_rows db = 201
    && Duck_domain.permission_insert_ignore_classified db
         { (perm 42) with p_resource = "changed" }
       = Ok ()
    && perm_rows db = 201
    && (match
          List.find_opt
            (fun r -> r.Duck_domain.p_id = "perm00042")
            (Duck_domain.permission_list db "prj00001")
        with
        | Some r -> r.p_resource = "permres00042"
        | None -> false)
    && Duck_domain.permission_update_classified db ~id:"perm00042"
         ~action:"deny" ~resource:"r2" ~now_ms:9999L
       = Ok ()
    && (match
          List.find_opt
            (fun r -> r.Duck_domain.p_id = "perm00042")
            (Duck_domain.permission_list db "prj00001")
        with
        | Some r ->
            r.p_action = "deny" && r.p_resource = "r2"
            && r.p_created = 42L && r.p_updated = 9999L
        | None -> false)
    && Duck_domain.permission_delete_classified db "perm00201" = Ok 1
    && Duck_domain.permission_delete_classified db "perm00201" = Ok 0
    && perm_rows db = 200);
  let db = load_clean () in
  check "event_sequence put/claim/append/release/upsert_classified success"
    (Duck_db.event_sequence_put_classified db "agg00201" 5 (Some "o1")
     = Ok ()
    && Duck_db.event_sequence_get db "agg00201" = Some (5, Some "o1")
    && Duck_db.event_sequence_put_classified db "agg00201" 6 None = Ok ()
    && Duck_db.event_sequence_get db "agg00201" = Some (6, None)
    && Duck_db.event_sequence_claim_classified db "agg00201" "me" = Ok true
    && Duck_db.event_sequence_get db "agg00201" = Some (6, Some "me")
    && Duck_db.event_sequence_claim_classified db "agg00201" "other"
       = Ok false
    && Duck_db.event_sequence_claim_classified db "agg00201" "me" = Ok true
    && Duck_db.event_sequence_claim_classified db "agg00202" "me" = Ok true
    && Duck_db.event_sequence_get db "agg00202" = Some (-1, Some "me")
    && Duck_db.event_sequence_append_classified db "agg00042"
         (Some "own00042")
       = Ok 43
    && kind_of
         (Duck_db.event_sequence_append_classified db "agg00042"
            (Some "intruder"))
       = Some Duck_db.Other_error
    && msg_of
         (Duck_db.event_sequence_append_classified db "agg00042"
            (Some "intruder"))
       = Some "event_sequence owned by own00042"
    && Duck_db.event_sequence_append db "agg00042" (Some "intruder")
       = Error "event_sequence owned by own00042"
    && Duck_db.event_sequence_append_classified db "agg00042" None = Ok 44
    && Duck_db.event_sequence_get db "agg00042" = Some (44, Some "own00042")
    && Duck_db.event_sequence_append_classified db "agg00203" None = Ok 0
    && Duck_db.event_sequence_release_classified db "agg00042" "wrong"
       = Ok false
    && Duck_db.event_sequence_release_classified db "agg00042" "own00042"
       = Ok true
    && Duck_db.event_sequence_get db "agg00042" = Some (44, None)
    && Duck_db.event_sequence_upsert_classified db "agg00042" 10
         ~only_raise:true
       = Ok ()
    && Duck_db.event_sequence_get db "agg00042" = Some (44, None)
    && Duck_db.event_sequence_upsert_classified db "agg00042" 50
         ~only_raise:true
       = Ok ()
    && Duck_db.event_sequence_get db "agg00042" = Some (50, None)
    && Duck_db.event_sequence_upsert_classified db "agg00042" 3
         ~only_raise:false
       = Ok ()
    && Duck_db.event_sequence_get db "agg00042" = Some (3, None)
    && es_rows db = 203);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let e = Duck_db.open_db () in
  check "all eight writes no table = other"
    (kind_of (Duck_domain.permission_insert_ignore_classified e (perm 1))
     = Some Duck_db.Other_error
    && msg_of (Duck_domain.permission_insert_ignore_classified e (perm 1))
       = Some "no such table: permission"
    && kind_of
         (Duck_domain.permission_update_classified e ~id:"perm00001"
            ~action:"a" ~resource:"r" ~now_ms:1L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.permission_delete_classified e "perm00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_db.event_sequence_put_classified e "agg00001" 1 None)
       = Some Duck_db.Other_error
    && msg_of (Duck_db.event_sequence_put_classified e "agg00001" 1 None)
       = Some "no such table: event_sequence"
    && kind_of (Duck_db.event_sequence_claim_classified e "agg00001" "o")
       = Some Duck_db.Other_error
    && kind_of (Duck_db.event_sequence_release_classified e "agg00001" "o")
       = Some Duck_db.Other_error
    && msg_of (Duck_db.event_sequence_release_classified e "agg00001" "o")
       = Some "no such table: event_sequence"
    && kind_of
         (Duck_db.event_sequence_append_classified e "agg00001" (Some "o"))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_db.event_sequence_upsert_classified e "agg00001" 1
            ~only_raise:true)
       = Some Duck_db.Other_error);
  check "plain no-table shapes unchanged (release Ok false pinned)"
    (Duck_domain.permission_insert_ignore e (perm 1)
     = Error "no such table: permission"
    && Duck_domain.permission_update e ~id:"perm00001" ~action:"a"
         ~resource:"r" ~now_ms:1L
       = Error "no such table: permission"
    && Duck_domain.permission_delete e "perm00001"
       = Error "no such table: permission"
    && Duck_db.event_sequence_put e "agg00001" 1 None
       = Error "no such table: event_sequence"
    && Duck_db.event_sequence_claim e "agg00001" "o"
       = Error "no such table: event_sequence"
    && Duck_db.event_sequence_release e "agg00001" "o" = Ok false
    && Duck_db.event_sequence_append e "agg00001" (Some "o")
       = Error "no such table: event_sequence"
    && Duck_db.event_sequence_upsert e "agg00001" 1 ~only_raise:true
       = Error "no such table: event_sequence");

  (* ---- other: cell bound / FK, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  check "cell bound = other, message = plain, nothing written"
    (kind_of
       (Duck_domain.permission_insert_ignore_classified db
          { (perm 201) with p_resource = big })
     = Some Duck_db.Other_error
    && Duck_domain.permission_insert_ignore db
         { (perm 201) with p_resource = big }
       = Error "cell over 16777216 bytes"
    && kind_of (Duck_db.event_sequence_claim_classified db "agg00042" big)
       = Some Duck_db.Other_error
    && Duck_db.event_sequence_claim db "agg00042" big
       = Error "cell over 16777216 bytes"
    && perm_rows db = 200 && es_rows db = 200);
  let db = load_clean () in
  let fk =
    Duck_domain.permission_insert_ignore_classified db
      { (perm 201) with p_project_id = "prj99999" }
  in
  check "FK refusal = other, message = plain, nothing written"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.permission_insert_ignore db
         { (perm 201) with p_project_id = "prj99999" }
       = Error (Option.get (msg_of fk))
    && perm_rows db = 200);

  (* ---- corrupt segments ---- *)
  let corrupt_case needle name f =
    match find_sub clean_data needle with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + 5));
        f p
  in
  corrupt_case "permres00042" "corrupt_perm" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt perm: three twins = corrupt, zero write"
        (kind_of (Duck_domain.permission_insert_ignore_classified db (perm 42))
         = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.permission_insert_ignore_classified db (perm 42))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of
             (Duck_domain.permission_update_classified db ~id:"perm00042"
                ~action:"deny" ~resource:"r2" ~now_ms:9999L)
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.permission_delete_classified db "perm00042")
           = Some Duck_db.Corrupt_file
        && perm_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt perm: plain bare strings (pinned)"
        (Duck_domain.permission_insert_ignore db (perm 42)
         = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.permission_update db ~id:"perm00042" ~action:"deny"
             ~resource:"r2" ~now_ms:9999L
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_domain.permission_delete db "perm00042"
           = Error "corrupt db file: frame checksum mismatch"
        && perm_rows db = 200));
  corrupt_case "own00042" "corrupt_es" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt es: five twins = corrupt, zero write"
        (kind_of
           (Duck_db.event_sequence_put_classified db "agg00042" 7 (Some "x"))
         = Some Duck_db.Corrupt_file
        && msg_of
             (Duck_db.event_sequence_put_classified db "agg00042" 7
                (Some "x"))
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of
             (Duck_db.event_sequence_claim_classified db "agg00042"
                "intruder")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_db.event_sequence_release_classified db "agg00042"
                "own00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_db.event_sequence_append_classified db "agg00042"
                (Some "intruder"))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_db.event_sequence_upsert_classified db "agg00042" 1
                ~only_raise:true)
           = Some Duck_db.Corrupt_file
        && es_rows db = 200);
      let db = die (Duck_db.load p) in
      check "corrupt es: plain release Ok false, rest bare (pinned)"
        (Duck_db.event_sequence_release db "agg00042" "own00042" = Ok false
        && Duck_db.event_sequence_claim db "agg00042" "intruder"
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_db.event_sequence_append db "agg00042" (Some "intruder")
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_db.event_sequence_upsert db "agg00042" 1 ~only_raise:true
           = Error "corrupt db file: frame checksum mismatch"
        && Duck_db.event_sequence_put db "agg00042" 7 (Some "x")
           = Error "corrupt db file: frame checksum mismatch"
        && es_rows db = 200));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: all eight twins = io, zero write"
    (kind_of (Duck_domain.permission_insert_ignore_classified db (perm 42))
     = Some Duck_db.Io_error
    && msg_of (Duck_domain.permission_insert_ignore_classified db (perm 42))
       = Some "load: No such file or directory"
    && kind_of
         (Duck_domain.permission_update_classified db ~id:"perm00042"
            ~action:"deny" ~resource:"r2" ~now_ms:9999L)
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.permission_delete_classified db "perm00042")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_db.event_sequence_put_classified db "agg00042" 7 (Some "x"))
       = Some Duck_db.Io_error
    && kind_of (Duck_db.event_sequence_claim_classified db "agg00042" "i")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_db.event_sequence_release_classified db "agg00042" "own00042")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_db.event_sequence_append_classified db "agg00042" (Some "i"))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_db.event_sequence_upsert_classified db "agg00042" 1
            ~only_raise:true)
       = Some Duck_db.Io_error
    && perm_rows db = 200 && es_rows db = 200);
  let p = at "io_plain.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base: plain release Ok false, rest bare io (pinned)"
    (Duck_db.event_sequence_release db "agg00042" "own00042" = Ok false
    && Duck_domain.permission_insert_ignore db (perm 42)
       = Error "load: No such file or directory"
    && Duck_db.event_sequence_claim db "agg00042" "intruder"
       = Error "load: No such file or directory"
    && Duck_db.event_sequence_append db "agg00042" (Some "intruder")
       = Error "load: No such file or directory"
    && perm_rows db = 200 && es_rows db = 200);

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
  check "replaced base: eight twins = other, zero write"
    (kind_of (Duck_domain.permission_insert_ignore_classified db (perm 42))
     = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.permission_update_classified db ~id:"perm00042"
            ~action:"deny" ~resource:"r2" ~now_ms:9999L)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.permission_delete_classified db "perm00042")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_db.event_sequence_put_classified db "agg00042" 7 (Some "x"))
       = Some Duck_db.Other_error
    && kind_of (Duck_db.event_sequence_claim_classified db "agg00042" "i")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_db.event_sequence_release_classified db "agg00042" "own00042")
       = Some Duck_db.Other_error
    && kind_of
         (Duck_db.event_sequence_append_classified db "agg00042" (Some "i"))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_db.event_sequence_upsert_classified db "agg00042" 1
            ~only_raise:true)
       = Some Duck_db.Other_error
    && perm_rows db = 200 && es_rows db = 200);

  (* ---- threads: classified appends under the per-db lock ---- *)
  let db = load_clean () in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun _ ->
        Thread.create
          (fun () ->
            for _i = 1 to 100 do
              match
                Duck_db.event_sequence_append_classified db "aggthr"
                  (Some "thr")
              with
              | Ok _ -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified append hammer clean, seq serialized"
    (!errors = 0
    && Duck_db.event_sequence_get db "aggthr" = Some (399, Some "thr")
    && es_rows db = 201);

  Printf.printf "phase101: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

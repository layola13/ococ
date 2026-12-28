(* Phase 97: account / control_account domain-write
   classified errors.

   Five plain writes swallow their internal getter: on a
   corrupt (or base-file-deleted) account table insert /
   upsert insert a duplicate id row (200 -> 201,
   time_created reset shape), control_account insert /
   upsert do the same for the (email, url) key, and
   control_account_set_active reports [Ok false] as if
   the target row were absent.  The two deletes answered
   corrupt / io / shape refusals as indistinguishable
   bare strings.

   This phase adds [_classified] twins for all seven
   account / control_account writes.  Kind at the raise
   site, historical message verbatim.  The plain forms
   keep their exact historical behaviour, swallowing
   included -- the twins are the safe shape: they refuse
   on a failed internal read and write nothing.  This
   test pins both.

   Synthetic data only (synthetic token strings, never
   real credentials), isolated temp dir.

     dune build -j 2 test/test_duck_phase97.exe
     _build/default/test/test_duck_phase97.exe *)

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

let url = "https://example.invalid"

let acct i =
  { Duck_domain.ac_id = Printf.sprintf "acc%05d" i;
    ac_email = Printf.sprintf "user%05d@example.invalid" i;
    ac_url = url;
    ac_access_token = Printf.sprintf "synthetic-access-%05d" i;
    ac_refresh_token = Printf.sprintf "synthetic-refresh-%05d" i;
    ac_token_expiry = Some 9999L;
    ac_created = Int64.of_int (1000 + i);
    ac_updated = Int64.of_int (1000 + i) }

let cact i =
  { Duck_domain.ca_email = Printf.sprintf "user%05d@example.invalid" i;
    ca_url = url;
    ca_access_token = Printf.sprintf "synthetic-caccess-%05d" i;
    ca_refresh_token = Printf.sprintf "synthetic-crefresh-%05d" i;
    ca_token_expiry = Some 9999L;
    ca_active = (if i = 1 then 1L else 0L);
    ca_created = Int64.of_int (2000 + i);
    ca_updated = Int64.of_int (2000 + i) }

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_domain.account_init db);
  die (Duck_domain.control_account_init db);
  for i = 1 to 200 do
    die (Duck_domain.account_insert db (acct i));
    die (Duck_domain.control_account_insert db (cact i))
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("account", "id"); ("control_account", "email") ];
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase97" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  let dup = Duck_domain.account_insert_classified db (acct 42) in
  check "account insert/upsert/delete_classified success"
    (Duck_domain.account_insert_classified db (acct 201) = Ok ()
    && Duck_db.table_row_count db "account" = 201
    && kind_of dup = Some Duck_db.Other_error
    && msg_of dup
       = Some "UNIQUE constraint failed: account.id: acc00042"
    && Duck_domain.account_insert db (acct 42)
       = Error "UNIQUE constraint failed: account.id: acc00042"
    && Duck_domain.account_upsert_classified db
         { (acct 42) with ac_access_token = "synthetic-new";
           ac_created = 9999L; ac_updated = 9999L }
       = Ok ()
    && Duck_db.table_row_count db "account" = 201
    && (match Duck_domain.account_get db "acc00042" with
        | Some r ->
            r.ac_access_token = "synthetic-new"
            && r.ac_created = 1042L && r.ac_updated = 9999L
        | None -> false)
    && Duck_domain.account_upsert_classified db (acct 202) = Ok ()
    && Duck_db.table_row_count db "account" = 202
    && Duck_domain.account_delete_classified db "acc00202" = Ok true
    && Duck_domain.account_delete_classified db "acc00202" = Ok false
    && Duck_db.table_row_count db "account" = 201);
  let db = load_clean () in
  let dup = Duck_domain.control_account_insert_classified db (cact 42) in
  check "control insert/upsert/set_active/delete_classified success"
    (Duck_domain.control_account_insert_classified db (cact 201) = Ok ()
    && Duck_db.table_row_count db "control_account" = 201
    && kind_of dup = Some Duck_db.Other_error
    && Duck_domain.control_account_insert db (cact 42)
       = Error (Option.get (msg_of dup))
    && Duck_domain.control_account_upsert_classified db
         { (cact 42) with ca_access_token = "synthetic-cnew";
           ca_created = 9999L; ca_updated = 9999L }
       = Ok ()
    && Duck_db.table_row_count db "control_account" = 201
    && (match
          Duck_domain.control_account_get db "user00042@example.invalid" url
        with
        | Some r ->
            r.ca_access_token = "synthetic-cnew"
            && r.ca_created = 2042L && r.ca_updated = 9999L
        | None -> false)
    && Duck_domain.control_account_upsert_classified db (cact 202) = Ok ()
    && Duck_domain.control_account_set_active_classified db
         "user00042@example.invalid" url
       = Ok true
    && (match
          Duck_domain.control_account_get db "user00042@example.invalid" url
        with
        | Some r -> r.ca_active = 1L
        | None -> false)
    && (match
          Duck_domain.control_account_get db "user00001@example.invalid" url
        with
        | Some r -> r.ca_active = 0L
        | None -> false)
    && Duck_domain.control_account_set_active_classified db
         "missing@example.invalid" url
       = Ok false
    && Duck_domain.control_account_delete_classified db
         "user00202@example.invalid" url
       = Ok true
    && Duck_domain.control_account_delete_classified db
         "user00202@example.invalid" url
       = Ok false);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let empty = Duck_db.open_db () in
  check "all seven writes no table = other"
    (kind_of (Duck_domain.account_insert_classified empty (acct 1))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_upsert_classified empty (acct 1))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_delete_classified empty "acc00001")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.control_account_insert_classified empty (cact 1))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.control_account_upsert_classified empty (cact 1))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.control_account_set_active_classified empty
            "user00001@example.invalid" url)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.control_account_delete_classified empty
            "user00001@example.invalid" url)
       = Some Duck_db.Other_error
    && msg_of (Duck_domain.account_insert_classified empty (acct 1))
       = Some "no such table: account"
    && msg_of (Duck_domain.account_delete_classified empty "acc00001")
       = Some "no such table: account"
    && msg_of (Duck_domain.control_account_upsert_classified empty (cact 1))
       = Some "no such table: control_account"
    && msg_of
         (Duck_domain.control_account_set_active_classified empty
            "user00001@example.invalid" url)
       = Some "no such table: control_account");
  check "plain no-table shapes unchanged"
    (Duck_domain.account_insert empty (acct 1)
     = Error "no such table: account"
    && Duck_domain.account_upsert empty (acct 1)
       = Error "no such table: account"
    && Duck_domain.account_delete empty "acc00001"
       = Error "no such table: account"
    && Duck_domain.control_account_insert empty (cact 1)
       = Error "no such table: control_account"
    && Duck_domain.control_account_set_active empty
         "user00001@example.invalid" url
       = Error "no such table: control_account"
    && Duck_domain.control_account_delete empty "user00001@example.invalid"
         url
       = Error "no such table: control_account");

  (* ---- other: cell bound, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let over =
    Duck_domain.account_upsert_classified db
      { (acct 1) with ac_id = "big"; ac_access_token = big }
  in
  check "cell bound = other, message = plain, nothing written"
    (kind_of over = Some Duck_db.Other_error
    && msg_of over = Some "cell over 16777216 bytes"
    && Duck_domain.account_upsert db
         { (acct 1) with ac_id = "big"; ac_access_token = big }
       = Error "cell over 16777216 bytes"
    && Duck_domain.account_get db "big" = None
    && kind_of
         (Duck_domain.control_account_insert_classified db
            { (cact 1) with ca_email = "big@example.invalid";
              ca_access_token = big })
       = Some Duck_db.Other_error
    && Duck_db.table_row_count db "account" = 200
    && Duck_db.table_row_count db "control_account" = 200);

  (* ---- corrupt: twins refuse, plain shapes pinned ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f p
  in
  corrupt_case "synthetic-access-00042" "corrupt_account" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt account: insert/upsert/delete = corrupt, zero write"
        (kind_of (Duck_domain.account_insert_classified db (acct 42))
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.account_upsert_classified db (acct 42))
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.account_delete_classified db "acc00042")
           = Some Duck_db.Corrupt_file
        && msg_of (Duck_domain.account_delete_classified db "acc00042")
           = Some "corrupt db file: frame checksum mismatch"
        && Duck_db.table_row_count db "account" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt account: plain insert still duplicates (pinned)"
        (Duck_domain.account_insert db (acct 42) = Ok ()
        && Duck_db.table_row_count db "account" = 201);
      let db = die (Duck_db.load p) in
      check "corrupt account: plain upsert duplicates, delete bare (pinned)"
        (Duck_domain.account_upsert db { (acct 42) with ac_created = 9999L }
         = Ok ()
        && Duck_db.table_row_count db "account" = 201
        && Duck_domain.account_delete db "acc00042"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "synthetic-caccess-00042" "corrupt_control" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt control: insert/upsert/set_active/delete = corrupt"
        (kind_of (Duck_domain.control_account_insert_classified db (cact 42))
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.control_account_upsert_classified db (cact 42))
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.control_account_set_active_classified db
                "user00042@example.invalid" url)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.control_account_delete_classified db
                "user00042@example.invalid" url)
           = Some Duck_db.Corrupt_file
        && msg_of
             (Duck_domain.control_account_delete_classified db
                "user00042@example.invalid" url)
           = Some "corrupt db file: frame checksum mismatch"
        && Duck_db.table_row_count db "control_account" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt control: plain insert still duplicates (pinned)"
        (Duck_domain.control_account_insert db (cact 42) = Ok ()
        && Duck_db.table_row_count db "control_account" = 201);
      let db = die (Duck_db.load p) in
      check "corrupt control: plain upsert dup, set_active Ok false (pinned)"
        (Duck_domain.control_account_upsert db
           { (cact 42) with ca_created = 9999L }
         = Ok ()
        && Duck_db.table_row_count db "control_account" = 201
        && Duck_domain.control_account_set_active db
             "user00042@example.invalid" url
           = Ok false
        && Duck_domain.control_account_delete db "user00042@example.invalid"
             url
           = Error "corrupt db file: frame checksum mismatch"));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let ins = Duck_domain.account_insert_classified db (acct 42) in
  check "deleted base writes = io, twins write nothing"
    (kind_of ins = Some Duck_db.Io_error
    && msg_of ins = Some "load: No such file or directory"
    && kind_of (Duck_domain.account_upsert_classified db (acct 42))
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.account_delete_classified db "acc00042")
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.control_account_insert_classified db (cact 42))
       = Some Duck_db.Io_error
    && kind_of (Duck_domain.control_account_upsert_classified db (cact 42))
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.control_account_set_active_classified db
            "user00042@example.invalid" url)
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.control_account_delete_classified db
            "user00042@example.invalid" url)
       = Some Duck_db.Io_error
    && Duck_db.table_row_count db "account" = 200
    && Duck_db.table_row_count db "control_account" = 200);
  check "deleted base: plain insert duplicates, set_active false (pinned)"
    (Duck_domain.account_insert db (acct 42) = Ok ()
    && Duck_db.table_row_count db "account" = 201
    && Duck_domain.control_account_insert db (cact 42) = Ok ()
    && Duck_db.table_row_count db "control_account" = 201
    && Duck_domain.control_account_set_active db "user00042@example.invalid"
         url
       = Ok false
    && Duck_domain.account_delete db "acc00042"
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
  check "replaced base insert/upsert/set_active_classified = other"
    (kind_of (Duck_domain.account_insert_classified db (acct 42))
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_upsert_classified db (acct 42))
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.control_account_insert_classified db (cact 42))
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.control_account_set_active_classified db
            "user00042@example.invalid" url)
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
                 Duck_domain.account_upsert_classified db
                   { (acct i) with
                     ac_id = Printf.sprintf "thr%dacc%03d" t i }
               with
               | Ok () -> ()
               | Error _ -> incr errors);
              match
                Duck_domain.control_account_upsert_classified db
                  { (cact i) with
                    ca_email =
                      Printf.sprintf "thr%duser%03d@example.invalid" t i }
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified account+control upsert hammer"
    (!errors = 0
    && Duck_db.table_row_count db "account" = 600
    && Duck_db.table_row_count db "control_account" = 600);

  Printf.printf "phase97: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 95: identity domain-write classified errors
   (kv / machine / account_state, the phase-87 getter
   trio).

   The plain [kv_set] swallows both internal reads: on a
   corrupt or deleted-base kv table it reads "no such
   key" and inserts a duplicate row for an existing key
   (200 -> 201 rows, time_created reset), reporting [Ok].
   The plain [account_state_clear_active] reads a
   corrupt / missing / unreadable table as "not the
   active account" ([Ok false]).  The other identity
   writes (kv_set_many/delete/delete_many,
   machine_insert_ignore/set_key/delete,
   account_state_set/clear) answered corrupt / io /
   shape refusals as indistinguishable bare strings.

   This phase adds [_classified] twins for all ten
   identity writes.  Kind at the raise site, historical
   message verbatim.  The plain forms keep their exact
   historical behaviour, swallowing included -- the twins
   are the safe shape: they refuse on a failed internal
   read and write nothing.  This test pins both.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase95.exe
     _build/default/test/test_duck_phase95.exe *)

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

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  die (Duck_domain.machine_init db);
  die (Duck_domain.account_init db);
  die (Duck_domain.account_state_init db);
  for i = 1 to 200 do
    die
      (Duck_db.kv_set db ~now_ms:(Int64.of_int (1000 + i))
         (Printf.sprintf "kvkey%05d" i)
         (Printf.sprintf "kvval%05d" i));
    die
      (Duck_domain.machine_insert_ignore db
         ~now_ms:(Int64.of_int (2000 + i))
         (Printf.sprintf "mach%05d" i))
  done;
  die (Duck_domain.machine_set_key db "mach00042" "machkey00042");
  die
    (Duck_domain.account_insert db
       { Duck_domain.ac_id = "acct00042";
         ac_email = "synthetic@example.invalid";
         ac_url = "https://example.invalid";
         ac_access_token = "synthetic-access";
         ac_refresh_token = "synthetic-refresh";
         ac_token_expiry = None;
         ac_created = 1L;
         ac_updated = 1L });
  die
    (Duck_domain.account_state_set db (Some "acct00042")
       (Some "org00042"));
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("kv", "key"); ("machine", "id") ];
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase95" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in
  let load_clean () = die (Duck_db.load clean) in

  (* ---- success: classified writes = plain semantics ---- *)
  let db = load_clean () in
  check "kv_set/set_many/delete/delete_many_classified success"
    (Duck_db.kv_set_classified db ~now_ms:9999L "kvkey00042" "newval"
     = Ok ()
    && (match
          List.find_opt
            (fun (k, _, _, _) -> k = "kvkey00042")
            (Duck_db.kv_rows db)
        with
        | Some (_, v, created, updated) ->
            v = "newval" && created = 1042L && updated = 9999L
        | None -> false)
    && Duck_db.kv_set_classified db ~now_ms:9999L "newkey" "v" = Ok ()
    && Duck_db.kv_get db "newkey" = Some "v"
    && Duck_db.kv_set_many_classified db ~now_ms:9999L
         [ ("batchkey", "a"); ("batchkey", "b") ]
       = Ok ()
    && Duck_db.kv_get db "batchkey" = Some "b"
    && Duck_db.kv_set_many_classified db ~now_ms:9999L [] = Ok ()
    && Duck_db.kv_delete_classified db "newkey" = Ok 1
    && Duck_db.kv_delete_classified db "newkey" = Ok 0
    && Duck_db.kv_delete_many_classified db
         [ "batchkey"; "batchkey"; "missing" ]
       = Ok 1
    && Duck_db.kv_delete_many_classified db [] = Ok 0);
  let db = load_clean () in
  check "machine_insert_ignore/set_key/delete_classified success"
    (Duck_domain.machine_insert_ignore_classified db ~now_ms:9999L
       "mach00042"
     = Ok ()
    && Duck_db.table_row_count db "machine" = 200
    && Duck_domain.machine_insert_ignore_classified db ~now_ms:9999L
         "machnew"
       = Ok ()
    && Duck_db.table_row_count db "machine" = 201
    && Duck_domain.machine_set_key_classified db "machnew" "newkey"
       = Ok ()
    && Duck_domain.machine_set_key_classified db "missing" "k" = Ok ()
    && List.mem ("machnew", Some "newkey") (Duck_domain.machine_all db)
    && Duck_domain.machine_delete_classified db "machnew" = Ok 1
    && Duck_domain.machine_delete_classified db "machnew" = Ok 0);
  let db = load_clean () in
  check "account_state set/clear_active/clear_classified success"
    (Duck_domain.account_state_clear_active_classified db "other"
     = Ok false
    && Duck_domain.account_state_clear_active_classified db "acct00042"
       = Ok true
    && Duck_domain.account_state_get db = Some (None, Some "org00042")
    && Duck_domain.account_state_clear_active_classified db "acct00042"
       = Ok false
    && Duck_domain.account_state_set_classified db (Some "acct00042")
         (Some "org00042")
       = Ok ()
    && Duck_domain.account_state_get db
       = Some (Some "acct00042", Some "org00042")
    && Duck_domain.account_state_clear_classified db = Ok 1
    && Duck_domain.account_state_clear_classified db = Ok 0
    && Duck_domain.account_state_get db = None);

  (* ---- other: no such table (plain shapes unchanged) ---- *)
  let empty = Duck_db.open_db () in
  check "all ten writes no table = other (empty batches Ok)"
    (kind_of (Duck_db.kv_set_classified empty ~now_ms:1L "k" "v")
     = Some Duck_db.Other_error
    && kind_of
         (Duck_db.kv_set_many_classified empty ~now_ms:1L
            [ ("k", "v") ])
       = Some Duck_db.Other_error
    && Duck_db.kv_set_many_classified empty ~now_ms:1L [] = Ok ()
    && kind_of (Duck_db.kv_delete_classified empty "k")
       = Some Duck_db.Other_error
    && kind_of (Duck_db.kv_delete_many_classified empty [ "k" ])
       = Some Duck_db.Other_error
    && Duck_db.kv_delete_many_classified empty [] = Ok 0
    && kind_of
         (Duck_domain.machine_insert_ignore_classified empty ~now_ms:1L
            "m")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.machine_set_key_classified empty "m" "k")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.machine_delete_classified empty "m")
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_state_set_classified empty None None)
       = Some Duck_db.Other_error
    && kind_of (Duck_domain.account_state_clear_classified empty)
       = Some Duck_db.Other_error
    && kind_of
         (Duck_domain.account_state_clear_active_classified empty
            "acct00042")
       = Some Duck_db.Other_error
    && msg_of (Duck_db.kv_set_classified empty ~now_ms:1L "k" "v")
       = Some "no such table: kv"
    && msg_of (Duck_domain.machine_set_key_classified empty "m" "k")
       = Some "no such table: machine"
    && msg_of
         (Duck_domain.account_state_clear_active_classified empty "a")
       = Some "no such table: account_state");
  check "plain no-table shapes unchanged (clear_active Ok false)"
    (Duck_db.kv_set empty ~now_ms:1L "k" "v"
     = Error "no such table: kv"
    && Duck_domain.account_state_clear_active empty "acct00042" = Ok false
    && Duck_db.kv_set_many empty ~now_ms:1L [] = Ok ()
    && Duck_db.kv_delete_many empty [] = Ok 0);

  (* ---- other: cell bound and FK refusal, message = plain ---- *)
  let db = load_clean () in
  let big = String.make (16 * 1024 * 1024 + 1) 'x' in
  let over = Duck_db.kv_set_classified db ~now_ms:1L "big" big in
  check "cell bound = other, message = plain, nothing written"
    (kind_of over = Some Duck_db.Other_error
    && msg_of over = Some "cell over 16777216 bytes"
    && Duck_db.kv_set db ~now_ms:1L "big" big
       = Error "cell over 16777216 bytes"
    && Duck_db.kv_get db "big" = None
    && kind_of (Duck_domain.machine_set_key_classified db "mach00042" big)
       = Some Duck_db.Other_error);
  let fk =
    Duck_domain.account_state_set_classified db (Some "missing")
      (Some "org00042")
  in
  check "FK refusal = other, message = plain, old row kept"
    (kind_of fk = Some Duck_db.Other_error
    && Duck_domain.account_state_set db (Some "missing") (Some "org00042")
       = Error (Option.get (msg_of fk))
    && Duck_domain.account_state_get db
       = Some (Some "acct00042", Some "org00042"));

  (* ---- corrupt: twins refuse, plain shapes pinned ---- *)
  let corrupt_case marker name f =
    match find_sub clean_data marker with
    | None -> check (name ^ " fixture locates row") false
    | Some pos ->
        let p = at (name ^ ".duck") in
        write_file p (flip clean_data (pos + String.length marker - 1));
        f p
  in
  corrupt_case "kvval00042" "corrupt_kv" (fun p ->
      let db = die (Duck_db.load p) in
      let set =
        Duck_db.kv_set_classified db ~now_ms:9999L "kvkey00042"
          "newval"
      in
      check "corrupt kv: set/set_many/delete/delete_many = corrupt"
        (kind_of set = Some Duck_db.Corrupt_file
        && msg_of set
           = Some "corrupt db file: frame checksum mismatch"
        && kind_of
             (Duck_db.kv_set_many_classified db ~now_ms:9999L
                [ ("kvkey00042", "newval") ])
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_db.kv_delete_classified db "kvkey00042")
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_db.kv_delete_many_classified db [ "kvkey00042" ])
           = Some Duck_db.Corrupt_file
        && Duck_db.table_row_count db "kv" = 200);
      let db = die (Duck_db.load p) in
      check "corrupt kv: plain kv_set still duplicates (pinned)"
        (Duck_db.kv_set db ~now_ms:9999L "kvkey00042" "newval" = Ok ()
        && Duck_db.table_row_count db "kv" = 201
        && Duck_db.kv_delete db "kvkey00042"
           = Error "corrupt db file: frame checksum mismatch"));
  corrupt_case "machkey00042" "corrupt_machine" (fun p ->
      let db = die (Duck_db.load p) in
      let ins =
        Duck_domain.machine_insert_ignore_classified db ~now_ms:9999L
          "mach00042"
      in
      check "corrupt machine: insert_ignore/set_key/delete = corrupt"
        (kind_of ins = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.machine_set_key_classified db "mach00042"
                "newkey")
           = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.machine_delete_classified db "mach00042")
           = Some Duck_db.Corrupt_file
        && Duck_db.table_row_count db "machine" = 200
        && Duck_domain.machine_insert_ignore db ~now_ms:9999L "mach00042"
           = Error (Option.get (msg_of ins))));
  corrupt_case "org00042" "corrupt_account_state" (fun p ->
      let db = die (Duck_db.load p) in
      check "corrupt account_state: set/clear/clear_active = corrupt"
        (kind_of
           (Duck_domain.account_state_set_classified db None
              (Some "org00042"))
         = Some Duck_db.Corrupt_file
        && kind_of (Duck_domain.account_state_clear_classified db)
           = Some Duck_db.Corrupt_file
        && kind_of
             (Duck_domain.account_state_clear_active_classified db
                "acct00042")
           = Some Duck_db.Corrupt_file);
      let db = die (Duck_db.load p) in
      check "corrupt account_state: plain clear_active Ok false"
        (Duck_domain.account_state_clear_active db "acct00042" = Ok false));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let set =
    Duck_db.kv_set_classified db ~now_ms:9999L "kvkey00042" "newval"
  in
  check "deleted base writes = io, twins write nothing"
    (kind_of set = Some Duck_db.Io_error
    && msg_of set = Some "load: No such file or directory"
    && kind_of (Duck_domain.machine_set_key_classified db "mach00042" "k")
       = Some Duck_db.Io_error
    && kind_of
         (Duck_domain.account_state_clear_active_classified db
            "acct00042")
       = Some Duck_db.Io_error
    && Duck_db.table_row_count db "kv" = 200
    && Duck_domain.machine_set_key db "mach00042" "k"
       = Error "load: No such file or directory");
  check "deleted base: plain kv_set still duplicates (pinned)"
    (Duck_db.kv_set db ~now_ms:9999L "kvkey00042" "newval" = Ok ()
    && Duck_db.table_row_count db "kv" = 201
    && Duck_domain.account_state_clear_active db "acct00042" = Ok false);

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
  check "replaced base kv_set/machine_set_key_classified = other"
    (kind_of
       (Duck_db.kv_set_classified db ~now_ms:9999L "kvkey00042"
          "newval")
     = Some Duck_db.Other_error
    && kind_of (Duck_domain.machine_set_key_classified db "mach00042" "k")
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
                 Duck_db.kv_set_classified db ~now_ms:9999L
                   (Printf.sprintf "thr%dkey%03d" t i)
                   "v"
               with
               | Ok () -> ()
               | Error _ -> incr errors);
              match
                Duck_domain.machine_insert_ignore_classified db
                  ~now_ms:9999L "mach00042"
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified kv_set+machine_insert_ignore hammer"
    (!errors = 0
    && Duck_db.table_row_count db "kv" = 600
    && Duck_db.table_row_count db "machine" = 200);

  Printf.printf "phase95: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 87: generic-write + identity-getter classified
   errors.

   Phase 85/86 classified the generic query, keyed-write
   and sync paths.  Left bare: the generic non-keyed
   writes (create_table / insert / delete_where, incl.
   the FK check and cascade behind them) as strings, and
   worse the identity getters (kv_get / kv_scan_prefix /
   kv_rows / machine_all / account_state_get) swallowing
   every failure as missing/empty -- a corrupt or
   unreadable kv table answered exactly like no such key.

   This phase adds [_classified] twins for those entries
   (kind at the raise site, historical message verbatim;
   string/option/list forms keep their exact historical
   behaviour, swallowing included).

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase87.exe
     _build/default/test/test_duck_phase87.exe *)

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

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let msg_of = function
  | Error (e : Duck_db.classified_error) -> Some e.message
  | Ok _ -> None

let same_msg classified string_result =
  match (msg_of classified, string_result) with
  | Some m, Error s -> m = s
  | _ -> false

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  die (Duck_domain.machine_init db);
  die (Duck_domain.account_state_init db);
  for i = 1 to 200 do
    die
      (Duck_db.kv_set db ~now_ms:(Int64.of_int i)
         (Printf.sprintf "k%05d" i)
         (Printf.sprintf "body%05d" i))
  done;
  die (Duck_domain.machine_insert_ignore db ~now_ms:1L "m1");
  Duck_db.with_fk_suspended db (fun () ->
      die (Duck_domain.account_state_set db (Some "acct") (Some "org")));
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase87" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = historical results ---- *)
  let db = die (Duck_db.load clean) in
  check "kv_get_classified hit"
    (Duck_db.kv_get_classified db "k00042" = Ok (Some "body00042")
    && Duck_db.kv_get db "k00042" = Some "body00042");
  check "kv_get_classified missing is Ok None, not an error"
    (Duck_db.kv_get_classified db "missing" = Ok None);
  check "kv_rows_classified = kv_rows (200)"
    (match Duck_db.kv_rows_classified db with
     | Ok rows -> rows = Duck_db.kv_rows db && List.length rows = 200
     | Error _ -> false);
  check "kv_scan_prefix_classified = kv_scan_prefix"
    (match Duck_db.kv_scan_prefix_classified db "k001" with
     | Ok rows ->
         rows = Duck_db.kv_scan_prefix db "k001"
         && List.length rows = 100
     | Error _ -> false);
  check "machine_all_classified = machine_all"
    (Duck_domain.machine_all_classified db = Ok [ ("m1", None) ]
    && Duck_domain.machine_all db = [ ("m1", None) ]);
  check "account_state_get_classified = account_state_get"
    (Duck_domain.account_state_get_classified db
     = Ok (Some (Some "acct", Some "org"))
    && Duck_domain.account_state_get db = Some (Some "acct", Some "org"));
  check "create_table_classified ok"
    (Duck_db.create_table_classified db "t" [ "a"; "b" ] = Ok ());
  check "insert_classified ok"
    (Duck_db.insert_classified db "t"
       [ Duck_db.Text "x"; Duck_db.Int 1L ]
     = Ok ()
    && Duck_db.select_all db "t"
       = Ok [ [ Duck_db.Text "x"; Duck_db.Int 1L ] ]);
  check "delete_where_classified ok"
    (Duck_db.delete_where_classified db "t" (fun _ -> true) = Ok 1);

  (* ---- other: caller-shape refusals ---- *)
  let r = Duck_db.create_table_classified db "kv" [ "a" ] in
  check "create_table exists = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.create_table db "kv" [ "a" ]));
  let r =
    Duck_db.create_table_classified db (String.make 64 'n') [ "a" ]
  in
  check "create_table name bound = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.create_table db (String.make 64 'n') [ "a" ]));
  let r = Duck_db.insert_classified db "nope" [] in
  check "insert no table = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.insert db "nope" []));
  let r = Duck_db.insert_classified db "kv" [ Duck_db.Text "x" ] in
  check "insert column count = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.insert db "kv" [ Duck_db.Text "x" ]));
  let r =
    Duck_db.insert_classified db "account_state"
      [ Duck_db.Int 2L; Duck_db.Text "ghost"; Duck_db.Null ]
  in
  check "insert FK refusal = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.insert db "account_state"
            [ Duck_db.Int 2L; Duck_db.Text "ghost"; Duck_db.Null ]));
  let r = Duck_db.delete_where_classified db "nope" (fun _ -> true) in
  check "delete_where no table = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.delete_where db "nope" (fun _ -> true)));
  let empty = Duck_db.open_db () in
  let r = Duck_db.kv_get_classified empty "k" in
  check "kv_get no kv table = other (plain still None)"
    (kind_of r = Some Duck_db.Other_error
    && msg_of r = Some "no such table: kv"
    && Duck_db.kv_get empty "k" = None);
  check "kv_rows no kv table = other (plain still [])"
    (kind_of (Duck_db.kv_rows_classified empty)
     = Some Duck_db.Other_error
    && Duck_db.kv_rows empty = []);
  check "machine_all no table = other (plain still [])"
    (kind_of (Duck_domain.machine_all_classified empty)
     = Some Duck_db.Other_error
    && Duck_domain.machine_all empty = []);
  check "account_state_get no table = other (plain still None)"
    (kind_of (Duck_domain.account_state_get_classified empty)
     = Some Duck_db.Other_error
    && Duck_domain.account_state_get empty = None);

  (* ---- corrupt: kv segment row byte ---- *)
  (match find_sub clean_data "body00042" with
   | None -> check "corrupt fixture locates row" false
   | Some pos ->
       let p = at "corrupt.duck" in
       write_file p (flip clean_data (pos + 9));
       let db = die (Duck_db.load p) in
       let r = Duck_db.kv_get_classified db "k00042" in
       check "corrupt kv_get = corrupt (plain still None)"
         (kind_of r = Some Duck_db.Corrupt_file
         && Duck_db.kv_get db "k00042" = None);
       check "corrupt kv_rows = corrupt (plain still [])"
         (kind_of (Duck_db.kv_rows_classified db)
          = Some Duck_db.Corrupt_file
         && Duck_db.kv_rows db = []);
       check "corrupt kv_scan_prefix = corrupt"
         (kind_of (Duck_db.kv_scan_prefix_classified db "k")
          = Some Duck_db.Corrupt_file);
       let r = Duck_db.delete_where_classified db "kv" (fun _ -> true) in
       check "corrupt delete_where = corrupt, message verbatim"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r (Duck_db.delete_where db "kv" (fun _ -> true))));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  check "deleted base kv_get = io (plain still None)"
    (kind_of (Duck_db.kv_get_classified db "k00042")
     = Some Duck_db.Io_error
    && Duck_db.kv_get db "k00042" = None);
  check "deleted base machine_all = io (plain still [])"
    (kind_of (Duck_domain.machine_all_classified db)
     = Some Duck_db.Io_error
    && Duck_domain.machine_all db = []);
  check "deleted base account_state_get = io (plain still None)"
    (kind_of (Duck_domain.account_state_get_classified db)
     = Some Duck_db.Io_error
    && Duck_domain.account_state_get db = None);
  let r = Duck_db.delete_where_classified db "kv" (fun _ -> true) in
  check "deleted base delete_where = io, message verbatim"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r (Duck_db.delete_where db "kv" (fun _ -> true)));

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
  check "replaced base kv_get = other"
    (kind_of (Duck_db.kv_get_classified db "k00042")
     = Some Duck_db.Other_error);

  (* ---- threads: classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  die (Duck_db.create_table db "hammer" [ "id" ]);
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 250 do
              (match Duck_db.kv_get_classified db "k00042" with
               | Ok (Some "body00042") -> ()
               | _ -> incr errors);
              match
                Duck_db.insert_classified db "hammer"
                  [ Duck_db.Int (Int64.of_int ((t * 250) + i)) ]
              with
              | Ok () -> ()
              | Error _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified kv_get+insert hammer clean"
    (!errors = 0
    && match Duck_db.select_all db "hammer" with
       | Ok rows -> List.length rows = 1000
       | Error _ -> false);

  Printf.printf "phase87: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

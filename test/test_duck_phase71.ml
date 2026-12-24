(* Phase 71: discriminable open/save errors.

   Synthetic data only, isolated temp dir; never touches
   a real opencode.db or real secrets.  Covers the four
   bear-named categories with real triggers:
   - corrupt: bad magic, complete-but-invalid journal
     tail (phase 42: not auto-dropped), truncated
     snapshot -- all [Corrupt_file], file untouched;
   - incomplete-tail: torn journal append is NOT an
     error (phase 42 semantics kept): load succeeds,
     drops the partial frame, [tail_status] reports
     [Incomplete_tail_dropped n], next save truncates;
   - lock-timeout: sidecar lock held by the parent,
     contender child refused with kind [Lock_timeout]
     via [Duck_backend.broken_error]/[last_error], plus
     the initial-load fallback keeping the kind;
   - io: missing file on [load_classified], save into a
     missing directory, lock file that cannot be opened.
   Plus unsupported future format, stable kind labels,
   and the historical string APIs returning byte-identical
   messages.

     dune build -j 2 test/test_duck_phase71.exe
     _build/default/test/test_duck_phase71.exe *)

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

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let append_file path data =
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_APPEND ] 0o600
  in
  Fun.protect
    ~finally:(fun () -> Unix.close fd)
    (fun () ->
      ignore (Unix.write_substring fd data 0 (String.length data)))

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let label_of = function
  | Error (e : Duck_db.classified_error) ->
      Duck_db.error_kind_to_string e.kind
  | Ok _ -> "<ok>"

let contains hay needle =
  let n = String.length needle and h = String.length hay in
  let rec go i =
    i + n <= h && (String.sub hay i n = needle || go (i + 1))
  in
  n = 0 || go 0

(* Seed a one-table duck file with two rows, then one
   journaled append save, so the file has snapshot +
   journal tail shape. *)
let seed path =
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "id"; "v" ]);
  die
    (Duck_db.insert db "t"
       [ Duck_db.Int 1L; Duck_db.Text "one" ]);
  die
    (Duck_db.insert db "t"
       [ Duck_db.Int 2L; Duck_db.Text "two" ]);
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  die
    (Duck_db.insert db "t"
       [ Duck_db.Int 3L; Duck_db.Text "three" ]);
  die (Duck_db.save db path)

let row_count path =
  let db = die (Duck_db.load path) in
  Duck_db.table_row_count db "t"

let () =
  let dir = temp_dir "duck_phase71" in
  let at name = Filename.concat dir name in

  (* ---- stable labels ---- *)
  check "kind labels stable"
    (List.map Duck_db.error_kind_to_string
       [ Duck_db.Corrupt_file; Duck_db.Incomplete_tail;
         Duck_db.Lock_timeout; Duck_db.Io_error;
         Duck_db.Unsupported_file; Duck_db.Other_error ]
     = [ "corrupt"; "incomplete-tail"; "lock-timeout"; "io";
         "unsupported"; "other" ]);

  (* ---- corrupt: bad magic ---- *)
  let bad = at "bad.duck" in
  write_file bad "not a duck file at all........";
  let r = Duck_db.open_file_classified bad in
  check "bad magic is corrupt" (kind_of r = Some Duck_db.Corrupt_file);
  check "bad magic label" (label_of r = "corrupt");
  check "bad magic old message unchanged"
    (Duck_db.open_file bad = Error "corrupt db file: bad magic");
  check "bad magic file untouched"
    (read_file bad = "not a duck file at all........");

  (* ---- corrupt: complete but invalid journal tail ---- *)
  let tail_bad = at "tail_bad.duck" in
  seed tail_bad;
  let before = read_file tail_bad in
  (* complete frame shape: u32be len + payload + 8B trailer,
     checksum deliberately wrong *)
  append_file tail_bad "\000\000\000\004XXXX\000\000\000\000\000\000\000\000";
  let r = Duck_db.load_classified tail_bad in
  check "complete invalid tail is corrupt, not dropped"
    (kind_of r = Some Duck_db.Corrupt_file);
  check "complete invalid tail message keeps phase42 wording"
    (match r with
     | Error e -> contains e.message "tail garbage is not auto-dropped"
     | Ok _ -> false);
  check "complete invalid tail file untouched"
    (read_file tail_bad
     = before ^ "\000\000\000\004XXXX\000\000\000\000\000\000\000\000");

  (* ---- corrupt: truncated inside the snapshot ---- *)
  let trunc = at "trunc.duck" in
  seed trunc;
  let full = read_file trunc in
  write_file trunc (String.sub full 0 16);
  check "truncated snapshot is corrupt, not incomplete-tail"
    (kind_of (Duck_db.load_classified trunc)
     = Some Duck_db.Corrupt_file);

  (* ---- incomplete tail: torn append drops, no error ---- *)
  let torn = at "torn.duck" in
  seed torn;
  append_file torn "\000\000";
  (match Duck_db.load_classified torn with
   | Error e ->
       check "short tail header loads (dropped)" false;
       Printf.printf "  unexpected error: %s\n%!" e.message
   | Ok db ->
       check "short tail header loads (dropped)" true;
       check "tail_status reports incomplete-tail dropped 2"
         (Duck_db.tail_status db
          = Duck_db.Incomplete_tail_dropped 2);
       check "incomplete_tail_dropped_bytes = 2"
         (Duck_db.incomplete_tail_dropped_bytes db = 2);
       check "rows intact after torn tail drop"
         (Duck_db.table_row_count db "t" = 3);
       (* next save truncates the torn bytes *)
       die
         (Duck_db.insert db "t"
            [ Duck_db.Int 4L; Duck_db.Text "four" ]);
       die (Duck_db.save db torn);
       check "tail clean after save truncates torn bytes"
         (Duck_db.tail_status db = Duck_db.Clean_tail));
  check "reloaded rows after torn-tail save" (row_count torn = 4);
  let db = die (Duck_db.load torn) in
  check "reloaded tail is clean"
    (Duck_db.tail_status db = Duck_db.Clean_tail);

  (* plausible length, payload never landed *)
  let torn2 = at "torn2.duck" in
  seed torn2;
  append_file torn2 "\000\000\000\100abc";
  (match Duck_db.load_classified torn2 with
   | Ok db ->
       check "partial payload tail dropped 7"
         (Duck_db.tail_status db
          = Duck_db.Incomplete_tail_dropped 7
          && Duck_db.table_row_count db "t" = 3)
   | Error _ -> check "partial payload tail dropped 7" false);

  (* ---- unsupported: future format ---- *)
  let future = at "future.duck" in
  write_file future "DUCKDB99rest-of-file";
  let r = Duck_db.load_classified future in
  check "future format is unsupported, not corrupt"
    (kind_of r = Some Duck_db.Unsupported_file
     && label_of r = "unsupported");
  check "future format old message unchanged"
    (match Duck_db.load future with
     | Error msg -> contains msg "unsupported duck file format DUCKDB99"
     | Ok _ -> false);

  (* ---- io: missing file / missing directory ---- *)
  let missing = at "missing.duck" in
  check "load missing file is io"
    (kind_of (Duck_db.load_classified missing)
     = Some Duck_db.Io_error
     && label_of (Duck_db.load_classified missing) = "io");
  check "open_file missing is fresh db (existing semantics)"
    (match Duck_db.open_file_classified missing with
     | Ok db -> Duck_db.tail_status db = Duck_db.Clean_tail
     | Error _ -> false);
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "id" ]);
  let nowhere = Filename.concat (at "no-such-dir") "x.duck" in
  let r = Duck_db.save_classified db nowhere in
  check "save into missing directory is io"
    (kind_of r = Some Duck_db.Io_error);
  check "save io old message unchanged"
    (match (r, Duck_db.save db nowhere) with
     | Error e, Error msg -> e.message = msg
     | _ -> false);
  check "load a directory is io"
    (kind_of (Duck_db.load_classified dir) = Some Duck_db.Io_error);

  (* ---- backend: corrupt state discriminable ---- *)
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  Unix.putenv "OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS" "";
  let token = ref () in
  let corrupt_db = at "backend_corrupt.db" in
  write_file (corrupt_db ^ ".duck") "garbagegarbagegarbage";
  let seen =
    Duck_backend.with_duck "phase71" corrupt_db token (fun state ->
        ( state.Duck_backend.broken <> None,
          (match Duck_backend.broken_error state with
           | Some e -> Duck_db.error_kind_to_string e.kind
           | None -> "<none>"),
          (match Duck_backend.last_error state with
           | Some e -> Duck_db.error_kind_to_string e.kind
           | None -> "<none>") ))
  in
  check "backend corrupt broken_error/last_error = corrupt"
    (seen = (true, "corrupt", "corrupt"));

  (* ---- backend: lock file cannot be opened is io ---- *)
  let lockio_db = at "backend_lockio.db" in
  Unix.mkdir (lockio_db ^ ".duck.lock") 0o700;
  let seen =
    Duck_backend.with_duck "phase71" lockio_db token (fun state ->
        match Duck_backend.broken_error state with
        | Some e -> Duck_db.error_kind_to_string e.kind
        | None -> "<none>")
  in
  check "backend unopenable lock file is io, not lock-timeout"
    (seen = "io");

  (* ---- backend: lock timeout (contender child) ---- *)
  let kv_write db_path key value =
    Duck_backend.with_duck "phase71" db_path token (fun state ->
        if state.Duck_backend.broken <> None then (state, false)
        else begin
          die
            (Duck_db.kv_set state.Duck_backend.duck ~now_ms:1L key
               value);
          Duck_backend.persist "phase71" state;
          (state, true)
        end)
  in
  let kv_read db_path key =
    Duck_backend.with_duck "phase71" db_path token (fun state ->
        if state.Duck_backend.broken <> None then None
        else Duck_db.kv_get state.Duck_backend.duck key)
  in
  let lpath = at "locktimeout.db" in
  check "seed lock-timeout db" (snd (kv_write lpath "k" "keep"));
  let lock_fd =
    Unix.openfile (lpath ^ ".duck.lock") [ Unix.O_RDWR ] 0o600
  in
  Unix.lockf lock_fd Unix.F_LOCK 0;
  Unix.putenv "OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS" "200";
  let result_path = at "timeout.result" in
  let contender =
    match Unix.fork () with
    | 0 ->
        let state, wrote = kv_write lpath "k" "clobber" in
        let kind =
          match Duck_backend.last_error state with
          | Some e -> Duck_db.error_kind_to_string e.kind
          | None -> "<none>"
        in
        let msg_ok =
          match Duck_backend.last_error state with
          | Some e -> contains e.message "timed out after 200 ms"
          | None -> false
        in
        write_file result_path
          (Printf.sprintf "%b %s %b %b" wrote kind msg_ok
             (Duck_backend.broken_error state = None));
        Unix._exit 0
    | pid -> pid
  in
  ignore (Unix.waitpid [] contender);
  check "lock timeout refused, kind lock-timeout, broken clears"
    (read_file result_path = "false lock-timeout true true");
  Unix.lockf lock_fd Unix.F_ULOCK 0;
  Unix.close lock_fd;
  Unix.putenv "OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS" "";
  check "old value intact after lock timeout"
    (kv_read lpath "k" = Some "keep");
  check "writes recover after holder releases"
    (snd (kv_write lpath "k" "next") && kv_read lpath "k" = Some "next");

  (* ---- backend: initial-load lock fallback keeps kind ---- *)
  let ipath = at "initlock.db" in
  let seed_db = Duck_db.open_db () in
  die (Duck_db.kv_init seed_db);
  die (Duck_db.kv_set seed_db ~now_ms:1L "ik" "ivalue");
  die (Duck_db.save seed_db (ipath ^ ".duck"));
  let ilock_fd =
    Unix.openfile (ipath ^ ".duck.lock")
      [ Unix.O_CREAT; Unix.O_RDWR ] 0o600
  in
  Unix.lockf ilock_fd Unix.F_LOCK 0;
  Unix.putenv "OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS" "200";
  let iresult_path = at "initlock.result" in
  let child =
    match Unix.fork () with
    | 0 ->
        (* first touch of this path in the child: initial
           load cannot take the lock, falls back unlocked *)
        let seen =
          Duck_backend.with_duck "phase71" ipath token (fun state ->
              ( state.Duck_backend.broken = None,
                Duck_db.kv_get state.Duck_backend.duck "ik",
                (match Duck_backend.last_error state with
                 | Some e -> Duck_db.error_kind_to_string e.kind
                 | None -> "<none>") ))
        in
        write_file iresult_path
          (Printf.sprintf "%b %s %s" (let a, _, _ = seen in a)
             (match seen with _, Some v, _ -> v | _ -> "<none>")
             (let _, _, c = seen in c));
        Unix._exit 0
    | pid -> pid
  in
  ignore (Unix.waitpid [] child);
  Unix.lockf ilock_fd Unix.F_ULOCK 0;
  Unix.close ilock_fd;
  Unix.putenv "OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS" "";
  (* the locked operation itself still refuses (broken
     during the callback), but the unlocked initial load
     populated the state and the kind is kept *)
  check "initial-load lock timeout: load populated, kind kept"
    (read_file iresult_path = "false ivalue lock-timeout");

  Printf.printf "phase71: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

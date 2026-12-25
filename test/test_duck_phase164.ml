(* Phase 164: Duck_db pragma API -- the sqlite PRAGMA
   surface mapped honestly onto duck's own storage.
   Before this phase a caller could not ask page_count /
   journal_mode / synchronous / busy_timeout /
   foreign_keys / user_version at all, and the dump
   format conflated user_version with the internal
   schema version.  [pragma db name arg] returns sqlite
   -shaped rows ([pragma_value list]) with real values:
   page_size is the DUCKDB7 segment chunk granularity,
   page_count / freelist_count count those pages over
   the base file plus pending journal, journal_mode
   reports duck's real "append" mode, synchronous the
   real fsync policy (FULL), busy_timeout really bounds
   the per-db lock wait, foreign_keys really suspends
   raw-layer enforcement, user_version is a separate
   persisted header field, integrity_check is the
   phase-159 file walk plus an FK orphan scan,
   quick_check the shallow header/directory/journal
   walk without segment payload or FK verification.
   Known sqlite pragmas with no duck counterpart return
   an honest unsupported error; unknown names return
   no rows, exactly as sqlite.  Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db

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

let die_c = function
  | Ok x -> x
  | Error e -> failwith e.D.message

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let file_size path = (Unix.stat path).Unix.st_size

let pragma db name arg = D.pragma db name arg
let pragma_read db name = pragma db name None

let pragma_int db name =
  match pragma_read db name with
  | Ok [ D.Pragma_int n ] -> Some n
  | _ -> None

let pragma_texts db name =
  match pragma_read db name with
  | Ok rows ->
      Some
        (List.map
           (function
             | D.Pragma_text s -> s
             | D.Pragma_int n -> string_of_int n)
           rows)
  | Error _ -> None

let is_error = function Error _ -> true | Ok _ -> false

let flip_byte path offset =
  let fd = Unix.openfile path [ Unix.O_RDWR ] 0 in
  Fun.protect
    ~finally:(fun () -> Unix.close fd)
    (fun () ->
      ignore (Unix.lseek fd offset Unix.SEEK_SET);
      let buf = Bytes.create 1 in
      ignore (Unix.read fd buf 0 1);
      Bytes.set buf 0
        (Char.chr (Char.code (Bytes.get buf 0) lxor 0xff));
      ignore (Unix.lseek fd offset Unix.SEEK_SET);
      ignore (Unix.write fd buf 0 1))

let () =
  let dir = temp_dir "duck_phase164" in
  (* ---- fresh db defaults ---- *)
  let db = D.open_db () in
  check "page_size is segment chunk granularity"
    (pragma_int db "page_size" = Some 256);
  check "fresh page_count 0" (pragma_int db "page_count" = Some 0);
  check "fresh freelist_count 0"
    (pragma_int db "freelist_count" = Some 0);
  check "journal_mode reports real append mode"
    (pragma_texts db "journal_mode" = Some [ "append" ]);
  check "synchronous reports FULL (2)"
    (pragma_int db "synchronous" = Some 2);
  check "busy_timeout default infinite (-1)"
    (pragma_int db "busy_timeout" = Some (-1));
  check "foreign_keys default on (duck enforces)"
    (pragma_int db "foreign_keys" = Some 1);
  check "user_version default 0"
    (pragma_int db "user_version" = Some 0);
  check "schema_version read"
    (pragma_int db "schema_version" = Some 1);
  check "wal_autocheckpoint is compaction frame bound"
    (pragma_int db "wal_autocheckpoint" = Some 1024);
  check "name case/space/main-prefix insensitive"
    (pragma_int db " MAIN.Page_Size " = Some 256);
  (* ---- unknown vs known-unsupported ---- *)
  check "unknown pragma read is empty (sqlite shape)"
    (pragma_read db "no_such_pragma_xyz" = Ok []);
  check "unknown pragma write is empty (sqlite shape)"
    (pragma db "no_such_pragma_xyz" (Some "3") = Ok []);
  check "cache_size unsupported, no fake value"
    (is_error (pragma_read db "cache_size"));
  check "mmap_size write unsupported"
    (is_error (pragma db "mmap_size" (Some "4096")));
  check "application_id unsupported"
    (is_error (pragma_read db "application_id"));
  check "encoding unsupported"
    (is_error (pragma_read db "encoding"));
  check "auto_vacuum unsupported"
    (is_error (pragma_read db "auto_vacuum"));
  (* ---- read-only / fixed-policy writes ---- *)
  check "page_count write refused"
    (is_error (pragma db "page_count" (Some "10")));
  check "freelist_count write refused"
    (is_error (pragma db "freelist_count" (Some "0")));
  check "schema_version write refused"
    (is_error (pragma db "schema_version" (Some "2")));
  check "page_size write same value ok"
    (pragma db "page_size" (Some "256")
     = Ok [ D.Pragma_int 256 ]);
  check "page_size write other value unsupported"
    (is_error (pragma db "page_size" (Some "4096")));
  check "journal_mode write append ok"
    (pragma db "journal_mode" (Some "append")
     = Ok [ D.Pragma_text "append" ]);
  check "journal_mode write wal unsupported (not wal)"
    (is_error (pragma db "journal_mode" (Some "wal")));
  check "synchronous write FULL ok, no row"
    (pragma db "synchronous" (Some "FULL") = Ok []);
  check "synchronous write NORMAL refused (policy fixed)"
    (is_error (pragma db "synchronous" (Some "NORMAL")));
  check "synchronous still FULL after refused write"
    (pragma_int db "synchronous" = Some 2);
  (* ---- page_count / freelist over real file ---- *)
  let path = Filename.concat dir "pages.duck" in
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body" ]);
  for i = 1 to 200 do
    die
      (D.insert db "alpha"
         [ D.Int (Int64.of_int i);
           D.Text (String.make 500 'x') ])
  done;
  die (D.save db path);
  let pages1 = pragma_int db "page_count" in
  check "page_count matches file size / page_size"
    (pages1 = Some ((file_size path + 255) / 256)
    && pages1 > Some 100);
  check "freelist 0 right after snapshot"
    (pragma_int db "freelist_count" = Some 0);
  for i = 201 to 300 do
    die
      (D.insert db "alpha"
         [ D.Int (Int64.of_int i);
           D.Text (String.make 500 'y') ])
  done;
  die (D.save db path);
  check "page_count grows after journal append"
    (match (pages1, pragma_int db "page_count") with
     | Some a, Some b -> b > a
     | _ -> false);
  check "freelist counts journal-tail pages"
    (match pragma_int db "freelist_count" with
     | Some n -> n > 0
     | None -> false);
  ignore (die_c (D.vacuum_db db path));
  check "freelist 0 after vacuum folds journal"
    (pragma_int db "freelist_count" = Some 0);
  check "integrity_check healthy ok"
    (pragma_texts db "integrity_check" = Some [ "ok" ]);
  check "quick_check healthy ok"
    (pragma_texts db "quick_check" = Some [ "ok" ]);
  check "foreign_key_check healthy empty"
    (pragma_read db "foreign_key_check" = Ok []);
  (* ---- user_version persists, separate from schema ---- *)
  check "user_version write no row"
    (pragma db "user_version" (Some "42") = Ok []);
  check "user_version read back"
    (pragma_int db "user_version" = Some 42);
  check "schema_version untouched by user_version"
    (pragma_int db "schema_version" = Some 1);
  die (D.save db path);
  let db = die (D.load path) in
  check "user_version survives save/reopen"
    (pragma_int db "user_version" = Some 42);
  check "user_version negative refused"
    (is_error (pragma db "user_version" (Some "-1")));
  check "user_version non-integer refused"
    (is_error (pragma db "user_version" (Some "abc")));
  (* dump carries user_version and schema separately *)
  ignore (die_c (pragma db "user_version" (Some "7")));
  let dump_text, _ = die_c (D.dump_db db) in
  check "dump emits user_version=7"
    (let needle = "PRAGMA user_version=7;" in
     let rec find i =
       i + String.length needle <= String.length dump_text
       && (String.sub dump_text i (String.length needle)
           = needle
          || find (i + 1))
     in
     find 0);
  let db_imported, _ = die_c (D.import_dump dump_text) in
  check "import restores user_version 7, schema 1"
    (pragma_int db_imported "user_version" = Some 7
    && pragma_int db_imported "schema_version" = Some 1);
  (* pragma_file: read + persisted user_version write *)
  check "pragma_file user_version write"
    (D.pragma_file path "user_version" (Some "9") = Ok []);
  check "pragma_file write persisted"
    (D.pragma_file path "user_version" None
     = Ok [ D.Pragma_int 9 ]);
  check "pragma_file connection write refused"
    (is_error (D.pragma_file path "foreign_keys" (Some "OFF")));
  (* ---- foreign_keys really toggles enforcement ---- *)
  let fk_path = Filename.concat dir "fk.duck" in
  let db = D.open_db () in
  die (D.create_table db "project" [ "id" ]);
  die (D.create_table db "session_v2" [ "id"; "project_id" ]);
  check "orphan insert refused while foreign_keys on"
    (is_error
       (D.insert db "session_v2"
          [ D.Text "s1"; D.Text "ghost" ]));
  check "foreign_keys=OFF write no row"
    (pragma db "foreign_keys" (Some "OFF") = Ok []);
  check "foreign_keys read 0 after OFF"
    (pragma_int db "foreign_keys" = Some 0);
  die
    (D.insert db "session_v2" [ D.Text "s1"; D.Text "ghost" ]);
  check "orphan insert allowed while OFF"
    (List.length (die (D.select_all db "session_v2")) = 1);
  die (D.save db fk_path);
  check "foreign_key_check locates orphan"
    (match pragma_texts db "foreign_key_check" with
     | Some [ line ] ->
         String.length line > 0
     | _ -> false);
  check "integrity_check reports FK violation"
    (match pragma_texts db "integrity_check" with
     | Some lines -> lines <> [ "ok" ] && lines <> []
     | None -> false);
  check "quick_check skips FK scan (sqlite difference)"
    (pragma_texts db "quick_check" = Some [ "ok" ]);
  check "foreign_keys=ON write"
    (pragma db "foreign_keys" (Some "ON") = Ok []);
  check "orphan insert refused again after ON"
    (is_error
       (D.insert db "session_v2"
          [ D.Text "s2"; D.Text "ghost" ]));
  die (D.insert db "project" [ D.Text "p1" ]);
  die
    (D.insert db "session_v2" [ D.Text "s3"; D.Text "p1" ]);
  ignore
    (die
       (D.delete_where db "project" (fun _ -> true)));
  check "parent delete cascades while ON"
    (die (D.select_all db "session_v2")
     |> List.for_all (function
          | [ D.Text "s1"; _ ] -> true
          | _ -> false));
  check "foreign_keys bad value refused"
    (is_error (pragma db "foreign_keys" (Some "MAYBE")));
  (* ---- busy_timeout really bounds lock wait ---- *)
  check "busy_timeout write returns new value"
    (pragma db "busy_timeout" (Some "5000")
     = Ok [ D.Pragma_int 5000 ]);
  check "busy_timeout read back"
    (pragma_int db "busy_timeout" = Some 5000);
  check "busy_timeout below -1 refused"
    (is_error (pragma db "busy_timeout" (Some "-2")));
  ignore (die_c (pragma db "busy_timeout" (Some "50")));
  let outcome = ref "none" in
  D.with_lock db (fun () ->
      let th =
        Thread.create
          (fun () ->
            outcome :=
              try
                ignore (pragma_read db "page_size");
                "acquired"
              with D.Classified_error e ->
                if e.D.kind = D.Lock_timeout then "timeout"
                else "other:" ^ e.D.message)
          ()
      in
      Thread.join th);
  check "busy_timeout expires as Lock_timeout"
    (!outcome = "timeout");
  ignore (die_c (pragma db "busy_timeout" (Some "5000")));
  let outcome2 = ref "none" in
  D.with_lock db (fun () ->
      let th =
        Thread.create
          (fun () ->
            outcome2 :=
              try
                ignore (pragma_read db "page_size");
                "acquired"
              with D.Classified_error e ->
                "error:" ^ e.D.message)
          ()
      in
      Thread.delay 0.2;
      (* release by leaving with_lock, then join outside *)
      ignore th);
  (* child may still be finishing; give it a bounded wait *)
  let rec wait n =
    if !outcome2 = "none" && n > 0 then begin
      Thread.delay 0.05;
      wait (n - 1)
    end
  in
  wait 40;
  check "generous busy_timeout waits and acquires"
    (!outcome2 = "acquired");
  ignore (die_c (pragma db "busy_timeout" (Some "-1")));
  check "busy_timeout -1 restores infinite"
    (pragma_int db "busy_timeout" = Some (-1));
  (* ---- wal_autocheckpoint really sets bound ---- *)
  check "wal_autocheckpoint write returns value"
    (pragma db "wal_autocheckpoint" (Some "10")
     = Ok [ D.Pragma_int 10 ]);
  check "wal_autocheckpoint sets compaction frames"
    (fst (D.journal_compaction_thresholds db) = 10);
  check "wal_autocheckpoint 0 refused (no disable)"
    (is_error (pragma db "wal_autocheckpoint" (Some "0")));
  (* ---- integrity vs quick on segment corruption ---- *)
  let corrupt_path = Filename.concat dir "corrupt.duck" in
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body" ]);
  for i = 1 to 200 do
    die
      (D.insert db "alpha"
         [ D.Int (Int64.of_int i);
           D.Text (String.make 500 'z') ])
  done;
  die (D.save db corrupt_path);
  let db = die (D.load corrupt_path) in
  flip_byte corrupt_path (file_size corrupt_path / 2);
  check "integrity_check locates segment corruption"
    (match pragma_texts db "integrity_check" with
     | Some lines -> lines <> [ "ok" ] && lines <> []
     | None -> false);
  check "quick_check skips segment payload verification"
    (pragma_texts db "quick_check" = Some [ "ok" ]);
  check "pragma_file integrity_check reports corruption"
    (match D.pragma_file corrupt_path "integrity_check" None with
     | Ok rows -> rows <> [ D.Pragma_text "ok" ] && rows <> []
     | Error _ -> false);
  (* journal-tail corruption: both walks see it *)
  let jpath = Filename.concat dir "journal.duck" in
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body" ]);
  die (D.insert db "alpha" [ D.Int 1L; D.Text "one" ]);
  die (D.save db jpath);
  let db = die (D.load jpath) in
  die (D.insert db "alpha" [ D.Int 2L; D.Text "two" ]);
  die (D.save db jpath);
  let db = die (D.load jpath) in
  flip_byte jpath (file_size jpath - 20);
  check "quick_check catches journal frame corruption"
    (match pragma_texts db "quick_check" with
     | Some lines -> lines <> [ "ok" ] && lines <> []
     | None -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

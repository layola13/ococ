(* Phase 165: Duck_db ATTACH/DETACH API -- sqlite
   multi-database semantics over duck files.  Before
   this phase a db handle knew exactly one file: no
   attach, no schema-qualified table names, no detach.
   [attach_db db ~name ~path] mounts another .duck
   file as a named schema (creating an empty duck db
   when the file is missing, exactly as sqlite ATTACH
   creates; [~read_only:true] refuses a missing file
   and all writes), [create_table_qualified] /
   [insert_qualified] / [select_all_qualified] /
   [delete_where_qualified] address [schema.table]
   (unqualified and [main.table] stay the main db),
   [detach_db] flushes the attached file and unmounts
   it, after which qualified access is refused.
   Duplicate attach / detach of an unmounted name /
   main+temp names / the SQLITE_MAX_ATTACHED bound
   refuse with sqlite-shaped messages; missing-dir,
   corrupt and unsupported files keep their phase-71
   error kinds.  Synthetic data only. *)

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

let kind_of = function
  | Error e -> Some e.D.kind
  | Ok _ -> None

let msg_has needle = function
  | Error e ->
      let s = e.D.message in
      let rec find i =
        i + String.length needle <= String.length s
        && (String.sub s i (String.length needle) = needle
           || find (i + 1))
      in
      find 0
  | Ok _ -> false

let () =
  let dir = temp_dir "duck_phase165" in
  let main_path = Filename.concat dir "main.duck" in
  let aux_path = Filename.concat dir "aux.duck" in
  (* seed aux file standalone *)
  let aux = D.open_db () in
  die (D.create_table aux "notes" [ "id"; "body" ]);
  die (D.insert aux "notes" [ D.Int 1L; D.Text "seed" ]);
  die (D.save aux aux_path);
  (* main db with its own table *)
  let db = D.open_db () in
  die (D.create_table db "notes" [ "id"; "body" ]);
  die (D.insert db "notes" [ D.Int 99L; D.Text "main" ]);
  die (D.save db main_path);
  check "no attachments initially"
    (D.attached_databases db = []);
  check "qualified access before attach refused"
    (msg_has "no such schema: aux"
       (D.select_all_qualified_classified db "aux.notes"));
  (* ---- attach + qualified read/write ---- *)
  die_c (D.attach_db_classified db ~name:"aux" ~path:aux_path ());
  check "attached_databases lists aux"
    (match D.attached_databases db with
     | [ a ] ->
         a.D.att_name = "aux" && a.D.att_path = aux_path
         && not a.D.att_read_only
     | _ -> false);
  check "aux.notes reads seeded row, not main's"
    (die_c (D.select_all_qualified_classified db "aux.notes")
     = [ [ D.Int 1L; D.Text "seed" ] ]);
  check "main.notes qualified = unqualified"
    (die_c (D.select_all_qualified_classified db "main.notes")
     = die (D.select_all db "notes"));
  check "schema name case-insensitive (sqlite)"
    (die_c (D.select_all_qualified_classified db "AUX.notes")
     = [ [ D.Int 1L; D.Text "seed" ] ]);
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 2L; D.Text "via-attach" ]);
  check "qualified insert visible in aux"
    (List.length
       (die_c (D.select_all_qualified_classified db "aux.notes"))
     = 2);
  check "qualified insert did not touch main.notes"
    (List.length (die (D.select_all db "notes")) = 1);
  die_c
    (D.create_table_qualified_classified db "aux.extra"
       [ "k" ]);
  die_c (D.insert_qualified_classified db "aux.extra" [ D.Text "v" ]);
  check "create+insert in attached schema"
    (die_c (D.select_all_qualified_classified db "aux.extra")
     = [ [ D.Text "v" ] ]);
  check "create existing qualified table refused"
    (msg_has "table exists"
       (D.create_table_qualified_classified db "aux.extra" [ "k" ]));
  check "insert into missing qualified table refused"
    (msg_has "no such table"
       (D.insert_qualified_classified db "aux.nope" [ D.Text "v" ]));
  let removed =
    die_c
      (D.delete_where_qualified_classified db "aux.notes"
         (fun row -> row = [ D.Int 2L; D.Text "via-attach" ]))
  in
  check "qualified delete removes one" (removed = 1);
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 3L; D.Text "persist-me" ]);
  (* ---- duplicate / reserved / invalid names ---- *)
  check "duplicate attach same name refused (sqlite msg)"
    (msg_has "database aux is already in use"
       (D.attach_db_classified db ~name:"aux" ~path:aux_path ()));
  check "duplicate attach case-variant refused"
    (msg_has "already in use"
       (D.attach_db_classified db ~name:"AUX" ~path:aux_path ()));
  check "attach as main refused"
    (msg_has "already in use"
       (D.attach_db_classified db ~name:"main" ~path:aux_path ()));
  check "attach as temp refused"
    (msg_has "already in use"
       (D.attach_db_classified db ~name:"temp" ~path:aux_path ()));
  check "attach empty name refused"
    (kind_of (D.attach_db_classified db ~name:"" ~path:aux_path ())
     = Some D.Other_error);
  check "attach dotted name refused"
    (kind_of
       (D.attach_db_classified db ~name:"a.b" ~path:aux_path ())
     = Some D.Other_error);
  check "same file under second name refused"
    (msg_has "already attached"
       (D.attach_db_classified db ~name:"aux2" ~path:aux_path ()));
  check "attaching main's own file refused"
    (msg_has "already attached"
       (D.attach_db_classified db ~name:"self" ~path:main_path ()));
  (* ---- detach flushes, then access refused ---- *)
  die_c (D.detach_db_classified db ~name:"aux");
  check "attached list empty after detach"
    (D.attached_databases db = []);
  check "qualified access after detach refused"
    (msg_has "no such schema: aux"
       (D.select_all_qualified_classified db "aux.notes"));
  check "qualified write after detach refused"
    (msg_has "no such schema: aux"
       (D.insert_qualified_classified db "aux.notes"
          [ D.Int 4L; D.Text "x" ]));
  check "detach unmounted name refused (sqlite msg)"
    (msg_has "no such database: aux"
       (D.detach_db_classified db ~name:"aux"));
  check "detach main refused"
    (msg_has "cannot detach"
       (D.detach_db_classified db ~name:"main"));
  (* detach flushed: standalone load sees the writes *)
  let aux2 = die (D.load aux_path) in
  check "detach flushed qualified writes to aux file"
    (die (D.select_all aux2 "notes")
     = [ [ D.Int 1L; D.Text "seed" ];
         [ D.Int 3L; D.Text "persist-me" ] ]
    && die (D.select_all aux2 "extra") = [ [ D.Text "v" ] ]);
  (* re-attach after detach works *)
  die_c (D.attach_db_classified db ~name:"aux" ~path:aux_path ());
  check "re-attach after detach reads flushed rows"
    (List.length
       (die_c (D.select_all_qualified_classified db "aux.notes"))
     = 2);
  die_c (D.detach_db_classified db ~name:"AUX");
  check "detach is case-insensitive"
    (D.attached_databases db = []);
  (* ---- missing file: sqlite creates, read_only refuses ---- *)
  let new_path = Filename.concat dir "fresh.duck" in
  die_c (D.attach_db_classified db ~name:"fresh" ~path:new_path ());
  check "attach missing file creates it (sqlite)"
    (Sys.file_exists new_path);
  die_c (D.create_table_qualified_classified db "fresh.t" [ "k" ]);
  die_c (D.insert_qualified_classified db "fresh.t" [ D.Int 7L ]);
  die_c (D.detach_db_classified db ~name:"fresh");
  let fresh = die (D.load new_path) in
  check "created-on-attach file persists rows"
    (die (D.select_all fresh "t") = [ [ D.Int 7L ] ]);
  let missing_ro = Filename.concat dir "missing_ro.duck" in
  check "read_only attach of missing file is Io_error"
    (kind_of
       (D.attach_db_classified db ~name:"ro" ~path:missing_ro
          ~read_only:true ())
     = Some D.Io_error);
  check "failed attach leaves no schema behind"
    (D.attached_databases db = []);
  check "attach into missing directory is Io_error"
    (kind_of
       (D.attach_db_classified db ~name:"nodir"
          ~path:(Filename.concat dir "no/such/x.duck") ())
     = Some D.Io_error);
  (* ---- corrupt / unsupported keep phase-71 kinds ---- *)
  let corrupt_path = Filename.concat dir "corrupt.duck" in
  let oc = open_out_bin corrupt_path in
  output_string oc "this is not a duck file at all........";
  close_out oc;
  check "attach corrupt file is Corrupt_file"
    (kind_of
       (D.attach_db_classified db ~name:"bad" ~path:corrupt_path ())
     = Some D.Corrupt_file);
  let future_path = Filename.concat dir "future.duck" in
  let oc = open_out_bin future_path in
  output_string oc "DUCKDB99future-format-bytes........";
  close_out oc;
  check "attach future format is Unsupported_file"
    (kind_of
       (D.attach_db_classified db ~name:"fut" ~path:future_path ())
     = Some D.Unsupported_file);
  check "attach a directory is Io_error"
    (kind_of (D.attach_db_classified db ~name:"d" ~path:dir ())
     = Some D.Io_error);
  (* ---- read_only attach: reads ok, writes refused ---- *)
  die_c
    (D.attach_db_classified db ~name:"ro" ~path:aux_path
       ~read_only:true ());
  check "read_only flag reported"
    (match D.attached_databases db with
     | [ a ] -> a.D.att_read_only
     | _ -> false);
  check "read_only qualified read ok"
    (List.length
       (die_c (D.select_all_qualified_classified db "ro.notes"))
     = 2);
  check "read_only qualified insert refused (sqlite msg)"
    (msg_has "readonly"
       (D.insert_qualified_classified db "ro.notes"
          [ D.Int 9L; D.Text "x" ]));
  check "read_only qualified create refused"
    (msg_has "readonly"
       (D.create_table_qualified_classified db "ro.newt" [ "k" ]));
  check "read_only qualified delete refused"
    (msg_has "readonly"
       (D.delete_where_qualified_classified db "ro.notes"
          (fun _ -> true)));
  die_c (D.detach_db_classified db ~name:"ro");
  (* ---- save_schema flushes without detach ---- *)
  die_c (D.attach_db_classified db ~name:"aux" ~path:aux_path ());
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 5L; D.Text "saved-explicitly" ]);
  die_c (D.save_schema_classified db ~name:"aux");
  let aux3 = die (D.load aux_path) in
  check "save_schema flushed while still attached"
    (List.length (die (D.select_all aux3 "notes")) = 3);
  check "save_schema unmounted refused"
    (msg_has "no such database: nope"
       (D.save_schema_classified db ~name:"nope"));
  die_c (D.detach_db_classified db ~name:"aux");
  (* ---- multiple schemas at once + bound ---- *)
  let p2 = Filename.concat dir "second.duck" in
  die_c (D.attach_db_classified db ~name:"one" ~path:aux_path ());
  die_c (D.attach_db_classified db ~name:"two" ~path:p2 ());
  check "two schemas attached at once"
    (List.length (D.attached_databases db) = 2);
  die_c (D.create_table_qualified_classified db "two.notes" [ "id"; "body" ]);
  die_c
    (D.insert_qualified_classified db "two.notes"
       [ D.Int 1L; D.Text "in-two" ]);
  check "same table name in two schemas independent"
    (die_c (D.select_all_qualified_classified db "two.notes")
     = [ [ D.Int 1L; D.Text "in-two" ] ]
    && List.length
         (die_c (D.select_all_qualified_classified db "one.notes"))
       = 3);
  die_c (D.detach_db_classified db ~name:"one");
  die_c (D.detach_db_classified db ~name:"two");
  (* SQLITE_MAX_ATTACHED = 10 *)
  for i = 1 to 10 do
    die_c
      (D.attach_db_classified db
         ~name:("s" ^ string_of_int i)
         ~path:(Filename.concat dir ("s" ^ string_of_int i ^ ".duck"))
         ())
  done;
  check "10 attached schemas ok"
    (List.length (D.attached_databases db) = 10);
  check "11th attach refused at bound"
    (msg_has "too many attached databases"
       (D.attach_db_classified db ~name:"s11"
          ~path:(Filename.concat dir "s11.duck") ()));
  for i = 1 to 10 do
    die_c (D.detach_db_classified db ~name:("s" ^ string_of_int i))
  done;
  check "all detached" (D.attached_databases db = []);
  (* string wrappers *)
  check "string wrapper attach/detach"
    (match D.attach_db db ~name:"w" ~path:aux_path () with
     | Ok () -> (
         match D.detach_db db ~name:"w" with
         | Ok () -> true
         | Error _ -> false)
     | Error _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

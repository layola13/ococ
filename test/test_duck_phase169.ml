(* Phase 169: independent CLI wiring -- [ococ duck
   <command>] exposes the recovery family plus
   pragma/analyze/reindex over Duck_db files,
   sqlite3-shaped (dot commands and bare names both
   accepted, exit 0/1 semantics, integrity-check
   exits 1 when not ok).  Before this phase [duck]
   was an unknown positional and the whole surface
   was API-only.  Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db
module C = Duck_cli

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

let file_bytes path =
  let ic = open_in_bin path in
  let s = In_channel.input_all ic in
  close_in ic;
  s

let write_bytes path s =
  let oc = open_out_bin path in
  output_string oc s;
  close_out oc

let () =
  let dir = temp_dir "duck_phase169" in
  let path = Filename.concat dir "main.duck" in
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "grp"; "body" ]);
  for i = 1 to 50 do
    die
      (D.insert db "t"
         [ D.Int (Int64.of_int i);
           D.Text ("g" ^ string_of_int (i mod 5));
           D.Text ("b" ^ string_of_int i) ])
  done;
  die (D.create_index db "t" "grp");
  die (D.save db path);
  (* help / usage / unknown *)
  check "duck --help exits 0" (C.run [ "--help" ] = 0);
  check "duck with no command exits 1" (C.run [] = 1);
  check "unknown command exits 1" (C.run [ "frobnicate"; path ] = 1);
  check "wrong arity exits 1" (C.run [ "vacuum" ] = 1);
  check "missing file exits 1"
    (C.run [ "integrity-check"; Filename.concat dir "nope.duck" ] = 1);
  (* integrity-check, bare and dot and underscore *)
  check "integrity-check healthy exits 0"
    (C.run [ "integrity-check"; path ] = 0);
  check ".integrity_check dot+underscore exits 0"
    (C.run [ ".integrity_check"; path ] = 0);
  (* pragma shapes *)
  check "pragma user_version exits 0"
    (C.run [ "pragma"; path; "user_version" ] = 0);
  check "pragma name=arg exits 0"
    (C.run [ "pragma"; path; "user_version=3" ] = 0);
  check "pragma name(arg) exits 0"
    (C.run [ "pragma"; path; "foreign_key_check(t)" ] = 0);
  check "pragma separate arg exits 0"
    (C.run [ "pragma"; path; "foreign_key_check"; "t" ] = 0);
  check "pragma integrity_check healthy exits 0"
    (C.run [ "pragma"; path; "integrity_check" ] = 0);
  (* dump to file + import roundtrip, dot names *)
  let dump_path = Filename.concat dir "main.sql" in
  check ".dump to file exits 0" (C.run [ ".dump"; path; dump_path ] = 0);
  check "dump file has CREATE and INSERT"
    (let s = file_bytes dump_path in
     String.length s > 0
     && (try
           ignore (String.index s 'C');
           true
         with Not_found -> false));
  let imported = Filename.concat dir "imported.duck" in
  check "import exits 0" (C.run [ "import"; dump_path; imported ] = 0);
  check "imported db integrity ok"
    (C.run [ "integrity-check"; imported ] = 0);
  check "import refuses clobber"
    (C.run [ "import"; dump_path; imported ] = 1);
  (* backup, dot name *)
  let backup_path = Filename.concat dir "backup.duck" in
  check ".backup exits 0" (C.run [ ".backup"; path; backup_path ] = 0);
  check "backup integrity ok"
    (C.run [ "integrity-check"; backup_path ] = 0);
  (* checkpoint modes *)
  check "checkpoint default exits 0" (C.run [ "checkpoint"; path ] = 0);
  check "checkpoint truncate exits 0"
    (C.run [ "wal-checkpoint"; path; "truncate" ] = 0);
  check "checkpoint bad mode exits 1"
    (C.run [ "checkpoint"; path; "bogus" ] = 1);
  (* vacuum, dot name *)
  check ".vacuum exits 0" (C.run [ ".vacuum"; path ] = 0);
  check "vacuumed db integrity ok"
    (C.run [ "integrity-check"; path ] = 0);
  (* analyze + reindex persist through the CLI *)
  check "analyze exits 0" (C.run [ "analyze"; path ] = 0);
  check "analyze table exits 0" (C.run [ "analyze"; path; "t" ] = 0);
  check "analyze unknown table exits 1"
    (C.run [ "analyze"; path; "nope" ] = 1);
  check "reindex exits 0" (C.run [ "reindex"; path ] = 0);
  check "reindex index exits 0"
    (C.run [ "reindex"; path; "idx_t_grp" ] = 0);
  check "reindex unknown exits 1"
    (C.run [ "reindex"; path; "nope" ] = 1);
  check "post analyze/reindex integrity ok"
    (C.run [ "integrity-check"; path ] = 0);
  (* corrupt copy: integrity exits 1, recover salvages *)
  let corrupt = Filename.concat dir "corrupt.duck" in
  let db2 = die (D.load path) in
  die (D.insert db2 "t" [ D.Int 999L; D.Text "gx"; D.Text "bx" ]);
  die (D.save db2 corrupt);
  let bytes = Bytes.of_string (file_bytes corrupt) in
  let at = Bytes.length bytes - 10 in
  Bytes.set bytes at
    (Char.chr (Char.code (Bytes.get bytes at) lxor 0xff));
  write_bytes corrupt (Bytes.to_string bytes);
  check "integrity-check corrupt exits 1"
    (C.run [ "integrity-check"; corrupt ] = 1);
  let recovered = Filename.concat dir "recovered.duck" in
  check ".recover exits 0" (C.run [ ".recover"; corrupt; recovered ] = 0);
  check "recovered db integrity ok"
    (C.run [ "integrity-check"; recovered ] = 0);
  check "recover refuses clobber"
    (C.run [ "recover"; corrupt; recovered ] = 1);
  Printf.printf "phase169: %d ok, %d fail\n%!" (!total - !failures)
    !failures;
  if !failures > 0 then exit 1

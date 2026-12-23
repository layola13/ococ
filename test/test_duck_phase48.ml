(* Phase 48: cold first list.  Long single-key lists
   (>= 8 snapshot rows) fetch through the batch
   span-coalesced path instead of one lseek+read per
   row / 256-byte sub-chunk; order, verification and
   error semantics unchanged.  kv fsync semantics
   unchanged (group commit measured, not taken).
   Synthetic data only, isolated temp dirs. *)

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

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let build path n sz sessions =
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "msgs" [ "id"; "session_id"; "data" ]);
  die (Duck_db.create_index db "msgs" "session_id");
  die (Duck_db.create_index db "msgs" "id");
  for i = 0 to n - 1 do
    die
      (Duck_db.insert db "msgs"
         [ Duck_db.Text ("m" ^ string_of_int i);
           Duck_db.Text ("ses" ^ string_of_int (i mod sessions));
           Duck_db.Text (String.make sz 'x' ^ string_of_int i) ])
  done;
  die (Duck_db.save db path)

let list_ids db session =
  match
    Duck_db.lookup_by db "msgs" "session_id" (Duck_db.Text session)
  with
  | Error _ -> None
  | Ok rows ->
      Some
        (List.map
           (function
             | Duck_db.Text id :: _ -> id | _ -> "?")
           rows)

let expect_ids n sessions session_idx =
  let rec go i acc =
    if i < 0 then acc
    else
      go (i - 1)
        (if i mod sessions = session_idx then
           ("m" ^ string_of_int i) :: acc
         else acc)
  in
  go (n - 1) []

let () =
  let dir = temp_dir "duck_phase48" in
  (* plain snapshot rows: 2000 x 2KiB, one session *)
  let p1 = Filename.concat dir "plain.duck" in
  build p1 2000 2048 1;
  let db = die (Duck_db.open_file p1) in
  check "long plain list order after reopen"
    (list_ids db "ses0" = Some (expect_ids 2000 1 0));
  check "long plain list repeat (warm) same"
    (list_ids db "ses0" = Some (expect_ids 2000 1 0));
  check "empty list" (list_ids db "nope" = Some []);
  (* packed rows: 2000 x 512B *)
  let p2 = Filename.concat dir "packed.duck" in
  build p2 2000 512 1;
  let db2 = die (Duck_db.open_file p2) in
  check "long packed list order after reopen"
    (list_ids db2 "ses0" = Some (expect_ids 2000 1 0));
  (* interleaved sessions: scattered rows, same answer *)
  let p3 = Filename.concat dir "mix.duck" in
  build p3 2000 2048 20;
  let db3 = die (Duck_db.open_file p3) in
  check "interleaved session list order"
    (list_ids db3 "ses7" = Some (expect_ids 2000 20 7));
  (* single index block shape (sorted fast path) *)
  let p4 = Filename.concat dir "small.duck" in
  build p4 100 2048 1;
  let db4 = die (Duck_db.open_file p4) in
  check "single-block list order"
    (list_ids db4 "ses0" = Some (expect_ids 100 1 0));
  (* below batch threshold *)
  let p5 = Filename.concat dir "tiny.duck" in
  build p5 5 2048 1;
  let db5 = die (Duck_db.open_file p5) in
  check "tiny list order" (list_ids db5 "ses0" = Some (expect_ids 5 1 0));
  (* overlay rows appended after reopen join the list *)
  let db6 = die (Duck_db.open_file p1) in
  for i = 2000 to 2009 do
    die
      (Duck_db.insert db6 "msgs"
         [ Duck_db.Text ("m" ^ string_of_int i);
           Duck_db.Text "ses0";
           Duck_db.Text (String.make 2048 'y' ^ string_of_int i) ])
  done;
  die (Duck_db.save db6 p1);
  let db6' = die (Duck_db.open_file p1) in
  check "list after journal appends order"
    (list_ids db6' "ses0" = Some (expect_ids 2010 1 0));
  (* corrupt one row's bytes in a copy: whole list errors *)
  let p7 = Filename.concat dir "corrupt.duck" in
  build p7 2000 2048 1;
  let ic = open_in_bin p7 in
  let data =
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let needle = String.make 64 'x' in
  let rec find i =
    if i + 64 > String.length data then failwith "needle"
    else if String.sub data i 64 = needle then i
    else find (i + 1)
  in
  let at = find 0 + 10 in
  let bytes = Bytes.of_string data in
  Bytes.set bytes at 'z';
  let oc = open_out_bin p7 in
  output_bytes oc bytes;
  close_out oc;
  let db7 = die (Duck_db.open_file p7) in
  check "corrupt row fails whole long list"
    (list_ids db7 "ses0" = None);
  (* kv durability semantics unchanged: set, save, reopen *)
  let p8 = Filename.concat dir "kv.duck" in
  let db8 = Duck_db.open_db () in
  die (Duck_db.kv_init db8);
  die (Duck_db.save db8 p8);
  for i = 0 to 49 do
    die
      (Duck_db.kv_set db8 ~now_ms:(Int64.of_int i)
         ("k" ^ string_of_int i) ("v" ^ string_of_int i));
    die (Duck_db.save db8 p8)
  done;
  let db8' = die (Duck_db.open_file p8) in
  check "kv sets durable after reopen"
    (Duck_db.kv_get db8' "k0" = Some "v0"
     && Duck_db.kv_get db8' "k49" = Some "v49");
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

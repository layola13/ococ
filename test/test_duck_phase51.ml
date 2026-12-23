(* Phase 51: adaptive span gap for sparse scattered
   cold lists.  Span fetches start narrow (gap <= 8 KiB,
   span <= 1 MiB) and widen (gap <= 1 MiB, span <=
   8 MiB) for the rest of the fetch after two small-span
   reads prove cold (>= 1ms); warm fetches keep the
   narrow plan exactly.  Order, verification and error
   semantics unchanged; gap bytes are read but never
   verified, as before.  Synthetic data only, isolated
   temp dirs.  Timing itself is not asserted (flaky);
   the adapt state machine is pinned directly and the
   fetch paths are checked for identical answers. *)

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

(* data marker char encodes the session so a gap row
   can be corrupted by searching its marker run *)
let build path n sz sessions =
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "msgs" [ "id"; "session_id"; "data" ]);
  die (Duck_db.create_index db "msgs" "session_id");
  die (Duck_db.create_index db "msgs" "id");
  for i = 0 to n - 1 do
    let ses = i mod sessions in
    die
      (Duck_db.insert db "msgs"
         [ Duck_db.Text ("m" ^ string_of_int i);
           Duck_db.Text ("ses" ^ string_of_int ses);
           Duck_db.Text
             (String.make sz (Char.chr (65 + (ses mod 26)))
              ^ string_of_int i) ])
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

let many_ids db keys =
  match Duck_db.lookup_many_by db "msgs" "id" keys with
  | Error _ -> None
  | Ok per_key ->
      Some
        (List.map
           (List.map (function
             | Duck_db.Text id :: _ -> id | _ -> "?"))
           per_key)

let corrupt_run path marker =
  let ic = open_in_bin path in
  let data =
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let needle = String.make 64 marker in
  let rec find i =
    if i + 64 > String.length data then failwith "needle"
    else if String.sub data i 64 = needle then i
    else find (i + 1)
  in
  let at = find 0 + 10 in
  let bytes = Bytes.of_string data in
  Bytes.set bytes at 'z';
  let oc = open_out_bin path in
  output_bytes oc bytes;
  close_out oc

let () =
  (* adapt state machine, pinned directly *)
  let a = Duck_db.span_adapt_create () in
  check "adapt starts narrow"
    (Duck_db.span_gap_bound a = 8192
     && Duck_db.span_len_bound a = 1024 * 1024);
  Duck_db.span_adapt_observe a 2048 0.000_002;
  Duck_db.span_adapt_observe a 2048 0.000_002;
  check "fast small reads never widen"
    (Duck_db.span_gap_bound a = 8192);
  Duck_db.span_adapt_observe a (512 * 1024) 0.050;
  Duck_db.span_adapt_observe a (512 * 1024) 0.050;
  check "slow large-span reads do not count"
    (Duck_db.span_gap_bound a = 8192);
  Duck_db.span_adapt_observe a 2048 0.002;
  check "one slow small read still narrow"
    (Duck_db.span_gap_bound a = 8192);
  Duck_db.span_adapt_observe a 2048 0.002;
  check "two slow small reads widen"
    (Duck_db.span_gap_bound a = 1024 * 1024
     && Duck_db.span_len_bound a = 8 * 1024 * 1024);
  let dir = temp_dir "duck_phase51" in
  (* sparse plain rows: 100 sessions x 30 x 2KiB *)
  let p1 = Filename.concat dir "sparse.duck" in
  build p1 3000 2048 100;
  let db = die (Duck_db.open_file p1) in
  check "sparse plain list order after reopen"
    (list_ids db "ses0" = Some (expect_ids 3000 100 0));
  check "sparse plain list repeat (warm) same"
    (list_ids db "ses0" = Some (expect_ids 3000 100 0));
  check "sparse plain other session order"
    (list_ids db "ses37" = Some (expect_ids 3000 100 37));
  (* scattered batch lookup, plain rows *)
  let keys =
    List.init 30 (fun i ->
        Duck_db.Text ("m" ^ string_of_int (i * 100)))
  in
  check "scattered lookup_many_by plain order"
    (many_ids db keys
     = Some
         (List.init 30 (fun i ->
              [ "m" ^ string_of_int (i * 100) ])));
  (* sparse packed rows: 100 sessions x 30 x 512B *)
  let p2 = Filename.concat dir "packed.duck" in
  build p2 3000 512 100;
  let db2 = die (Duck_db.open_file p2) in
  check "sparse packed list order after reopen"
    (list_ids db2 "ses0" = Some (expect_ids 3000 100 0));
  check "scattered lookup_many_by packed order"
    (many_ids db2 keys
     = Some
         (List.init 30 (fun i ->
              [ "m" ^ string_of_int (i * 100) ])));
  (* corrupt a needed row: whole sparse list errors *)
  let p3 = Filename.concat dir "corrupt.duck" in
  build p3 3000 2048 100;
  corrupt_run p3 'A';
  let db3 = die (Duck_db.open_file p3) in
  check "corrupt needed row fails whole sparse list"
    (list_ids db3 "ses0" = None);
  (* corrupt a gap row (ses1 marker 'B'): ses0 list is
     unaffected whether or not the fetch widened (gap
     bytes unverified), ses1 list errors *)
  let p4 = Filename.concat dir "gap.duck" in
  build p4 3000 2048 100;
  corrupt_run p4 'B';
  let db4 = die (Duck_db.open_file p4) in
  check "corrupt gap row does not fail sparse list"
    (list_ids db4 "ses0" = Some (expect_ids 3000 100 0));
  check "corrupt gap row fails its own list"
    (list_ids db4 "ses1" = None);
  (* journal appends join the sparse list *)
  let db5 = die (Duck_db.open_file p1) in
  for i = 3000 to 3009 do
    die
      (Duck_db.insert db5 "msgs"
         [ Duck_db.Text ("m" ^ string_of_int i);
           Duck_db.Text "ses0";
           Duck_db.Text (String.make 2048 'A' ^ string_of_int i) ])
  done;
  die (Duck_db.save db5 p1);
  let db5' = die (Duck_db.open_file p1) in
  check "sparse list after journal appends order"
    (list_ids db5' "ses0"
     = Some
         (expect_ids 3000 100 0
          @ List.init 10 (fun i ->
                "m" ^ string_of_int (3000 + i))));
  (* dense and tiny shapes unchanged *)
  let p6 = Filename.concat dir "dense.duck" in
  build p6 2000 2048 1;
  let db6 = die (Duck_db.open_file p6) in
  check "dense list order"
    (list_ids db6 "ses0" = Some (expect_ids 2000 1 0));
  check "empty list" (list_ids db6 "nope" = Some []);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

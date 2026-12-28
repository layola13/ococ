(* Phase 85: query-path classified errors.

   Phase 71 classified open/save only; generic query
   failures (select_all / lookup_by / lookup_meta_by /
   lookup_many_by / lookup_many_meta_by /
   prefetch_index / materialize) were bare strings, so a
   caller had to match English prefixes ("corrupt db
   file:" vs "load:" vs "no such ...") to tell file
   corruption from an OS refusal from a caller-shape
   refusal.  Worse, journal replay re-raised a
   materialize failure's message as [Corrupt], giving
   "corrupt db file: corrupt db file: ..." on load and
   misclassifying io/other materialize failures as
   corrupt.

   This phase adds [_classified] twins for the generic
   query entries (kind at the raise site, historical
   message verbatim; string forms are wrappers), and
   passes the materialize classification through journal
   replay and the index-cache build.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase85.exe
     _build/default/test/test_duck_phase85.exe *)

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

let find_last data needle =
  let n = String.length data and m = String.length needle in
  let rec go i acc =
    if i + m > n then acc
    else go (i + 1) (if String.sub data i m = needle then Some i else acc)
  in
  go 0 None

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

(* classified message must equal the historical string
   error from the twin call (repeatable failure states) *)
let same_msg classified string_result =
  match (msg_of classified, string_result) with
  | Some m, Error s -> m = s
  | _ -> false

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "id"; "body" ]);
  die (Duck_db.create_index db "defs" "id");
  die (Duck_db.create_table db "names" [ "name"; "body" ]);
  die (Duck_db.create_index db "names" "name");
  for i = 1 to 200 do
    die
      (Duck_db.insert db "defs"
         [ Duck_db.Int (Int64.of_int i);
           Duck_db.Text (Printf.sprintf "body%05d" i) ]);
    die
      (Duck_db.insert db "names"
         [ Duck_db.Text (Printf.sprintf "k%05d" i);
           Duck_db.Text (Printf.sprintf "nbody%05d" i) ])
  done;
  die (Duck_db.save db path)

let () =
  let dir = temp_dir "duck_phase85" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = string results ---- *)
  let db = die (Duck_db.load clean) in
  check "select_all_classified ok = string"
    (Duck_db.select_all_classified db "defs"
     = Result.map_error
         (fun m -> { Duck_db.kind = Duck_db.Other_error; message = m })
         (Duck_db.select_all db "defs")
    && match Duck_db.select_all_classified db "defs" with
       | Ok rows -> List.length rows = 200
       | Error _ -> false);
  let db = die (Duck_db.load clean) in
  check "lookup_by_classified ok"
    (match
       Duck_db.lookup_by_classified db "defs" "id" (Duck_db.Int 42L)
     with
     | Ok [ [ Duck_db.Int 42L; Duck_db.Text "body00042" ] ] -> true
     | _ -> false);
  check "lookup_meta_by_classified ok"
    (match
       Duck_db.lookup_meta_by_classified db "defs" "id"
         (Duck_db.Int 42L)
     with
     | Ok [ _ ] -> true
     | _ -> false);
  check "lookup_many_by_classified ok"
    (match
       Duck_db.lookup_many_by_classified db "defs" "id"
         [ Duck_db.Int 1L; Duck_db.Int 42L; Duck_db.Int 999L ]
     with
     | Ok [ [ _ ]; [ _ ]; [] ] -> true
     | _ -> false);
  check "lookup_many_meta_by_classified ok"
    (match
       Duck_db.lookup_many_meta_by_classified db "defs" "id"
         [ Duck_db.Int 1L; Duck_db.Int 42L ]
     with
     | Ok [ [ _ ]; [ _ ] ] -> true
     | _ -> false);
  check "prefetch_index_classified ok"
    (match Duck_db.prefetch_index_classified db "defs" "id" with
     | Ok _ -> true
     | Error _ -> false);
  check "materialize_table_classified ok"
    (Duck_db.materialize_table_classified db "names" = Ok ());

  (* ---- other: caller-shape refusals ---- *)
  let db = die (Duck_db.load clean) in
  let r = Duck_db.select_all_classified db "nope" in
  check "no table select_all = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.select_all db "nope"));
  let r =
    Duck_db.lookup_by_classified db "defs" "nope" (Duck_db.Int 1L)
  in
  check "no column lookup_by = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.lookup_by db "defs" "nope" (Duck_db.Int 1L)));
  let r =
    Duck_db.lookup_many_by_classified db "nope" "id" [ Duck_db.Int 1L ]
  in
  check "no table lookup_many_by = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.lookup_many_by db "nope" "id" [ Duck_db.Int 1L ]));
  let r =
    Duck_db.lookup_meta_by_classified db "defs" "nope" (Duck_db.Int 1L)
  in
  check "no column lookup_meta_by = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.lookup_meta_by db "defs" "nope" (Duck_db.Int 1L)));
  let r =
    Duck_db.lookup_many_meta_by_classified db "nope" "id"
      [ Duck_db.Int 1L ]
  in
  check "no table lookup_many_meta_by = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.lookup_many_meta_by db "nope" "id"
            [ Duck_db.Int 1L ]));
  let r = Duck_db.prefetch_index_classified db "defs" "body" in
  check "no declared index prefetch = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.prefetch_index db "defs" "body"));
  let r = Duck_db.materialize_table_classified db "nope" in
  check "no table materialize_table = other"
    (kind_of r = Some Duck_db.Other_error
    && msg_of r = Some "no such table: nope");

  (* ---- corrupt: segment row byte ---- *)
  (match find_sub clean_data "body00042" with
   | None -> check "corrupt fixture locates row" false
   | Some pos ->
       let p = at "corrupt_row.duck" in
       write_file p (flip clean_data (pos + 9));
       let db = die (Duck_db.load p) in
       let r =
         Duck_db.lookup_by_classified db "defs" "id" (Duck_db.Int 42L)
       in
       check "corrupt row lookup_by = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.lookup_by db "defs" "id" (Duck_db.Int 42L)));
       let r =
         Duck_db.lookup_many_by_classified db "defs" "id"
           [ Duck_db.Int 1L; Duck_db.Int 42L ]
       in
       check "corrupt row lookup_many_by = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.lookup_many_by db "defs" "id"
                 [ Duck_db.Int 1L; Duck_db.Int 42L ]));
       (* unindexed scan paths materialize the segment *)
       let r =
         Duck_db.lookup_meta_by_classified db "defs" "body"
           (Duck_db.Text "body00042")
       in
       check "corrupt segment lookup_meta_by scan = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.lookup_meta_by db "defs" "body"
                 (Duck_db.Text "body00042")));
       let r =
         Duck_db.lookup_many_meta_by_classified db "defs" "body"
           [ Duck_db.Text "body00042" ]
       in
       check "corrupt segment lookup_many_meta_by scan = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.lookup_many_meta_by db "defs" "body"
                 [ Duck_db.Text "body00042" ]));
       let r = Duck_db.select_all_classified db "defs" in
       check "corrupt segment select_all = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r (Duck_db.select_all db "defs"));
       let r = Duck_db.materialize_table_classified db "defs" in
       check "corrupt segment materialize_table = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && msg_of r
            = (match Duck_db.select_all db "defs" with
               | Error m -> Some m
               | Ok _ -> None));
       (* untouched row still answers on a fresh load *)
       let db = die (Duck_db.load p) in
       check "corrupt segment untouched lookup ok"
         (match
            Duck_db.lookup_by_classified db "defs" "id"
              (Duck_db.Int 1L)
          with
          | Ok [ [ Duck_db.Int 1L; _ ] ] -> true
          | _ -> false));

  (* ---- corrupt: index block / directory ---- *)
  (match find_last clean_data "k00042" with
   | None -> check "corrupt fixture locates index key" false
   | Some pos ->
       let p = at "corrupt_block.duck" in
       write_file p (flip clean_data (pos + 6));
       let db = die (Duck_db.load p) in
       let r =
         Duck_db.lookup_meta_by_classified db "names" "name"
           (Duck_db.Text "k00042")
       in
       check "corrupt index block lookup_meta_by = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.lookup_meta_by db "names" "name"
                 (Duck_db.Text "k00042"))));
  (match find_sub clean_data "P\000\000\000\005names" with
   | None -> check "corrupt fixture locates index directory" false
   | Some pos ->
       let p = at "corrupt_dir.duck" in
       (* 'P' header 43B + directory MD5 16B, flip in directory *)
       write_file p (flip clean_data (pos + 43 + 16 + 5));
       let db = die (Duck_db.load p) in
       let r = Duck_db.prefetch_index_classified db "names" "name" in
       check "corrupt index directory prefetch = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r (Duck_db.prefetch_index db "names" "name")));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let r = Duck_db.select_all_classified db "defs" in
  check "deleted base select_all = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r (Duck_db.select_all db "defs"));
  let r =
    Duck_db.lookup_by_classified db "defs" "id" (Duck_db.Int 42L)
  in
  check "deleted base lookup_by = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r
         (Duck_db.lookup_by db "defs" "id" (Duck_db.Int 42L)));
  let r =
    Duck_db.lookup_many_by_classified db "defs" "id"
      [ Duck_db.Int 42L ]
  in
  check "deleted base lookup_many_by = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r
         (Duck_db.lookup_many_by db "defs" "id" [ Duck_db.Int 42L ]));
  let r =
    Duck_db.lookup_meta_by_classified db "defs" "id" (Duck_db.Int 42L)
  in
  check "deleted base lookup_meta_by = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r
         (Duck_db.lookup_meta_by db "defs" "id" (Duck_db.Int 42L)));
  let r = Duck_db.prefetch_index_classified db "defs" "id" in
  check "deleted base prefetch = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r (Duck_db.prefetch_index db "defs" "id"));
  let r = Duck_db.materialize_table_classified db "defs" in
  check "deleted base materialize_table = io"
    (kind_of r = Some Duck_db.Io_error);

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
  let r = Duck_db.select_all_classified db "defs" in
  check "replaced base select_all = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.select_all db "defs")
    && match msg_of r with
       | Some m ->
           find_sub m "base file replaced under us" <> None
       | None -> false);

  (* ---- journal replay: single prefix, kind preserved ---- *)
  let p = at "replay.duck" in
  seed p;
  let db = die (Duck_db.load p) in
  ignore
    (die
       (Duck_db.delete_where db "defs" (fun row ->
            List.nth_opt row 0 = Some (Duck_db.Int 7L))));
  die (Duck_db.save db p);
  let data = read_file p in
  (match find_sub data "body00042" with
   | None -> check "replay fixture locates row" false
   | Some pos ->
       let p2 = at "replay_corrupt.duck" in
       write_file p2 (flip data (pos + 9));
       let r = Duck_db.load_classified p2 in
       check "replay materialize corrupt: kind + single prefix"
         (kind_of r = Some Duck_db.Corrupt_file
         && msg_of r = Some "corrupt db file: frame checksum mismatch"
         && same_msg r (Duck_db.load p2)));

  (* ---- classified entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 500 do
              let id = ((t * 500 + i) mod 200) + 1 in
              match
                Duck_db.lookup_by_classified db "defs" "id"
                  (Duck_db.Int (Int64.of_int id))
              with
              | Ok [ [ Duck_db.Int got; _ ] ]
                when got = Int64.of_int id ->
                  ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified lookup hammer clean" (!errors = 0);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

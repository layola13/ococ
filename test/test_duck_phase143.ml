(* Phase 143: incremental compaction, eighth substep --
   index incremental merge.  Phase 142 reuses the prefix
   segment frames of an append-only table, but its
   indexes were still rebuilt whole: every entry
   re-sorted and re-encoded, even though the old index
   blocks that no appended key can reach are already
   byte-identical to the corresponding blocks of the
   new index (prefix row offsets never move).  This
   phase splices the new index payload from the old
   one: blocks entirely before the first appended key's
   insertion point are copied verbatim, the remaining
   old entries are decoded and merge-sorted with the
   appended entries and re-encoded, so the payload is
   byte-identical to the canonical whole rebuild.
   [last_compaction_stats] reports the copied block
   bytes as [cs_index_merged_bytes].  Any doubt (old
   index not 'P'/'U', mode would change, no whole block
   before the insertion point, tail entry over the
   packed bound) falls back to the canonical rebuild;
   a corrupt old index frame fails the compaction
   before the rename, exactly like a corrupt prefix
   segment in phase 142.  No format change (DUCKDB7).
   Synthetic data only; never touches a real
   opencode.db. *)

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let contains s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub s i m = needle || go (i + 1))
  in
  m = 0 || go 0

let file_bytes path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_bytes path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let body tag i len =
  let s = Printf.sprintf "%s-%06d-" tag i in
  s ^ String.make (max 0 (len - String.length s)) 'x'

let stats db =
  match D.last_compaction_stats db with
  | Some s ->
      Printf.printf
        "compaction stats reused_tables %d reused %d rebuilt %d \
         dead %d kernel_copied %d verify_skipped %d \
         hole_punched %d partial %d index_merged %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes
        s.D.cs_hole_punched_bytes
        s.D.cs_partial_reused_bytes
        s.D.cs_index_merged_bytes;
      Some s
  | None -> None

let merged db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_index_merged_bytes
  | None -> -1

(* big 4000 rows, mid 3000 (index: five full 512-entry
   blocks plus a 440-entry tail), small 10; all indexed
   on id, packed rows *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "small" [ "id"; "v" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "big"; "mid"; "small" ];
  for i = 0 to 3999 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i); D.Text (body "big" i 400) ])
  done;
  for i = 0 to 2999 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert db "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  die (D.save db path);
  db

let append_mid db first count =
  for i = first to first + count - 1 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done

let lookup_ok db table i len =
  match die (D.lookup_by db table "id" (D.Int (Int64.of_int i))) with
  | [ [ D.Int j; D.Text s ] ] ->
      j = Int64.of_int i && s = body table i len
  | _ -> false

(* flip one byte inside the last occurrence of the
   mid.id index header pattern (the directory carries
   the same put_str pair earlier; the index payload
   itself is the last one) *)
let corrupt_index path =
  let data = Bytes.of_string (file_bytes path) in
  let pat = "\000\000\000\003mid\000\000\000\002id" in
  let m = String.length pat in
  let last = ref (-1) in
  for i = 0 to Bytes.length data - m do
    if Bytes.sub_string data i m = pat then last := i
  done;
  assert (!last >= 0);
  let at = !last + 40 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data)

let () =
  let dir = temp_dir "duck_phase143" in
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  (* tail append: the five full mid index blocks are
     unreachable by the appended keys and splice
     verbatim; only the 440-entry tail block merges *)
  append_mid db 3000 10;
  die (D.compact db path);
  let tail_merged = merged db in
  check "tail append merges index blocks"
    (match stats db with
     | Some s ->
         s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_index_merged_bytes > 15_000
         && s.D.cs_index_merged_bytes < s.D.cs_rebuilt_bytes
     | None -> false);
  check "old and appended rows lookup"
    (lookup_ok db "mid" 42 200 && lookup_ok db "mid" 3009 200
     && lookup_ok db "big" 242 400);
  let db2 = die (D.load path) in
  check "reload after index merge"
    (List.length (die (D.select_all db2 "mid")) = 3010
     && lookup_ok db2 "mid" 0 200
     && lookup_ok db2 "mid" 2559 200
     && lookup_ok db2 "mid" 2560 200
     && lookup_ok db2 "mid" 3009 200);
  (* second append round merges again over the spliced
     index *)
  append_mid db 3010 10;
  die (D.save db path);
  die (D.compact db path);
  check "second append round merges index again"
    (match stats db with
     | Some s -> s.D.cs_index_merged_bytes > 15_000
     | None -> false);
  (* cold load: appends in the lazy overlay, big stays
     lazy, mid index still merges *)
  let cpath = Filename.concat dir "cold.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  append_mid cdb 3000 10;
  die (D.save cdb cpath);
  die (D.compact cdb cpath);
  check "cold-load append merges index"
    (match stats cdb with
     | Some s -> s.D.cs_index_merged_bytes > 15_000
     | None -> false);
  check "big stayed lazy through cold merge"
    (not (D.table_materialized cdb "big"));
  check "cold merge data intact"
    (lookup_ok cdb "mid" 42 200 && lookup_ok cdb "mid" 3009 200);
  (* interleaving append: duplicate keys land mid-index;
     only the blocks before the insertion point splice,
     strictly fewer bytes than the tail append, and
     equal keys keep insertion order *)
  let ipath = Filename.concat dir "interleave.duck" in
  let idb = build ipath in
  for i = 2000 to 2004 do
    die
      (D.insert idb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "midb" i 200) ])
  done;
  die (D.save idb ipath);
  die (D.compact idb ipath);
  check "interleaving append merges fewer blocks"
    (match stats idb with
     | Some s ->
         s.D.cs_index_merged_bytes > 5_000
         && s.D.cs_index_merged_bytes < tail_merged
     | None -> false);
  let idb2 = die (D.load ipath) in
  check "equal keys keep insertion order after merge"
    (match die (D.lookup_by idb2 "mid" "id" (D.Int 2000L)) with
     | [ [ D.Int _; D.Text a ]; [ D.Int _; D.Text b ] ] ->
         a = body "mid" 2000 200 && b = body "midb" 2000 200
     | _ -> false);
  check "interleave neighbours intact"
    (lookup_ok idb2 "mid" 1999 200
     && lookup_ok idb2 "mid" 2005 200
     && lookup_ok idb2 "mid" 2999 200
     && List.length (die (D.select_all idb2 "mid")) = 3005);
  (* append before every key: no whole block precedes
     the insertion point, canonical rebuild, no merge
     claimed *)
  let bpath = Filename.concat dir "before.duck" in
  let bdb = build bpath in
  for i = -10 to -1 do
    die
      (D.insert bdb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save bdb bpath);
  die (D.compact bdb bpath);
  check "prepend append falls back to canonical index"
    (match stats bdb with
     | Some s ->
         s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_index_merged_bytes = 0
     | None -> false);
  let bdb2 = die (D.load bpath) in
  check "prepend data intact"
    (lookup_ok bdb2 "mid" (-1) 200
     && lookup_ok bdb2 "mid" 0 200
     && List.length (die (D.select_all bdb2 "mid")) = 3010);
  (* append plus update: no prefix reuse, no merge *)
  let upath = Filename.concat dir "update.duck" in
  let udb = build upath in
  append_mid udb 3000 10;
  ignore
    (die
       (D.update_by_key udb "mid" "id" (D.Int 7L) (fun _ ->
            [ D.Int 7L; D.Text (body "midnew" 7 200) ])));
  die (D.save udb upath);
  die (D.compact udb upath);
  check "append plus update merges nothing"
    (match stats udb with
     | Some s ->
         s.D.cs_partial_reused_bytes = 0
         && s.D.cs_index_merged_bytes = 0
     | None -> false);
  (* large append crossing several new blocks: full old
     blocks splice, tail plus 2000 appended re-encode *)
  let lpath = Filename.concat dir "large.duck" in
  let ldb = build lpath in
  append_mid ldb 3000 2000;
  die (D.save ldb lpath);
  die (D.compact ldb lpath);
  check "large append merges index blocks"
    (match stats ldb with
     | Some s -> s.D.cs_index_merged_bytes > 15_000
     | None -> false);
  let ldb2 = die (D.load lpath) in
  check "large append data intact"
    (List.length (die (D.select_all ldb2 "mid")) = 5000
     && lookup_ok ldb2 "mid" 4999 200
     && lookup_ok ldb2 "mid" 3000 200);
  (* wide table ('U' index with per-row checksums):
     merge carries old checksums from the decoded tail
     and appended checksums from the new segments *)
  let wpath = Filename.concat dir "wide.duck" in
  let wdb = D.open_db () in
  die (D.create_table wdb "wide" [ "id"; "body" ]);
  die (D.create_table wdb "small" [ "id"; "v" ]);
  die (D.create_index wdb "wide" "id");
  die (D.create_index wdb "small" "id");
  for i = 0 to 1499 do
    die
      (D.insert wdb "wide"
         [ D.Int (Int64.of_int i); D.Text (body "wide" i 2000) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert wdb "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 200) ])
  done;
  die (D.save wdb wpath);
  for i = 1500 to 1504 do
    die
      (D.insert wdb "wide"
         [ D.Int (Int64.of_int i); D.Text (body "wide" i 2000) ])
  done;
  die (D.save wdb wpath);
  die (D.compact wdb wpath);
  check "wide append merges 'U' index blocks"
    (match stats wdb with
     | Some s ->
         s.D.cs_partial_reused_bytes > 2_500_000
         && s.D.cs_index_merged_bytes > 10_000
     | None -> false);
  let wdb2 = die (D.load wpath) in
  check "wide rows lookup after index merge"
    (lookup_ok wdb2 "wide" 42 2000
     && lookup_ok wdb2 "wide" 1499 2000
     && lookup_ok wdb2 "wide" 1504 2000
     && List.length (die (D.select_all wdb2 "wide")) = 1505);
  (* text keys: monotonic append merges; an appended
     key too long for the packed entry bound falls back
     to the canonical 'U' rebuild, no merge claimed *)
  let tpath = Filename.concat dir "textkey.duck" in
  let tdb = D.open_db () in
  die (D.create_table tdb "tk" [ "k"; "v" ]);
  die (D.create_table tdb "small" [ "id"; "v" ]);
  die (D.create_index tdb "tk" "k");
  die (D.create_index tdb "small" "id");
  for i = 0 to 1999 do
    die
      (D.insert tdb "tk"
         [ D.Text (Printf.sprintf "k%06d" i);
           D.Text (body "tk" i 600) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert tdb "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  die (D.save tdb tpath);
  for i = 2000 to 2009 do
    die
      (D.insert tdb "tk"
         [ D.Text (Printf.sprintf "k%06d" i);
           D.Text (body "tk" i 600) ])
  done;
  die (D.save tdb tpath);
  die (D.compact tdb tpath);
  check "text-key append merges index blocks"
    (match stats tdb with
     | Some s -> s.D.cs_index_merged_bytes > 5_000
     | None -> false);
  let long_key = String.make 300 'z' in
  die (D.insert tdb "tk" [ D.Text long_key; D.Text (body "tk" 9999 600) ]);
  die (D.save tdb tpath);
  die (D.compact tdb tpath);
  check "packed-bound overflow falls back canonical"
    (match stats tdb with
     | Some s -> s.D.cs_index_merged_bytes = 0
     | None -> false);
  let tdb2 = die (D.load tpath) in
  check "text-key data intact after fallback"
    (match die (D.lookup_by tdb2 "tk" "k" (D.Text long_key)) with
     | [ [ D.Text k; D.Text _ ] ] -> k = long_key
     | _ -> false);
  check "text-key neighbours intact"
    (match
       die (D.lookup_by tdb2 "tk" "k" (D.Text "k000042"))
     with
     | [ [ D.Text _; D.Text s ] ] -> s = body "tk" 42 600
     | _ -> false);
  (* corrupt old index frame after append: the merge
     reads and verifies it, so compaction fails before
     the rename instead of silently masking the
     corruption with a canonical rebuild *)
  let xpath = Filename.concat dir "corrupt.duck" in
  let xdb = build xpath in
  append_mid xdb 3000 10;
  die (D.save xdb xpath);
  corrupt_index xpath;
  let before = file_bytes xpath in
  (match D.compact xdb xpath with
   | Error e ->
       check "corrupt old index fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt old index fails compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes xpath = before);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

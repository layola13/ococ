(* Sqlite_file: native read-only SQLite file reader +
   duck import + SQL dump export (duck-db phase 30,
   same-database interop evaluation).

   This parses the SQLite database file format directly
   (no sqlite3 CLI subprocess, no bindings), so a stock
   opencode.db can be read into duck even where no
   sqlite3 binary exists, and a duck db can be exported
   as a SQL dump sqlite can load.  It is deliberately a
   bounded, honest subset -- see docs/DUCK-DB.md phase 30
   for the full boundary list.  In short:

   Read: ordinary rowid tables (interior/leaf table
   btrees), WITHOUT ROWID tables (index btree; record
   order is primary-key columns first, then the other
   stored columns; interior cells are real rows),
   records with NULL/INTEGER/FLOAT/TEXT/BLOB serial
   types, overflow pages, freelist pages ignored, WAL
   sidecar replay (salt + cumulative checksum +
   commit-frame rule, torn tail stops at last commit),
   UTF-8 and UTF-16le/be text encodings (UTF-16 text
   decodes to UTF-8; blobs are bytes and untouched),
   INTEGER PRIMARY KEY rowid alias (rowid tables only),
   literal DEFAULT for columns added by ALTER TABLE,
   STORED generated columns (values are in the record).

   Not read (reported, never silently misread): virtual
   tables as virtual tables (the scan refusal names the
   module; [import_to_duck] phase 63 rebuilds a
   contentful FTS5 table's logical rows from its
   <name>_content shadow and phase 65 rebuilds an
   external-content FTS5 table's logical rows from its
   content table, both consuming the shadow set, while
   contentless FTS5 and other modules skip by
   name with their shadow tables imported as ordinary
   tables so no data is silently dropped -- the rebuilt
   table is logical rows, not an FTS index; the phase-66
   writer re-synthesizes the index on export; phase 69
   likewise rebuilds an rtree/rtree_i32 table's logical
   rows from its _node/_rowid/_parent shadows under a
   structural validation gate, and the writer
   re-synthesizes a balanced rtree on export; phase
   216 does the same for a geopoly table, whose
   _shape polygon blob rides in the _rowid shadow's
   a0 column -- see Duck_geopoly for the polygon
   semantics), VIRTUAL generated
   column values (filled NULL and flagged), expression
   defaults, index btrees (schema indexes are listed in
   the schema but not scanned; table scan is the read
   path), encrypted/SQLCipher files, rollback-journal
   hot recovery (a -journal sidecar means the main file
   may be mid-transaction; import refuses rather than
   guess).

   Import converts to Duck_db cells: NULL/INTEGER/TEXT/
   BLOB map directly (BLOB bytes become Text bytes).
   FLOAT has no duck cell (phase 53): it lands as Text
   rendered "%.17g", which [float_of_string] parses back
   bit-exactly (inf/-inf likewise; NaN is stored as NULL
   by sqlite itself, so a crafted file's NaN lands as
   the text "nan" and is counted like any float cell).
   The honest bound: typeof changes to text, and
   [dump_sql] emits the rendering as a text literal, not
   a REAL literal -- the value round-trips through
   [float_of_string], the storage class does not.  The
   report counts float cells ([ir_float_cells]);
   unsupported tables are skipped and named.  Duck
   bounds (tables/columns/rows/cell bytes) apply and
   fail the import honestly.  Phase 54 adds the reverse
   direction as a native file writer
   ([write_sqlite_file], at the end of this file): a
   one-shot export of a duck snapshot as a real sqlite
   file.  That is file interop, not same-file mutual
   write, and does not by itself satisfy a same-database
   merge gate. *)

type value =
  | Null
  | Int of int64
  | Float of float
  | Text of string
  | Blob of string

(* The rowid an external-content FTS5 index assigns a
   content row (phase 80): sqlite's rebuild coerces the
   stored content_rowid value with sqlite3_value_int64
   semantics, it does not refuse non-integers (probed
   against sqlite 3.45.1, docs phase 80).  NULL is 0; a
   REAL truncates toward zero and clamps to the int64
   range (infinities clamp, NaN -- stored as NULL --
   is 0); TEXT and BLOB parse as an integer prefix:
   leading whitespace, an optional sign, then digits
   only, stopping at the first non-digit ('1e2' is 1,
   '7.0' is 7, '0x10' and 'x' and '' are 0), overflow
   clamping to the int64 range.  This is not the
   arithmetic cast (parse_numeric_prefix): no fraction
   or exponent is read.  Column affinity applies
   before this coercion, at storage time: callers
   holding a pre-affinity duck cell apply the declared
   affinity first, as for the indexed columns
   (phase 79). *)
let fts_rowid_of_text s =
  let n = String.length s in
  let is_space c =
    c = ' ' || c = '\t' || c = '\n' || c = '\r'
    || c = '\x0b' || c = '\x0c'
  in
  let i = ref 0 in
  while !i < n && is_space s.[!i] do incr i done;
  let neg =
    if !i < n && (s.[!i] = '+' || s.[!i] = '-') then begin
      let neg = s.[!i] = '-' in
      incr i;
      neg
    end
    else false
  in
  let start = !i in
  while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
    incr i
  done;
  if !i = start then 0L
  else begin
    let digits = String.sub s start (!i - start) in
    let rec strip j =
      if j < String.length digits && digits.[j] = '0'
      then strip (j + 1)
      else j
    in
    let digits =
      let j = strip 0 in
      String.sub digits j (String.length digits - j)
    in
    if digits = "" then 0L
    else
      let limit =
        if neg then "9223372036854775808"
        else "9223372036854775807"
      in
      if
        String.length digits > String.length limit
        || (String.length digits = String.length limit
            && digits > limit)
      then if neg then Int64.min_int else Int64.max_int
      else
        Int64.of_string ((if neg then "-" else "") ^ digits)
  end

let fts_rowid_of_value = function
  | Null -> 0L
  | Int k -> k
  | Float f ->
      if Float.is_nan f then 0L
      else if f >= 9223372036854775808.0 then Int64.max_int
      else if f < -9223372036854775808.0 then Int64.min_int
      else Int64.of_float f
  | Text s | Blob s -> fts_rowid_of_text s

type table_info = {
  ti_name : string;
  ti_rootpage : int;
  ti_sql : string;
  ti_columns : string list;
  (* (column, declared type as written) in column order;
     best-effort parse of the CREATE TABLE text (phase
     53): the words after the column name up to the first
     constraint keyword, "" when no type is declared.
     Affinity decisions belong to the caller. *)
  ti_column_types : (string * string) list;
  (* column that aliases the rowid (INTEGER PRIMARY KEY) *)
  ti_rowid_alias : string option;
  ti_without_rowid : bool;
  ti_virtual : bool;
  (* module of a virtual table (fts5, rtree, ...),
     parsed from USING <module>; None otherwise *)
  ti_virtual_module : string option;
  (* VIRTUAL generated columns: present in [ti_columns],
     values not stored in records, scanned as NULL *)
  ti_virtual_generated : string list;
}

type schema_entry = {
  se_type : string; (* table / index / view / trigger *)
  se_name : string;
  se_table : string;
  se_rootpage : int;
  se_sql : string option;
}

type import_report = {
  ir_imported : (string * int) list; (* table, rows *)
  ir_skipped : (string * string) list; (* table, reason *)
  (* FLOAT cells landed as "%.17g" Text (phase 53) *)
  ir_float_cells : int;
  (* shadow tables consumed by a rebuilt FTS5 table
     (phases 63/65), in schema order: they are
     not imported as separate duck tables.  Shadows of
     a skipped virtual table are imported as ordinary
     tables and appear in [ir_imported], not here. *)
  ir_shadow_tables : string list;
}

(* Phase 106: classified errors for every public
   sqlite_file entry point, reusing Duck_db.error_kind
   (phase 71).  The internal [Bad] carries the kind
   decided where the failure is raised, never parsed
   from the message afterwards:

   - [Corrupt_file]: the sqlite bytes fail validation
     (bad magic, truncated file / varint / record,
     wal header checksum, btree / overflow / shadow
     index structure inconsistent).
   - [Unsupported_file]: the file is intact but this
     reader honestly does not read that shape
     (unknown text encoding, reserved serial types,
     a virtual table scanned directly, a WITHOUT
     ROWID key order that cannot be determined).
   - [Io_error]: the OS refused (missing file /
     directory, permission, short write).
   - [Other_error]: honest refusals that are none of
     the above (rollback journal present, export
     target exists, writer validation / bounds, MATCH
     query syntax, duck-side bound refusals on
     import).  Duck_db failures re-raised here keep
     their own kind via the classified cores.
   - [Incomplete_tail] / [Lock_timeout] never arise:
     a torn WAL tail stops replay at the last commit
     exactly as sqlite recovers (not an error), and
     these entry points take no sidecar lock (the
     db-first twins take Duck_db's per-db lock, which
     waits, never times out).

   The plain entry points are string wrappers over the
   [_classified] cores; messages are verbatim. *)
exception Bad of Duck_db.classified_error

let bad msg =
  raise (Bad (Duck_db.classified Duck_db.Other_error msg))

let bad_corrupt msg =
  raise (Bad (Duck_db.classified Duck_db.Corrupt_file msg))

let bad_unsupported msg =
  raise
    (Bad (Duck_db.classified Duck_db.Unsupported_file msg))

let bad_classified e = raise (Bad e)

(* ---- low-level readers ---- *)

let u16be s pos =
  (Char.code s.[pos] lsl 8) lor Char.code s.[pos + 1]

let u32be s pos =
  Int64.logor
    (Int64.shift_left (Int64.of_int (u16be s pos)) 16)
    (Int64.of_int (u16be s (pos + 2)))

let read_whole_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

(* SQLite varint: big-endian 7-bit groups, 9th byte all
   8 bits.  Returns value and next position. *)
let varint s pos =
  let rec go i acc =
    if pos + i >= String.length s then bad_corrupt "truncated varint";
    let b = Char.code s.[pos + i] in
    if i = 8 then
      (Int64.logor (Int64.shift_left acc 8) (Int64.of_int b),
       pos + 9)
    else
      let acc =
        Int64.logor (Int64.shift_left acc 7)
          (Int64.of_int (b land 0x7f))
      in
      if b land 0x80 = 0 then (acc, pos + i + 1)
      else go (i + 1) acc
  in
  go 0 0L

(* ---- database image: base file + WAL overlay ---- *)

type image = {
  page_size : int;
  reserved : int; (* reserved bytes per page *)
  n_pages : int;
  base : string;
  wal_pages : (int, string) Hashtbl.t;
  encoding : int;
  write_version : int;
}

let wal_checksum ~big_endian data s1 s2 =
  (* WAL checksum over 8-byte chunks, native word order
     selected by the magic low bit *)
  let get32 pos =
    if big_endian then u32be data pos
    else
      Int64.logor
        (Int64.of_int (Char.code data.[pos]))
        (Int64.logor
           (Int64.shift_left
              (Int64.of_int (Char.code data.[pos + 1])) 8)
           (Int64.logor
              (Int64.shift_left
                 (Int64.of_int (Char.code data.[pos + 2])) 16)
              (Int64.shift_left
                 (Int64.of_int (Char.code data.[pos + 3])) 24)))
  in
  let s1 = ref s1 and s2 = ref s2 in
  let i = ref 0 in
  while !i + 8 <= String.length data do
    s1 :=
      Int64.logand
        (Int64.add !s1
           (Int64.add (get32 !i) !s2))
        0xffffffffL;
    s2 :=
      Int64.logand
        (Int64.add !s2
           (Int64.add (get32 (!i + 4)) !s1))
        0xffffffffL;
    i := !i + 8
  done;
  (!s1, !s2)

(* Replay a -wal sidecar: frames with matching salt and
   valid cumulative checksum, applied only up to the last
   commit frame; a torn/invalid tail stops replay there
   (the state sqlite itself would recover). *)
let load_wal path page_size =
  let wal_path = path ^ "-wal" in
  let pages = Hashtbl.create 64 in
  if not (Sys.file_exists wal_path) then pages
  else begin
    let data = read_whole_file wal_path in
    if String.length data < 32 then
      bad_corrupt "wal file too short";
    let magic = u32be data 0 in
    let big_endian =
      if magic = 0x377f0683L then true
      else if magic = 0x377f0682L then false
      else bad_corrupt "bad wal magic"
    in
    let wal_page_size = Int64.to_int (u32be data 8) in
    if wal_page_size <> page_size then
      bad_corrupt "wal page size mismatch";
    let salt1 = u32be data 16 and salt2 = u32be data 20 in
    let hdr_s1, hdr_s2 =
      wal_checksum ~big_endian (String.sub data 0 24) 0L 0L
    in
    if hdr_s1 <> u32be data 24 || hdr_s2 <> u32be data 28
    then bad_corrupt "wal header checksum mismatch";
    let frame_size = 24 + page_size in
    let n_frames = (String.length data - 32) / frame_size in
    (* first pass: find last valid commit frame *)
    let s1 = ref hdr_s1 and s2 = ref hdr_s2 in
    let last_commit = ref (-1) in
    let valid_upto = ref 0 in
    let stop = ref false in
    for i = 0 to n_frames - 1 do
      if not !stop then begin
        let off = 32 + (i * frame_size) in
        if u32be data (off + 8) <> salt1
           || u32be data (off + 12) <> salt2
        then stop := true
        else begin
          let c1, c2 =
            wal_checksum ~big_endian
              (String.sub data off 8) !s1 !s2
          in
          let c1, c2 =
            wal_checksum ~big_endian
              (String.sub data (off + 24) page_size) c1 c2
          in
          if c1 <> u32be data (off + 16)
             || c2 <> u32be data (off + 20)
          then stop := true
          else begin
            s1 := c1;
            s2 := c2;
            valid_upto := i + 1;
            if u32be data (off + 4) <> 0L then
              last_commit := i
          end
        end
      end
    done;
    ignore !valid_upto;
    for i = 0 to !last_commit do
      let off = 32 + (i * frame_size) in
      let pgno = Int64.to_int (u32be data off) in
      if pgno >= 1 then
        Hashtbl.replace pages pgno
          (String.sub data (off + 24) page_size)
    done;
    pages
  end

let load_image path =
  if Sys.file_exists (path ^ "-journal") then
    bad
      "rollback journal present: main file may be \
       mid-transaction, refusing to guess";
  let base = read_whole_file path in
  if String.length base < 100 then bad_corrupt "file too short";
  if String.sub base 0 16 <> "SQLite format 3\000" then
    bad_corrupt "not a sqlite database file (bad magic)";
  let page_size =
    let v = u16be base 16 in
    if v = 1 then 65536 else v
  in
  if page_size < 512 || page_size > 65536
     || page_size land (page_size - 1) <> 0
  then bad_corrupt "bad page size";
  if String.length base mod page_size <> 0 then
    bad_corrupt "truncated file (not a whole number of pages)";
  let wal_pages = load_wal path page_size in
  (* header fields come from the effective page 1: in WAL
     mode the base file's first page may predate the
     first checkpoint (encoding still 0 there) *)
  let header_page =
    match Hashtbl.find_opt wal_pages 1 with
    | Some p -> p
    | None -> base
  in
  let encoding = Int64.to_int (u32be header_page 56) in
  if encoding < 1 || encoding > 3 then
    bad_unsupported
      (Printf.sprintf
         "unsupported text encoding %d (only UTF-8 / \
          UTF-16le / UTF-16be read)"
         encoding);
  let n_pages =
    let declared = Int64.to_int (u32be header_page 28) in
    let actual = String.length base / page_size in
    max declared actual
  in
  { page_size;
    reserved = Char.code header_page.[20];
    n_pages;
    base;
    wal_pages;
    encoding;
    write_version = Char.code header_page.[18] }

let page img pgno =
  if pgno < 1 then bad_corrupt "bad page number";
  match Hashtbl.find_opt img.wal_pages pgno with
  | Some p -> p
  | None ->
      let off = (pgno - 1) * img.page_size in
      if off + img.page_size > String.length img.base then
        bad_corrupt
          (Printf.sprintf "page %d out of range" pgno);
      String.sub img.base off img.page_size

(* ---- records ---- *)

let serial_len = function
  | 0L -> 0
  | 1L -> 1
  | 2L -> 2
  | 3L -> 3
  | 4L -> 4
  | 5L -> 6
  | 6L -> 8
  | 7L -> 8
  | 8L -> 0
  | 9L -> 0
  | 10L | 11L -> bad_unsupported "reserved serial type"
  | n when n >= 12L ->
      Int64.to_int
        (Int64.div (Int64.sub n 12L) 2L)
  | _ -> bad_corrupt "bad serial type"

(* Decode UTF-16 text (encoding 2 = le, 3 = be) to
   UTF-8.  Odd length and lone surrogates are corrupt
   text: refuse by name rather than guess a replacement
   character (no silent downgrade). *)
let decode_utf16 ~big_endian s =
  let n = String.length s in
  if n mod 2 <> 0 then bad_corrupt "odd-length UTF-16 text";
  let unit i =
    if big_endian then
      (Char.code s.[i] lsl 8) lor Char.code s.[i + 1]
    else
      Char.code s.[i] lor (Char.code s.[i + 1] lsl 8)
  in
  let buf = Buffer.create n in
  let i = ref 0 in
  while !i < n do
    let u = unit !i in
    i := !i + 2;
    let cp =
      if u >= 0xd800 && u <= 0xdbff then begin
        if !i >= n then bad_corrupt "lone UTF-16 high surrogate";
        let u2 = unit !i in
        if u2 < 0xdc00 || u2 > 0xdfff then
          bad_corrupt "lone UTF-16 high surrogate";
        i := !i + 2;
        0x10000 + ((u - 0xd800) lsl 10) + (u2 - 0xdc00)
      end
      else if u >= 0xdc00 && u <= 0xdfff then
        bad_corrupt "lone UTF-16 low surrogate"
      else u
    in
    Buffer.add_utf_8_uchar buf (Uchar.of_int cp)
  done;
  Buffer.contents buf

let parse_record ~encoding payload =
  let header_len, pos = varint payload 0 in
  let header_len = Int64.to_int header_len in
  if header_len < 1 || header_len > String.length payload
  then bad_corrupt "record header out of range";
  let rec types acc pos =
    if pos >= header_len then List.rev acc
    else
      let t, pos = varint payload pos in
      types (t :: acc) pos
  in
  let types = types [] pos in
  let values = ref [] in
  let pos = ref header_len in
  List.iter
    (fun t ->
      let len = serial_len t in
      if !pos + len > String.length payload then
        bad_corrupt "record value out of range";
      let v =
        match t with
        | 0L -> Null
        | 8L -> Int 0L
        | 9L -> Int 1L
        | 7L ->
            let bits = ref 0L in
            for i = 0 to 7 do
              bits :=
                Int64.logor (Int64.shift_left !bits 8)
                  (Int64.of_int
                     (Char.code payload.[!pos + i]))
            done;
            Float (Int64.float_of_bits !bits)
        | n when n >= 12L ->
            let s = String.sub payload !pos len in
            if Int64.rem n 2L = 0L then Blob s
            else if encoding = 1 then Text s
            else
              Text
                (decode_utf16
                   ~big_endian:(encoding = 3) s)
        | _ ->
            (* signed big-endian integer of [len] bytes *)
            let v = ref 0L in
            for i = 0 to len - 1 do
              v :=
                Int64.logor (Int64.shift_left !v 8)
                  (Int64.of_int
                     (Char.code payload.[!pos + i]))
            done;
            let shift = 64 - (8 * len) in
            Int
              (Int64.shift_right
                 (Int64.shift_left !v shift) shift)
      in
      values := v :: !values;
      pos := !pos + len)
    types;
  List.rev !values

(* ---- table btree scan ---- *)

(* Local payload length for a table-leaf cell (sqlite
   file format spec): how much of [payload_len] is on
   the leaf page before the overflow pointer. *)
let local_payload_len img payload_len =
  let usable = img.page_size - img.reserved in
  let max_local = usable - 35 in
  if payload_len <= max_local then payload_len
  else
    let min_local = ((usable - 12) * 32 / 255) - 23 in
    let local =
      min_local + ((payload_len - min_local) mod (usable - 4))
    in
    if local <= max_local then local else min_local

let read_overflow img first_page total_len =
  let usable = img.page_size - img.reserved in
  let buf = Buffer.create total_len in
  let rec go pgno remaining visited =
    if remaining <= 0 then ()
    else begin
      if pgno < 1 then bad_corrupt "overflow chain truncated";
      if List.mem pgno visited then
        bad_corrupt "overflow chain cycle";
      let p = page img pgno in
      let next = Int64.to_int (u32be p 0) in
      let take = min remaining (usable - 4) in
      Buffer.add_substring buf p 4 take;
      go next (remaining - take) (pgno :: visited)
    end
  in
  go first_page total_len [];
  Buffer.contents buf

(* All (rowid, record values) of the table btree at
   [rootpage], in rowid order (btree inorder). *)
let scan_btree img rootpage =
  let rows = ref [] in
  let rec walk pgno depth =
    if depth > 64 then bad_corrupt "btree too deep";
    let p = page img pgno in
    let hdr = if pgno = 1 then 100 else 0 in
    if hdr + 8 > String.length p then bad_corrupt "page too short";
    let page_type = Char.code p.[hdr] in
    let n_cells = u16be p (hdr + 3) in
    let ptr_array = hdr + if page_type = 0x05 then 12 else 8 in
    if ptr_array + (2 * n_cells) > String.length p then
      bad_corrupt "cell pointer array out of range";
    let cell_ptr i = u16be p (ptr_array + (2 * i)) in
    match page_type with
    | 0x05 ->
        (* interior table page *)
        for i = 0 to n_cells - 1 do
          let off = cell_ptr i in
          if off + 4 > String.length p then
            bad_corrupt "interior cell out of range";
          let child = Int64.to_int (u32be p off) in
          walk child (depth + 1)
        done;
        let rightmost =
          Int64.to_int (u32be p (hdr + 8))
        in
        walk rightmost (depth + 1)
    | 0x0d ->
        for i = 0 to n_cells - 1 do
          let off = cell_ptr i in
          let payload_len, pos = varint p off in
          let payload_len = Int64.to_int payload_len in
          let rowid, pos = varint p pos in
          if payload_len < 0 || payload_len > 1_073_741_824
          then bad_corrupt "payload length out of range";
          let local = local_payload_len img payload_len in
          if pos + local > String.length p then
            bad_corrupt "leaf cell out of range";
          let payload =
            if local = payload_len then
              String.sub p pos local
            else begin
              if pos + local + 4 > String.length p then
                bad_corrupt "overflow pointer out of range";
              let overflow_page =
                Int64.to_int (u32be p (pos + local))
              in
              String.sub p pos local
              ^ read_overflow img overflow_page
                  (payload_len - local)
            end
          in
          rows :=
            (rowid, parse_record ~encoding:img.encoding payload)
            :: !rows
        done
    | 0x02 | 0x0a ->
        bad_corrupt "index btree where table btree expected"
    | _ ->
        bad_corrupt
          (Printf.sprintf "bad btree page type 0x%02x"
             page_type)
  in
  if rootpage = 0 then []
  else begin
    walk rootpage 0;
    List.rev !rows
  end

(* Local payload length for an index-btree cell (leaf
   or interior): the index formula differs from the
   table-leaf one above (max_local is 64/255 of usable,
   not usable-35). *)
let local_payload_len_index img payload_len =
  let usable = img.page_size - img.reserved in
  let max_local = ((usable - 12) * 64 / 255) - 23 in
  if payload_len <= max_local then payload_len
  else
    let min_local = ((usable - 12) * 32 / 255) - 23 in
    let local =
      min_local + ((payload_len - min_local) mod (usable - 4))
    in
    if local <= max_local then local else min_local

let read_cell_payload img p pos payload_len local =
  if payload_len < 0 || payload_len > 1_073_741_824 then
    bad_corrupt "payload length out of range";
  if pos + local > String.length p then
    bad_corrupt "index cell out of range";
  if local = payload_len then String.sub p pos local
  else begin
    if pos + local + 4 > String.length p then
      bad_corrupt "overflow pointer out of range";
    let overflow_page =
      Int64.to_int (u32be p (pos + local))
    in
    String.sub p pos local
    ^ read_overflow img overflow_page (payload_len - local)
  end

(* All records of the index btree at [rootpage], in
   btree (key) order.  Unlike a table btree, interior
   index cells are real entries -- each row appears
   exactly once, in a leaf or an interior cell -- so
   the walk is inorder: child, cell, child, cell, ...,
   rightmost child.  This is the WITHOUT ROWID table
   shape. *)
let scan_index_btree img rootpage =
  let rows = ref [] in
  let rec walk pgno depth =
    if depth > 64 then bad_corrupt "btree too deep";
    let p = page img pgno in
    let hdr = if pgno = 1 then 100 else 0 in
    if hdr + 8 > String.length p then bad_corrupt "page too short";
    let page_type = Char.code p.[hdr] in
    let n_cells = u16be p (hdr + 3) in
    let ptr_array = hdr + if page_type = 0x02 then 12 else 8 in
    if ptr_array + (2 * n_cells) > String.length p then
      bad_corrupt "cell pointer array out of range";
    let cell_ptr i = u16be p (ptr_array + (2 * i)) in
    let cell_record off =
      let payload_len, pos = varint p off in
      let payload_len = Int64.to_int payload_len in
      let local = local_payload_len_index img payload_len in
      parse_record ~encoding:img.encoding
        (read_cell_payload img p pos payload_len local)
    in
    match page_type with
    | 0x02 ->
        for i = 0 to n_cells - 1 do
          let off = cell_ptr i in
          if off + 4 > String.length p then
            bad_corrupt "interior cell out of range";
          let child = Int64.to_int (u32be p off) in
          walk child (depth + 1);
          rows := cell_record (off + 4) :: !rows
        done;
        let rightmost =
          Int64.to_int (u32be p (hdr + 8))
        in
        walk rightmost (depth + 1)
    | 0x0a ->
        for i = 0 to n_cells - 1 do
          rows := cell_record (cell_ptr i) :: !rows
        done
    | 0x05 | 0x0d ->
        bad_corrupt "table btree where index btree expected"
    | _ ->
        bad_corrupt
          (Printf.sprintf "bad btree page type 0x%02x"
             page_type)
  in
  if rootpage = 0 then []
  else begin
    walk rootpage 0;
    List.rev !rows
  end

(* ---- schema parsing ---- *)

let lowercase = String.lowercase_ascii

let trim s =
  let n = String.length s in
  let i = ref 0 and j = ref (n - 1) in
  while !i < n
        && (s.[!i] = ' ' || s.[!i] = '\t' || s.[!i] = '\n'
            || s.[!i] = '\r')
  do
    incr i
  done;
  while !j >= !i
        && (s.[!j] = ' ' || s.[!j] = '\t' || s.[!j] = '\n'
            || s.[!j] = '\r')
  do
    decr j
  done;
  if !j < !i then "" else String.sub s !i (!j - !i + 1)

(* Split a CREATE TABLE body at top-level commas,
   respecting parens and quoted strings/identifiers. *)
let split_top_level s =
  let parts = ref [] in
  let depth = ref 0 in
  let start = ref 0 in
  let i = ref 0 in
  let n = String.length s in
  while !i < n do
    (match s.[!i] with
     | '(' -> incr depth
     | ')' -> decr depth
     | '\'' | '"' | '`' ->
         let q = s.[!i] in
         incr i;
         while !i < n && s.[!i] <> q do
           incr i
         done
     | '[' ->
         while !i < n && s.[!i] <> ']' do
           incr i
         done
     | ',' when !depth = 0 ->
         parts :=
           String.sub s !start (!i - !start) :: !parts;
         start := !i + 1
     | _ -> ());
    incr i
  done;
  parts := String.sub s !start (n - !start) :: !parts;
  List.rev !parts

(* First identifier of a column definition, unquoted. *)
let first_ident s =
  let s = trim s in
  if s = "" then None
  else
    match s.[0] with
    | '"' | '`' ->
        let q = s.[0] in
        (match String.index_from_opt s 1 q with
         | Some j -> Some (String.sub s 1 (j - 1))
         | None -> None)
    | '[' -> (
        match String.index_opt s ']' with
        | Some j -> Some (String.sub s 1 (j - 1))
        | None -> None)
    | _ ->
        let j = ref 0 in
        while
          !j < String.length s
          && (let c = s.[!j] in
              c <> ' ' && c <> '\t' && c <> '\n' && c <> '(')
        do
          incr j
        done;
        Some (String.sub s 0 !j)

let contains_sub s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    i + m <= n
    && (String.sub s i m = needle || go (i + 1))
  in
  go 0

(* Declared type of a column definition (phase 53),
   best-effort: the words after the column name up to
   the first constraint keyword, original text kept
   ("VARCHAR(10)", "double precision", "NUMERIC(10,2)");
   "" when the column declares no type (the next word
   is already a constraint, or nothing follows).
   Callers derive sqlite affinity from this by the
   usual substring rules; a misparse here can only
   shift affinity, never misalign values. *)
let declared_type def =
  let s = trim def in
  let n = String.length s in
  (* offset just past the column name *)
  let start =
    if n = 0 then 0
    else
      match s.[0] with
      | '"' | '`' -> (
          match String.index_from_opt s 1 s.[0] with
          | Some j -> j + 1
          | None -> n)
      | '[' -> (
          match String.index_opt s ']' with
          | Some j -> j + 1
          | None -> n)
      | _ ->
          let j = ref 0 in
          while
            !j < n
            && (let c = s.[!j] in
                c <> ' ' && c <> '\t' && c <> '\n'
                && c <> '\r' && c <> '(')
          do
            incr j
          done;
          !j
  in
  let constraint_keywords =
    [ "primary"; "not"; "null"; "unique"; "check";
      "default"; "collate"; "references"; "generated";
      "constraint"; "autoincrement"; "on" ]
  in
  let is_word_char c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '_'
  in
  let parts = ref [] in
  let i = ref start in
  let stop = ref false in
  while not !stop && !i < n do
    while
      !i < n
      && (s.[!i] = ' ' || s.[!i] = '\t' || s.[!i] = '\n'
          || s.[!i] = '\r')
    do
      incr i
    done;
    if !i >= n then stop := true
    else if s.[!i] = '(' then begin
      (* parenthesized size/precision, kept verbatim *)
      let depth = ref 0 in
      let j = ref !i in
      while !j < n && (!depth > 0 || !j = !i) do
        (match s.[!j] with
         | '(' -> incr depth
         | ')' -> decr depth
         | _ -> ());
        incr j
      done;
      parts := String.sub s !i (!j - !i) :: !parts;
      i := !j
    end
    else if is_word_char s.[!i] then begin
      let j = ref !i in
      while !j < n && is_word_char s.[!j] do
        incr j
      done;
      let word = String.sub s !i (!j - !i) in
      if List.mem (lowercase word) constraint_keywords
      then stop := true
      else begin
        parts := word :: !parts;
        i := !j
      end
    end
    else stop := true
  done;
  (* join, a parenthesized part attaches to the word
     before it without a space *)
  List.fold_left
    (fun acc part ->
      if acc = "" then part
      else if String.length part > 0 && part.[0] = '('
      then acc ^ part
      else acc ^ " " ^ part)
    "" (List.rev !parts)

type column_def = {
  cd_name : string;
  cd_declared_type : string;
  cd_integer_pk : bool;
  (* column-level PRIMARY KEY in its definition *)
  cd_primary_key : bool;
  cd_virtual_generated : bool;
  cd_default : value option;
}

(* Literal DEFAULT extraction: string/number/NULL/TRUE/
   FALSE literals only; expressions yield [None]. *)
let parse_default def =
  let low = lowercase def in
  let rec find i =
    if i + 7 > String.length low then None
    else if String.sub low i 7 = "default" then
      Some (trim (String.sub def (i + 7)
                    (String.length def - i - 7)))
    else find (i + 1)
  in
  match find 0 with
  | None -> None
  | Some rest -> (
      if rest = "" then None
      else
        match rest.[0] with
        | '\'' -> (
            (* SQL string literal, '' escapes a quote *)
            let buf = Buffer.create 16 in
            let i = ref 1 in
            let ok = ref false in
            while !i < String.length rest && not !ok do
              if rest.[!i] = '\'' then
                if !i + 1 < String.length rest
                   && rest.[!i + 1] = '\''
                then begin
                  Buffer.add_char buf '\'';
                  i := !i + 2
                end
                else ok := true
              else begin
                Buffer.add_char buf rest.[!i];
                incr i
              end
            done;
            if !ok then Some (Text (Buffer.contents buf))
            else None)
        | _ ->
            let tok =
              match first_ident rest with
              | Some t -> t
              | None -> ""
            in
            let low_tok = lowercase tok in
            if low_tok = "null" then Some Null
            else if low_tok = "true" then Some (Int 1L)
            else if low_tok = "false" then Some (Int 0L)
            else
              match Int64.of_string_opt tok with
              | Some v -> Some (Int v)
              | None -> None)

(* Parse the column list of a CREATE TABLE statement.
   Table constraints are skipped; a column is the rowid
   alias iff its definition is exactly INTEGER PRIMARY
   KEY (optionally DESC / AUTOINCREMENT -- DESC makes it
   not an alias in sqlite, handled below). *)
(* Is this body item a table constraint rather than a
   column definition?  A quoted first name is always a
   column (the stock schema's `key` column included --
   phase 53: filtering it as a constraint misaligned
   every kv row).  Unquoted, PRIMARY/FOREIGN must be
   followed by KEY and UNIQUE/CHECK by '(' to be
   constraints; a column may still be named primary,
   unique, check, key or exclude with a type after it
   (KEY/EXCLUDE are not sqlite table constraints at
   all).  CONSTRAINT <name> ... is a constraint. *)
let is_table_constraint def name =
  let s = trim def in
  if s = "" then false
  else if s.[0] = '"' || s.[0] = '`' || s.[0] = '[' then
    false
  else
    (* second token: a word, "(" or nothing *)
    let n = String.length s in
    let i = ref 0 in
    while
      !i < n
      && (let c = s.[!i] in
          c <> ' ' && c <> '\t' && c <> '\n' && c <> '\r'
          && c <> '(')
    do
      incr i
    done;
    while
      !i < n
      && (s.[!i] = ' ' || s.[!i] = '\t' || s.[!i] = '\n'
          || s.[!i] = '\r')
    do
      incr i
    done;
    let second =
      if !i >= n then None
      else if s.[!i] = '(' then Some "("
      else
        let j = ref !i in
        while
          !j < n
          && (let c = s.[!j] in
              c <> ' ' && c <> '\t' && c <> '\n'
              && c <> '\r' && c <> '(')
        do
          incr j
        done;
        Some (lowercase (String.sub s !i (!j - !i)))
    in
    match (lowercase name, second) with
    | "primary", Some "key" -> true
    | "foreign", Some "key" -> true
    | "unique", Some "(" -> true
    | "check", Some "(" -> true
    | "constraint", Some _ -> true
    | _ -> false

let parse_columns sql =
  match (String.index_opt sql '(', String.rindex_opt sql ')') with
  | Some open_, Some close when close > open_ ->
      let body =
        String.sub sql (open_ + 1) (close - open_ - 1)
      in
      let defs = split_top_level body in
      List.filter_map
        (fun def ->
          match first_ident def with
          | None -> None
          | Some name -> (
              if is_table_constraint def name then None
              else
                let low = lowercase def in
                let integer_pk =
                  contains_sub low "integer"
                  && contains_sub low "primary key"
                  && not (contains_sub low "desc")
                in
                let virtual_generated =
                  contains_sub low "generated always"
                  && contains_sub low "virtual"
                in
                Some
                  { cd_name = name;
                    cd_declared_type = declared_type def;
                    cd_integer_pk = integer_pk;
                    cd_primary_key =
                      contains_sub low "primary key";
                    cd_virtual_generated = virtual_generated;
                    cd_default = parse_default def }))
        defs
  | _ -> []

(* Primary-key column names in key order, from a
   table-level PRIMARY KEY(a, b DESC, c COLLATE x)
   constraint or a column-level PRIMARY KEY.  [None]
   when no key is found or a key part is not a plain
   column name (expression keys): the caller refuses
   rather than guess the record order.  Only needed
   for WITHOUT ROWID tables, whose record order is
   key columns first. *)
let parse_primary_key sql columns =
  let body_defs =
    match
      (String.index_opt sql '(', String.rindex_opt sql ')')
    with
    | Some open_, Some close when close > open_ ->
        split_top_level
          (String.sub sql (open_ + 1) (close - open_ - 1))
    | _ -> []
  in
  let table_constraint =
    List.find_map
      (fun def ->
        match first_ident def with
        | Some name when is_table_constraint def name ->
            let low = lowercase def in
            if contains_sub low "primary key" then
              match
                ( String.index_opt def '(',
                  String.rindex_opt def ')' )
              with
              | Some o, Some c when c > o ->
                  let parts =
                    split_top_level
                      (String.sub def (o + 1) (c - o - 1))
                  in
                  let names =
                    List.map first_ident parts
                  in
                  if List.for_all Option.is_some names then
                    Some (List.filter_map Fun.id names)
                  else None
              | _ -> None
            else None
        | _ -> None)
      body_defs
  in
  match table_constraint with
  | Some _ as pk -> pk
  | None -> (
      match
        List.filter (fun c -> c.cd_primary_key) columns
      with
      | [ c ] -> Some [ c.cd_name ]
      | _ -> None)

(* Module name of CREATE VIRTUAL TABLE t USING mod(...)
   -- the refusal names it. *)
let parse_virtual_module sql =
  let low = lowercase sql in
  let rec find i =
    if i + 5 > String.length low then None
    else if String.sub low i 5 = "using" then
      first_ident
        (String.sub sql (i + 5)
           (String.length sql - i - 5))
    else find (i + 1)
  in
  find 0

let schema_of_image img =
  let rows = scan_btree img 1 in
  List.filter_map
    (fun (_rowid, values) ->
      match values with
      | [ Text ty; Text name; Text tbl; Int root; sql ] ->
          Some
            { se_type = ty;
              se_name = name;
              se_table = tbl;
              se_rootpage = Int64.to_int root;
              se_sql =
                (match sql with
                 | Text s -> Some s
                 | _ -> None) }
      | _ -> None)
    rows

let table_info_of_entry entry =
  let sql = Option.value entry.se_sql ~default:"" in
  let low = lowercase sql in
  let virtual_ = contains_sub low "create virtual table" in
  let without_rowid = contains_sub low "without rowid" in
  let columns = if virtual_ then [] else parse_columns sql in
  { ti_name = entry.se_name;
    ti_rootpage = entry.se_rootpage;
    ti_sql = sql;
    ti_columns = List.map (fun c -> c.cd_name) columns;
    ti_column_types =
      List.map
        (fun c -> (c.cd_name, c.cd_declared_type))
        columns;
    ti_rowid_alias =
      (* INTEGER PRIMARY KEY aliases the rowid only in
         rowid tables; in a WITHOUT ROWID table the
         value is stored in the record *)
      (if without_rowid then None
       else
         match
           List.find_opt (fun c -> c.cd_integer_pk) columns
         with
         | Some c -> Some c.cd_name
         | None -> None);
    ti_without_rowid = without_rowid;
    ti_virtual = virtual_;
    ti_virtual_module =
      (if virtual_ then parse_virtual_module sql else None);
    ti_virtual_generated =
      List.filter_map
        (fun c ->
          if c.cd_virtual_generated then Some c.cd_name
          else None)
        columns }

let with_image_classified path f =
  try Ok (f (load_image path))
  with
  | Bad e -> Error e
  | Sys_error msg ->
      Error (Duck_db.classified Duck_db.Io_error msg)
  | Unix.Unix_error (e, _, _) ->
      Error
        (Duck_db.classified Duck_db.Io_error
           (Unix.error_message e))

let with_image path f =
  Result.map_error Duck_db.classified_error_to_string
    (with_image_classified path f)

let read_schema_classified path =
  with_image_classified path (fun img -> schema_of_image img)

let read_schema path =
  Result.map_error Duck_db.classified_error_to_string
    (read_schema_classified path)

let read_tables_classified path =
  with_image_classified path (fun img ->
      schema_of_image img
      |> List.filter (fun e -> e.se_type = "table")
      |> List.map table_info_of_entry)

let read_tables path =
  Result.map_error Duck_db.classified_error_to_string
    (read_tables_classified path)

(* Scan one table: (rowid, values aligned to
   [ti_columns]).  Rowid tables scan in rowid order;
   record fields map to stored columns in order
   (VIRTUAL generated columns are not stored and scan
   as NULL); trailing fields missing from older records
   (ALTER TABLE ADD COLUMN) take the literal DEFAULT
   when parsed, else NULL; the rowid alias column
   takes the rowid.  WITHOUT ROWID tables scan in
   primary-key (btree) order and report rowid 0 (there
   is none); their record order is key columns first
   (in key order), then the other stored columns in
   table order, so alignment goes through the parsed
   primary key -- an unparseable key, a record with
   more fields than stored columns, or a record too
   short to hold the key refuses by name instead of
   misaligning.  Virtual tables refuse, naming the
   module. *)
let scan_table_image img ti =
  if ti.ti_virtual then
    bad_unsupported
      (Printf.sprintf
         "virtual table not read: %s (module %s); its \
          shadow tables are ordinary tables and do read"
         ti.ti_name
         (Option.value ti.ti_virtual_module
            ~default:"unknown"));
  let column_defs = parse_columns ti.ti_sql in
  let stored =
    List.filter
      (fun c -> not c.cd_virtual_generated)
      column_defs
  in
  let align record_order values =
    let by_name = Hashtbl.create 16 in
    List.iteri
      (fun i cd ->
        let v =
          match List.nth_opt values i with
          | Some v -> v
          | None -> (
              match cd.cd_default with
              | Some d -> d
              | None -> Null)
        in
        Hashtbl.replace by_name cd.cd_name v)
      record_order;
    List.map
      (fun cd ->
        if cd.cd_virtual_generated then Null
        else
          match Hashtbl.find_opt by_name cd.cd_name with
          | Some v -> v
          | None -> Null)
      column_defs
  in
  if ti.ti_without_rowid then begin
    let pk =
      match parse_primary_key ti.ti_sql column_defs with
      | Some pk -> pk
      | None ->
          bad_unsupported
            ("WITHOUT ROWID table not read: " ^ ti.ti_name
             ^ " (cannot determine primary key order)")
    in
    let pk_defs =
      List.map
        (fun name ->
          match
            List.find_opt
              (fun c ->
                lowercase c.cd_name = lowercase name)
              stored
          with
          | Some cd -> cd
          | None ->
              bad_unsupported
                ("WITHOUT ROWID table not read: "
                 ^ ti.ti_name ^ " (primary key column "
                 ^ name ^ " is not a stored column)"))
        pk
    in
    if
      List.length pk_defs
      <> List.length
           (List.sort_uniq compare
              (List.map (fun c -> c.cd_name) pk_defs))
    then
      bad_unsupported
        ("WITHOUT ROWID table not read: " ^ ti.ti_name
         ^ " (duplicate primary key column)");
    let record_order =
      pk_defs
      @ List.filter
          (fun c ->
            not
              (List.exists
                 (fun pk_cd -> pk_cd.cd_name = c.cd_name)
                 pk_defs))
          stored
    in
    List.map
      (fun values ->
        let n = List.length values in
        if n > List.length record_order then
          bad_corrupt
            ("WITHOUT ROWID table not read: " ^ ti.ti_name
             ^ " (record has more fields than stored \
                columns)");
        if n < List.length pk_defs then
          bad_corrupt
            ("WITHOUT ROWID table not read: " ^ ti.ti_name
             ^ " (record too short to hold the primary \
                key)");
        (0L, align record_order values))
      (scan_index_btree img ti.ti_rootpage)
  end
  else
    List.map
      (fun (rowid, values) ->
        let base = align stored values in
        let aligned =
          List.map2
            (fun cd v ->
              if Some cd.cd_name = ti.ti_rowid_alias then
                Int rowid
              else v)
            column_defs base
        in
        (rowid, aligned))
      (scan_btree img ti.ti_rootpage)

let scan_table_classified path ti =
  with_image_classified path (fun img ->
      scan_table_image img ti)

let scan_table path ti =
  Result.map_error Duck_db.classified_error_to_string
    (scan_table_classified path ti)

(* Load the image once and hand [f] the table list plus
   a per-table scan over that same image (phase 53: the
   legacy stock import walks 33 tables and must not
   re-read the whole file per table).  A scan refusal
   (virtual table, unparseable WITHOUT ROWID key,
   corruption in that table's btree) comes back as
   [Error msg] for that table; a file-level refusal
   (bad magic, journal present, ...) is the outer
   [Error]. *)
let with_tables_classified path f =
  with_image_classified path (fun img ->
      let tables =
        schema_of_image img
        |> List.filter (fun e -> e.se_type = "table")
        |> List.map table_info_of_entry
      in
      f tables (fun ti ->
          try Ok (scan_table_image img ti)
          with Bad e -> Error e))

let with_tables path f =
  with_image path (fun img ->
      let tables =
        schema_of_image img
        |> List.filter (fun e -> e.se_type = "table")
        |> List.map table_info_of_entry
      in
      f tables (fun ti ->
          try Ok (scan_table_image img ti)
          with Bad { Duck_db.message = msg; _ } -> Error msg))

(* ---- import into duck ---- *)

(* FLOAT has no duck cell: "%.17g" Text, which
   [float_of_string] parses back bit-exactly (inf/-inf
   likewise; a crafted NaN lands as "nan"). *)
let duck_cell_of_value = function
  | Null -> Duck_db.Null
  | Int i -> Duck_db.Int i
  | Text s -> Duck_db.Text s
  | Blob s -> Duck_db.Text s
  | Float f -> Duck_db.Text (Printf.sprintf "%.17g" f)

(* ---- FTS5 declaration parsing (phase 63) ----

   CREATE VIRTUAL TABLE docs USING fts5(title, body,
   tag UNINDEXED, tokenize='unicode61', prefix='2 3'):
   arguments are column definitions (a name, optionally
   followed by UNINDEXED -- the only column option
   sqlite accepts) or name=value options (tokenize=,
   content=, content_rowid=, prefix=, columnsize=,
   detail=, ...).  A bare column named e.g. [content]
   or [tokenize] with no [=] is a column.  Anything
   else is unparseable and the caller skips the table
   by name rather than guess. *)

let is_ws c = c = ' ' || c = '\t' || c = '\n' || c = '\r'

let skip_ws s i =
  let n = String.length s in
  let j = ref i in
  while !j < n && is_ws s.[!j] do
    incr j
  done;
  !j

let is_ident_char c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '_' || c = '$' || Char.code c >= 0x80

(* Quoted identifier at [i]: "..." / `...` / '...'
   with the quote doubled to escape, or [...].
   Returns the name and the offset just past it. *)
let parse_quoted_at s i =
  let n = String.length s in
  if i >= n then None
  else
    match s.[i] with
    | '"' | '`' | '\'' ->
        let q = s.[i] in
        let buf = Buffer.create 16 in
        let j = ref (i + 1) in
        let ok = ref false in
        while !j < n && not !ok do
          if s.[!j] = q then
            if !j + 1 < n && s.[!j + 1] = q then begin
              Buffer.add_char buf q;
              j := !j + 2
            end
            else begin
              ok := true;
              incr j
            end
          else begin
            Buffer.add_char buf s.[!j];
            incr j
          end
        done;
        if !ok then Some (Buffer.contents buf, !j)
        else None
    | '[' -> (
        match String.index_from_opt s (i + 1) ']' with
        | Some j ->
            Some (String.sub s (i + 1) (j - i - 1), j + 1)
        | None -> None)
    | _ -> None

(* Split an fts5 argument body at top-level commas,
   respecting quoted identifiers/strings (with doubled
   quote escapes) and parentheses. *)
let split_fts5_args body =
  let parts = ref [] in
  let depth = ref 0 in
  let start = ref 0 in
  let i = ref 0 in
  let n = String.length body in
  while !i < n do
    (match body.[!i] with
     | '(' -> incr depth
     | ')' -> decr depth
     | '"' | '`' | '\'' ->
         let q = body.[!i] in
         incr i;
         let closed = ref false in
         while !i < n && not !closed do
           if body.[!i] = q then
             if !i + 1 < n && body.[!i + 1] = q then
               i := !i + 2
             else closed := true
           else incr i
         done
     | '[' ->
         while !i < n && body.[!i] <> ']' do
           incr i
         done
     | ',' when !depth = 0 ->
         parts :=
           String.sub body !start (!i - !start) :: !parts;
         start := !i + 1
     | _ -> ());
    incr i
  done;
  parts := String.sub body !start (n - !start) :: !parts;
  List.rev !parts

(* Unquote an option value: 'src' / "src" / src / '' *)
let unquote_option_value v =
  let v = trim v in
  if v = "" then Some ""
  else
    match parse_quoted_at v 0 with
    | Some (name, j) when trim (String.sub v j (String.length v - j)) = "" ->
        Some name
    | Some _ -> None
    | None ->
        if
          String.for_all
            (fun c -> is_ident_char c || c = '.' || c = '-')
            v
        then Some v
        else None

(* Parse the fts5(...) argument list of a CREATE
   VIRTUAL TABLE statement into declared columns (in
   order, UNINDEXED columns included) and options
   (lowercased name, unquoted value). *)
let parse_fts5_decl sql =
  let n = String.length sql in
  let low = lowercase sql in
  let rec find_using i =
    if i + 5 > n then None
    else if
      String.sub low i 5 = "using"
      && (i = 0 || not (is_ident_char low.[i - 1]))
      && (i + 5 >= n || not (is_ident_char low.[i + 5]))
    then Some (i + 5)
    else find_using (i + 1)
  in
  match find_using 0 with
  | None -> Error "no USING clause"
  | Some after_using -> (
      let i = skip_ws sql after_using in
      let module_end =
        match parse_quoted_at sql i with
        | Some (_, j) -> Some j
        | None ->
            let j = ref i in
            while !j < n && is_ident_char sql.[!j] do
              incr j
            done;
            if !j > i then Some !j else None
      in
      match module_end with
      | None -> Error "no module name"
      | Some j -> (
          let open_ = skip_ws sql j in
          if open_ >= n || sql.[open_] <> '(' then
            Error "no module argument list"
          else
            (* matching close paren, quote-aware *)
            let depth = ref 0 in
            let k = ref open_ in
            let close = ref None in
            while !k < n && !close = None do
              (match sql.[!k] with
               | '(' -> incr depth
               | ')' ->
                   decr depth;
                   if !depth = 0 then close := Some !k
               | '"' | '`' | '\'' -> (
                   match parse_quoted_at sql !k with
                   | Some (_, past) -> k := past - 1
                   | None -> k := n)
               | '[' -> (
                   match String.index_from_opt sql !k ']' with
                   | Some past -> k := past
                   | None -> k := n)
               | _ -> ());
              incr k
            done;
            match !close with
            | None -> Error "unbalanced parentheses"
            | Some close ->
                let body =
                  String.sub sql (open_ + 1)
                    (close - open_ - 1)
                in
                let columns = ref [] in
                let options = ref [] in
                let error = ref None in
                let fail msg =
                  if !error = None then error := Some msg
                in
                List.iter
                  (fun arg ->
                    let arg = trim arg in
                    if arg = "" then
                      fail "empty argument"
                    else
                      match parse_quoted_at arg 0 with
                      | Some (name, past) ->
                          let rest =
                            trim
                              (String.sub arg past
                                 (String.length arg - past))
                          in
                          if
                            rest = ""
                            || lowercase rest = "unindexed"
                          then
                            columns :=
                              (name, lowercase rest = "unindexed")
                              :: !columns
                          else
                            fail
                              ("unrecognized column option: "
                               ^ rest)
                      | None ->
                          let m = String.length arg in
                          let j = ref 0 in
                          while
                            !j < m && is_ident_char arg.[!j]
                          do
                            incr j
                          done;
                          if
                            !j = 0
                            || (arg.[0] >= '0'
                                && arg.[0] <= '9')
                          then
                            fail
                              ("unparseable argument: "
                               ^ arg)
                          else
                            let name =
                              String.sub arg 0 !j
                            in
                            let rest_at = skip_ws arg !j in
                            if
                              rest_at < m
                              && arg.[rest_at] = '='
                            then
                              let raw_value =
                                String.sub arg (rest_at + 1)
                                  (m - rest_at - 1)
                              in
                              match
                                unquote_option_value
                                  raw_value
                              with
                              | Some value ->
                                  options :=
                                    (lowercase name, value)
                                    :: !options
                              | None ->
                                  fail
                                    ("unparseable option \
                                      value: " ^ arg)
                            else
                              let rest =
                                trim
                                  (String.sub arg !j (m - !j))
                              in
                              if
                                rest = ""
                                || lowercase rest
                                   = "unindexed"
                              then
                                columns :=
                                  ( name,
                                    lowercase rest
                                    = "unindexed" )
                                  :: !columns
                              else
                                fail
                                  ("unrecognized column \
                                    option: " ^ rest))
                  (split_fts5_args body);
                match !error with
                | Some msg -> Error msg
                | None ->
                    let columns = List.rev !columns in
                    let options = List.rev !options in
                    let lowered =
                      List.map
                        (fun (c, _) -> lowercase c)
                        columns
                    in
                    if columns = [] then
                      Error "no declared columns"
                    else if
                      List.length lowered
                      <> List.length
                           (List.sort_uniq compare lowered)
                    then Error "duplicate column name"
                    else if
                      List.exists
                        (fun c ->
                          c = "rowid" || c = "docid")
                        lowered
                    then
                      Error "reserved fts5 column name"
                    else
                      let content_opts =
                        List.filter
                          (fun (k, _) -> k = "content")
                          options
                      in
                      let rowid_opts =
                        List.filter
                          (fun (k, _) ->
                            k = "content_rowid")
                          options
                      in
                      if List.length content_opts > 1 then
                        Error "duplicate content option"
                      else if List.length rowid_opts > 1
                      then
                        Error
                          "duplicate content_rowid option"
                      else Ok (columns, options)))

(* ---- rtree declaration parsing + shadow rebuild
   (phase 69) ----

   CREATE VIRTUAL TABLE rt USING rtree(id, x0, x1,
   y0, y1, +label): the first argument names the id
   column, then 1..5 dimension pairs of coordinate
   columns, then auxiliary columns marked with a
   leading [+]; any argument may carry type/constraint
   words sqlite ignores (the stored types are fixed:
   id INT, coordinates REAL, or INT for rtree_i32,
   auxiliary columns untyped).  The shadows are
   <name>_rowid (rowid INTEGER PRIMARY KEY, nodeno,
   a0.. for the auxiliary values), <name>_node
   (nodeno INTEGER PRIMARY KEY, data) and
   <name>_parent (nodeno INTEGER PRIMARY KEY,
   parentnode).  A node blob is a 2-byte depth
   (meaningful only on the root, nodeno 1: the tree
   height minus one; every other node stores 0 and
   sqlite ignores the field there), a 2-byte cell
   count, then cells of an
   8-byte big-endian id (the rowid in a leaf, the
   child nodeno in an interior node) and, per
   dimension, a big-endian float32 min/max pair (or
   int32 pair for rtree_i32), zero-padded to the node
   size sqlite derives from the page size:
   min(4 + 51 * cell_size, usable_page - 64).
   Coordinates are already float32-rounded by sqlite
   on insert (outward, see the writer), so the
   logical row carries the stored value exactly:
   a Float cell, which lands in duck as "%.17g" Text
   and is counted like any float cell (phase 53);
   rtree_i32 coordinates are Int cells.  Rows come
   back in id order; the tree shape itself is not
   carried, the writer re-synthesizes a balanced one.

   The rebuild is validation-gated, like the
   contentless FTS5 one: shadow shapes, node blob
   sizes, parent/rowid mappings
   matching the tree walk exactly, no orphan or
   duplicate nodes/ids, every cell min <= max, no
   NaN coordinate (sqlite answers NULL for one, which
   has no faithful logical form here) and interior
   bounding boxes containing their children (the
   rtreecheck conditions).  Anything else demotes to
   a named skip and the shadows import as ordinary
   tables, so no data is silently dropped or
   misread. *)

type rtree_decl = {
  rt_i32 : bool;
  rt_id_column : string;
  (* coordinate columns, min/max pairs, 2..10 *)
  rt_coord_columns : string list;
  rt_aux_columns : string list;
}

let rtree_columns decl =
  decl.rt_id_column :: decl.rt_coord_columns
  @ decl.rt_aux_columns

let rtree_shadow_suffixes =
  [ "_rowid"; "_node"; "_parent" ]

(* argument body of USING <module>(...), quote-aware *)
let virtual_table_args sql =
  let n = String.length sql in
  let low = lowercase sql in
  let rec find_using i =
    if i + 5 > n then None
    else if
      String.sub low i 5 = "using"
      && (i = 0 || not (is_ident_char low.[i - 1]))
      && (i + 5 >= n || not (is_ident_char low.[i + 5]))
    then Some (i + 5)
    else find_using (i + 1)
  in
  match find_using 0 with
  | None -> Error "no USING clause"
  | Some after_using -> (
      let i = skip_ws sql after_using in
      let module_end =
        match parse_quoted_at sql i with
        | Some (_, j) -> Some j
        | None ->
            let j = ref i in
            while !j < n && is_ident_char sql.[!j] do
              incr j
            done;
            if !j > i then Some !j else None
      in
      match module_end with
      | None -> Error "no module name"
      | Some j -> (
          let open_ = skip_ws sql j in
          if open_ >= n || sql.[open_] <> '(' then
            Error "no module argument list"
          else
            let depth = ref 0 in
            let k = ref open_ in
            let close = ref None in
            while !k < n && !close = None do
              (match sql.[!k] with
               | '(' -> incr depth
               | ')' ->
                   decr depth;
                   if !depth = 0 then close := Some !k
               | '"' | '`' | '\'' -> (
                   match parse_quoted_at sql !k with
                   | Some (_, past) -> k := past - 1
                   | None -> k := n)
               | '[' -> (
                   match String.index_from_opt sql !k ']'
                   with
                   | Some past -> k := past
                   | None -> k := n)
               | _ -> ());
              incr k
            done;
            match !close with
            | None -> Error "unbalanced parentheses"
            | Some close ->
                Ok
                  (split_fts5_args
                     (String.sub sql (open_ + 1)
                        (close - open_ - 1)))))

let parse_rtree_decl ~i32 sql =
  match virtual_table_args sql with
  | Error detail -> Error detail
  | Ok args ->
      let parse_arg arg =
        let arg = trim arg in
        if arg = "" then Error "empty argument"
        else
          let aux, arg =
            if arg.[0] = '+' then
              (true, String.sub arg 1 (String.length arg - 1))
            else (false, arg)
          in
          let name_rest =
            match parse_quoted_at arg 0 with
            | Some (name, past) ->
                Some
                  ( name,
                    String.sub arg past
                      (String.length arg - past) )
            | None ->
                let m = String.length arg in
                let j = ref 0 in
                while !j < m && is_ident_char arg.[!j] do
                  incr j
                done;
                if
                  !j = 0
                  || (arg.[0] >= '0' && arg.[0] <= '9')
                then None
                else
                  Some
                    ( String.sub arg 0 !j,
                      String.sub arg !j (m - !j) )
          in
          match name_rest with
          | None -> Error ("unparseable argument: " ^ arg)
          | Some (name, _rest) ->
              (* type/constraint words after the name are
                 ignored by sqlite entirely (types are
                 fixed, CHECK/DEFAULT/NOT NULL on a
                 virtual-table column are not enforced),
                 so only the name is read *)
              if name = "" then Error "empty column name"
              else Ok (aux, name)
      in
      let rec collect acc = function
        | [] -> Ok (List.rev acc)
        | arg :: rest -> (
            match parse_arg arg with
            | Error detail -> Error detail
            | Ok parsed -> collect (parsed :: acc) rest)
      in
      (match collect [] args with
       | Error detail -> Error detail
       | Ok parsed -> (
           let names = List.map snd parsed in
           let lowered = List.map lowercase names in
           let aux_flags = List.map fst parsed in
           let n_aux =
             List.length
               (List.filter (fun aux -> aux) aux_flags)
           in
           let aux_trailing =
             let rec go seen_aux = function
               | [] -> true
               | true :: rest -> go true rest
               | false :: rest ->
                   (not seen_aux) && go false rest
             in
             go false aux_flags
           in
           let n_plain = List.length parsed - n_aux in
           if List.length parsed < 3 then
             Error "too few columns for an rtree table"
           else if not aux_trailing then
             Error "auxiliary columns must be last"
           else if (match aux_flags with
                    | true :: _ -> true
                    | _ -> false)
           then Error "auxiliary id column"
           else if n_plain mod 2 = 0 then
             Error "wrong number of columns for an rtree table"
           else if n_plain > 11 then
             Error "too many dimensions for an rtree table"
           else if
             List.length lowered
             <> List.length
                  (List.sort_uniq compare lowered)
           then Error "duplicate column name"
           else
             let plain =
               List.filter_map
                 (fun (aux, name) ->
                   if aux then None else Some name)
                 parsed
             in
             let aux_columns =
               List.filter_map
                 (fun (aux, name) ->
                   if aux then Some name else None)
                 parsed
             in
             match plain with
             | id_column :: coord_columns ->
                 Ok
                   { rt_i32 = i32;
                     rt_id_column = id_column;
                     rt_coord_columns = coord_columns;
                     rt_aux_columns = aux_columns }
             | [] -> Error "no declared columns"))

(* node blob size sqlite derives from the page size *)
let rtree_node_size ~page_size ~reserved dims =
  let cell_size = 8 + (8 * dims) in
  min (4 + (51 * cell_size)) (page_size - reserved - 64)

let reconstruct_rtree ?module_name img ti decl find_ti =
  let module_name =
    match module_name with
    | Some name -> name
    | None -> if decl.rt_i32 then "rtree_i32" else "rtree"
  in
  let skip detail =
    Error
      ("virtual table (module " ^ module_name ^ "): "
       ^ detail
       ^ "; shadow tables imported as ordinary tables")
  in
  let dims = List.length decl.rt_coord_columns / 2 in
  let shadow suffix expected_columns alias =
    match find_ti (ti.ti_name ^ suffix) with
    | None -> Error ("no " ^ ti.ti_name ^ suffix
                     ^ " shadow table, not rebuilt")
    | Some shadow_ti ->
        if
          shadow_ti.ti_virtual
          || shadow_ti.ti_without_rowid
          || List.map lowercase shadow_ti.ti_columns
             <> expected_columns
          || (match shadow_ti.ti_rowid_alias with
              | Some a -> lowercase a <> alias
              | None -> true)
        then
          Error
            (ti.ti_name ^ suffix
             ^ " shape does not match the declaration, \
                not rebuilt")
        else
          try Ok (scan_table_image img shadow_ti)
          with Bad { Duck_db.message = msg; _ } ->
            Error
              (ti.ti_name ^ suffix ^ " not readable ("
               ^ msg ^ "), not rebuilt")
  in
  let ( let* ) = Result.bind in
  let aux_shadow_columns =
    "rowid" :: "nodeno"
    :: List.mapi
         (fun i _ -> "a" ^ string_of_int i)
         decl.rt_aux_columns
  in
  let* node_rows =
    match shadow "_node" [ "nodeno"; "data" ] "nodeno" with
    | Ok rows -> Ok rows
    | Error detail -> skip detail
  in
  let* rowid_rows =
    match shadow "_rowid" aux_shadow_columns "rowid" with
    | Ok rows -> Ok rows
    | Error detail -> skip detail
  in
  let* parent_rows =
    match
      shadow "_parent" [ "nodeno"; "parentnode" ] "nodeno"
    with
    | Ok rows -> Ok rows
    | Error detail -> skip detail
  in
  (* decode node blobs *)
  let cell_size = 8 + (8 * dims) in
  let node_size =
    rtree_node_size ~page_size:img.page_size
      ~reserved:img.reserved dims
  in
  let be64 s pos =
    let acc = ref 0L in
    for k = 0 to 7 do
      acc :=
        Int64.logor
          (Int64.shift_left !acc 8)
          (Int64.of_int (Char.code s.[pos + k]))
    done;
    !acc
  in
  let be32 s pos =
    let acc = ref 0l in
    for k = 0 to 3 do
      acc :=
        Int32.logor
          (Int32.shift_left !acc 8)
          (Int32.of_int (Char.code s.[pos + k]))
    done;
    !acc
  in
  (* cell: id, coordinate values, numeric coordinates
     for bounding-box checks (int32 is exact in a
     double) *)
  let decode_node nodeno data =
    if String.length data <> node_size then
      Error
        (Printf.sprintf
           "node %Ld blob is %d bytes, expected %d, \
            not rebuilt"
           nodeno (String.length data) node_size)
    else
      let depth = u16be data 0 in
      let n_cells = u16be data 2 in
      if 4 + (n_cells * cell_size) > node_size then
        Error
          (Printf.sprintf
             "node %Ld holds %d cells over capacity, \
              not rebuilt"
             nodeno n_cells)
      else
        let cells =
          List.init n_cells (fun i ->
              let pos = 4 + (i * cell_size) in
              let id = be64 data pos in
              let coords =
                List.init (2 * dims) (fun k ->
                    let bits = be32 data (pos + 8 + (4 * k)) in
                    if decl.rt_i32 then
                      ( Int (Int64.of_int32 bits),
                        Int32.to_float bits )
                    else
                      let f = Int32.float_of_bits bits in
                      (Float f, f))
              in
              (id, List.map fst coords, List.map snd coords))
        in
        Ok (depth, cells)
  in
  let nodes = Hashtbl.create 64 in
  let rec collect_nodes = function
    | [] -> Ok ()
    | (nodeno, values) :: rest -> (
        match values with
        | [ _; (Blob data | Text data) ] -> (
            match decode_node nodeno data with
            | Error detail -> Error detail
            | Ok node ->
                Hashtbl.replace nodes nodeno node;
                collect_nodes rest)
        | _ ->
            Error
              (Printf.sprintf
                 "node %Ld data is not a blob, not rebuilt"
                 nodeno))
  in
  let* () =
    match collect_nodes node_rows with
    | Ok () -> Ok ()
    | Error detail -> skip detail
  in
  (* _rowid mapping: id -> (nodeno, auxiliary values) *)
  let rowid_map = Hashtbl.create 64 in
  let rec collect_rowids = function
    | [] -> Ok ()
    | (rowid, values) :: rest -> (
        match values with
        | _ :: Int nodeno :: aux ->
            Hashtbl.replace rowid_map rowid (nodeno, aux);
            collect_rowids rest
        | _ ->
            Error
              (Printf.sprintf
                 "_rowid row %Ld has no integer nodeno, \
                  not rebuilt"
                 rowid))
  in
  let* () =
    match collect_rowids rowid_rows with
    | Ok () -> Ok ()
    | Error detail -> skip detail
  in
  let parent_map = Hashtbl.create 64 in
  let rec collect_parents = function
    | [] -> Ok ()
    | (nodeno, values) :: rest -> (
        match values with
        | [ _; Int parent ] ->
            Hashtbl.replace parent_map nodeno parent;
            collect_parents rest
        | _ ->
            Error
              (Printf.sprintf
                 "_parent row %Ld has no integer \
                  parentnode, not rebuilt"
                 nodeno))
  in
  let* () =
    match collect_parents parent_rows with
    | Ok () -> Ok ()
    | Error detail -> skip detail
  in
  (* walk the tree from the root (nodeno 1), checking
     the rtreecheck conditions as we go *)
  let visited = Hashtbl.create 64 in
  let expected_parents = Hashtbl.create 64 in
  let leaf_rows = ref [] in
  let cell_ok (_id, _values, numeric) =
    let rec go = function
      | lo :: hi :: rest ->
          (not (Float.is_nan lo))
          && (not (Float.is_nan hi))
          && lo <= hi && go rest
      | _ -> true
    in
    go numeric
  in
  let rec walk nodeno remaining =
    if Hashtbl.mem visited nodeno then
      Error
        (Printf.sprintf
           "node %Ld reached twice, not rebuilt" nodeno)
    else
      match Hashtbl.find_opt nodes nodeno with
      | None ->
          Error
            (Printf.sprintf
               "node %Ld missing, not rebuilt" nodeno)
      | Some (_depth, cells) ->
          if not (List.for_all cell_ok cells) then
            Error
              (Printf.sprintf
                 "node %Ld holds a NaN or inverted \
                  coordinate pair, not rebuilt"
                 nodeno)
          else begin
            Hashtbl.replace visited nodeno ();
            if remaining = 0 then begin
              List.iter
                (fun (id, values, _numeric) ->
                  leaf_rows :=
                    (id, nodeno, values) :: !leaf_rows)
                cells;
              Ok ()
            end
            else
              let rec go = function
                | [] -> Ok ()
                | (child, _values, numeric) :: rest -> (
                    Hashtbl.replace expected_parents child
                      nodeno;
                    match walk child (remaining - 1) with
                    | Error detail -> Error detail
                    | Ok () ->
                        (* the interior cell's box must
                           contain every cell of the
                           child node *)
                        let _child_depth, child_cells =
                          Hashtbl.find nodes child
                        in
                        let contained =
                          List.for_all
                            (fun (_cid, _cv, child_numeric) ->
                              let rec dims_ok i =
                                i >= dims
                                || (List.nth numeric (2 * i)
                                    <= List.nth child_numeric
                                         (2 * i)
                                    && List.nth child_numeric
                                         ((2 * i) + 1)
                                       <= List.nth numeric
                                            ((2 * i) + 1)
                                    && dims_ok (i + 1))
                              in
                              dims_ok 0)
                            child_cells
                        in
                        if contained then go rest
                        else
                          Error
                            (Printf.sprintf
                               "node %Ld box does not \
                                contain child node %Ld, \
                                not rebuilt"
                               nodeno child))
              in
              go cells
          end
  in
  let root_depth =
    match Hashtbl.find_opt nodes 1L with
    | None -> None
    | Some (depth, _cells) -> Some depth
  in
  let* () =
    match root_depth with
    | None -> skip "root node 1 missing, not rebuilt"
    | Some depth -> (
        match walk 1L depth with
        | Ok () -> Ok ()
        | Error detail -> skip detail)
  in
  if Hashtbl.length visited <> Hashtbl.length nodes then
    skip "orphan node rows, not rebuilt"
  else if
    Hashtbl.length expected_parents
    <> Hashtbl.length parent_map
    || Hashtbl.fold
         (fun child parent badflag ->
           badflag
           || Hashtbl.find_opt parent_map child
              <> Some parent)
         expected_parents false
  then
    skip "_parent mapping does not match the tree, not rebuilt"
  else
    let ids = List.map (fun (id, _, _) -> id) !leaf_rows in
    let sorted_ids = List.sort Int64.compare ids in
    let rec has_dup = function
      | a :: (b :: _ as rest) -> a = b || has_dup rest
      | _ -> false
    in
    if has_dup sorted_ids then
      skip "duplicate id in leaf cells, not rebuilt"
    else if
      List.length ids <> Hashtbl.length rowid_map
      || List.exists
           (fun (id, nodeno, _values) ->
             match Hashtbl.find_opt rowid_map id with
             | Some (mapped, _aux) -> mapped <> nodeno
             | None -> true)
           !leaf_rows
    then
      skip "_rowid mapping does not match the leaves, not rebuilt"
    else
      Ok
        (!leaf_rows
         |> List.sort (fun (a, _, _) (b, _, _) ->
                Int64.compare a b)
         |> List.map (fun (id, _nodeno, values) ->
                let _mapped, aux =
                  Hashtbl.find rowid_map id
                in
                Int id :: values @ aux))

(* ---- geopoly declaration parsing + shadow rebuild
   (phase 216) ----

   CREATE VIRTUAL TABLE geo USING geopoly(label,
   weight): the declared columns are _shape (hidden,
   the polygon blob) plus the auxiliary columns named
   in the argument list, which may be empty or absent
   entirely.  Geopoly is an rtree interface with two
   dimensions: the shadows are the rtree ones
   (<name>_node/_rowid/_parent), each leaf cell holds
   the polygon's bounding box as float32 min/max
   pairs, and _rowid's a0 column holds the _shape
   blob itself, a1.. the auxiliary values.  The
   rebuild reuses the rtree structural validation
   gate, then checks each row the way sqlite's insert
   would have produced it: _shape is a blob (a valid
   polygon blob whose bounding box equals the leaf
   cell, or a malformed blob, which sqlite accepts
   with a zero bounding box) or GeoJSON text naming a
   valid polygon with a matching box (sqlite converts
   text to the blob on insert, so text in the shadow
   only arrives by hand); anything else -- NULL or
   numeric _shape, invalid JSON text, a box that
   disagrees with the shape -- demotes to a named
   skip and the shadows import as ordinary tables.
   Logical rows are _shape plus auxiliary values in
   rowid order; rowids themselves are not stored,
   like the FTS5 rebuilds, so export reassigns them
   1..n in row order.  The polygon semantics live in
   Duck_geopoly. *)

type geopoly_decl = { gp_aux_columns : string list }

let geopoly_columns decl = "_shape" :: decl.gp_aux_columns

let parse_geopoly_decl sql =
  let args =
    match virtual_table_args sql with
    | Ok args -> Ok args
    | Error "no module argument list" -> Ok []
    | Error detail -> Error detail
  in
  match args with
  | Error detail -> Error detail
  | Ok [ arg ] when trim arg = "" -> Ok { gp_aux_columns = [] }
  | Ok args ->
      let parse_arg arg =
        let arg = trim arg in
        if arg = "" then Error "empty argument"
        else if arg.[0] = '+' then
          Error
            ("auxiliary marker in geopoly argument: " ^ arg)
        else
          let name_rest =
            match parse_quoted_at arg 0 with
            | Some (name, past) ->
                Some
                  ( name,
                    String.sub arg past
                      (String.length arg - past) )
            | None ->
                let m = String.length arg in
                let j = ref 0 in
                while !j < m && is_ident_char arg.[!j] do
                  incr j
                done;
                if
                  !j = 0
                  || (arg.[0] >= '0' && arg.[0] <= '9')
                then None
                else
                  Some
                    ( String.sub arg 0 !j,
                      String.sub arg !j (m - !j) )
          in
          match name_rest with
          | None -> Error ("unparseable argument: " ^ arg)
          | Some (name, _rest) ->
              if name = "" then Error "empty column name"
              else Ok name
      in
      let rec collect acc = function
        | [] -> Ok (List.rev acc)
        | arg :: rest -> (
            match parse_arg arg with
            | Error detail -> Error detail
            | Ok name -> collect (name :: acc) rest)
      in
      (match collect [] args with
       | Error detail -> Error detail
       | Ok names ->
           let lowered =
             List.map lowercase ("_shape" :: names)
           in
           if
             List.length lowered
             <> List.length (List.sort_uniq compare lowered)
           then Error "duplicate column name"
           else Ok { gp_aux_columns = names })

let reconstruct_geopoly img ti decl find_ti =
  let skip detail =
    Error
      ("virtual table (module geopoly): " ^ detail
       ^ "; shadow tables imported as ordinary tables")
  in
  let rtree_decl =
    { rt_i32 = false;
      rt_id_column = "rowid";
      rt_coord_columns = [ "x0"; "x1"; "y0"; "y1" ];
      rt_aux_columns = "_shape" :: decl.gp_aux_columns }
  in
  match
    reconstruct_rtree ~module_name:"geopoly" img ti
      rtree_decl find_ti
  with
  | Error reason -> Error reason
  | Ok rows ->
      let rec validate acc = function
        | [] -> Ok (List.rev acc)
        | row :: rest -> (
            match row with
            | Int _id
              :: Float mnx :: Float mxx :: Float mny
              :: Float mxy :: shape :: aux ->
                let expected =
                  match shape with
                  | Blob bytes -> (
                      match Duck_geopoly.parse_blob bytes with
                      | Some polygon ->
                          Some
                            (Duck_geopoly.bbox_coords polygon)
                      | None -> Some (0.0, 0.0, 0.0, 0.0))
                  | Text text -> (
                      match Duck_geopoly.parse_json text with
                      | Some polygon ->
                          Some
                            (Duck_geopoly.bbox_coords polygon)
                      | None -> None)
                  | Null | Int _ | Float _ -> None
                in
                (match expected with
                 | Some (emnx, emxx, emny, emxy)
                   when emnx = mnx && emxx = mxx
                        && emny = mny && emxy = mxy ->
                     validate ((shape :: aux) :: acc) rest
                 | Some _ ->
                     skip
                       "_shape bounding box does not match \
                        the leaf cell, not rebuilt"
                 | None ->
                     skip
                       "_shape does not contain a valid \
                        polygon, not rebuilt")
            | _ -> skip "unexpected leaf row shape, not rebuilt")
      in
      validate [] rows

(* Phases 63/65: shadow-aware import planning, shared
   by [import_to_duck] and the phase-64 schema
   derivation so both agree on which shadow tables a
   rebuilt virtual table consumes.  A contentful FTS5
   table (no content= option, a <name>_content shadow
   of shape id, c0..cN-1 matching the N declared
   columns) is rebuilt as a duck table of its logical
   rows -- declared column names, values from
   _content in id (= rowid) order.  An external-content
   FTS5 table (content='<table>', phase 65 -- the
   session_search Text layout) is rebuilt the same way
   from its content table: declared columns are read
   from the content table's like-named columns (extra
   content columns stay only in the content table,
   which also imports as an ordinary table), rows are
   ordered by the content_rowid column's values, or by
   the content table's rowid when no content_rowid is
   given; rowid values themselves are not stored, like
   an ordinary table import.  Either rebuild consumes
   its shadow set (contentful: _data/_idx/_content/
   _docsize/_config; external: the same minus _content,
   which sqlite does not create for it, so an ordinary
   <name>_content table is never swallowed) and reports
   it in [ir_shadow_tables] instead of polluting duck
   as separate tables.  Phase 67: a contentless FTS5
   table (content='' -- the session_search Compact
   layout) is rebuilt from its index segment leaves
   when detail=full and columnsize is on: the logical
   row per live docsize rowid holds, per column, the
   indexed terms in position order joined by spaces
   (Null when the column has no terms) -- pseudo-text,
   not the original text (porter stems and folded
   forms, UNINDEXED values and NULL/empty/punctuation
   distinctions are not stored in a contentless
   index).  The reconstruction is validation-gated:
   per column the recovered positions must be exactly
   0..docsize-1, else the plan demotes to a named
   skip and the shadows import as ordinary tables.
   This rebuilds logical rows, not the FTS index: no
   MATCH/bm25 state is carried over, and a stale index
   (content rows inserted without the layout triggers)
   rebuilds to the content truth, not to what MATCH
   would have answered.  Phase 81: every detail x
   columnsize shape rebuilds.  detail=full with
   columnsize=0 recovers the same pseudo-text from
   positions alone (validated contiguous 0..n-1 per
   column); detail=column recovers the distinct terms
   per column and detail=none the distinct terms per
   document, padded with repeats to the _docsize
   counts when columnsize is on (the index stores no
   multiplicity or, for detail=none, column
   attribution, so the padding repeats and the
   detail=none column assignment are a deterministic
   representation choice, not recovered truth -- the
   exported index, _docsize and averages are still
   identical to the source, and sqlite bm25 for a
   contentless detail!=full table is identically 0).
   With columnsize=0 there is no _docsize: live
   documents are those with postings after delete
   events, and a tokenless document leaves no trace
   in the index at all, so it does not rebuild (the
   carried averages still count it, as in sqlite).  Phase 69: an rtree/rtree_i32
   table is rebuilt the same way from its
   _node/_rowid/_parent shadows under the structural
   validation gate above, consuming the three shadows;
   logical rows are id, stored coordinates and
   auxiliary values in id order.  Every other virtual
   table (other
   modules, unparseable declaration, _content shape
   mismatch, external content that is missing, a view,
   virtual, sqlite-internal, its own shadow, missing a
   declared or content_rowid column, WITHOUT ROWID
   with no content_rowid, or holding a declared column
   as VIRTUAL generated, whose values this reader
   cannot compute) skips by name with the reason, and
   its shadow tables are imported as ordinary tables
   so their data is not silently dropped.  An ordinary
   table that merely ends in _content (no matching
   virtual table) imports as usual.  The legacy stock
   import in sqlite_store.ml goes through
   [with_tables] and is untouched: a virtual table
   among its 33 still fails that import by name. *)

type fts_rebuild =
  (* declared columns (name, unindexed), declaration
     options, _content shadow table *)
  | Fts_contentful of
      (string * bool) list * (string * string) list
      * table_info
  (* declared columns, options, content table,
     declared-column indices into the content table,
     content_rowid column index (None = the content
     table's rowid) *)
  | Fts_external of
      (string * bool) list * (string * string) list
      * table_info * int list * int option
  (* declared columns, options, contentless_delete
     flag, reconstructed pseudo-text rows in rowid
     order, source averages blob (phase 67;
     validation already passed) *)
  | Fts_contentless of
      (string * bool) list * (string * string) list
      * bool * value list list * string
  (* declaration, reconstructed logical rows in id
     order (phase 69; validation already passed) *)
  | Rtree_rebuild of rtree_decl * value list list
  (* declaration, reconstructed logical rows in
     rowid order (phase 216) *)
  | Geopoly_rebuild of geopoly_decl * value list list

let contentful_shadow_suffixes =
  [ "_data"; "_idx"; "_content"; "_docsize"; "_config" ]

let external_shadow_suffixes =
  [ "_data"; "_idx"; "_docsize"; "_config" ]

(* Phase 67: contentless reconstruction.  Segment
   leaves live in _data at id (segid lsl 37) lor pgno
   (pgno with bit 36 set is an interior page, ignored:
   every leaf is its own _data row; ids with segid
   >= 65536 are contentless_delete tombstone pages,
   ignored -- live documents are the _docsize rows).
   A leaf is a 4-byte header, term entries and a
   footer of varint entry-offset deltas; the footer
   offset is the header's low 16 bits (sqlite leaves
   are ~4052 bytes), or the whole 32 bits for the
   oversized single-doclist leaves this writer
   used to produce.  When a doclist splits across
   leaves (at any byte boundary, even inside one
   document entry) the continuation leaf carries a
   completion region completing the previous leaf's
   last doclist entry, then a fresh doclist for the
   same term, absolute rowid first, up to the first
   footer entry: with a fresh doclist present the
   header high word is the restart offset where it
   starts (>= 4; 4 is an empty completion), and
   with none (one huge entry still completing, or
   the doclist ending in the completion) the high
   word is 0 and the completion runs to the first
   footer entry or the leaf end.  Entries are
   prefix-compressed terms
   ('0' ^ token for the main index, a higher lead
   byte for prefix indexes, skipped) followed by a
   doclist: signed rowid deltas, each with a position
   list (header varint = 2 * byte length; an odd
   header is a 'delete' command entry for that term
   and document, no position bytes).  Position bytes
   are varints: 1 switches column (next varint is the
   absolute column index, phase 79), otherwise
   position delta + 2.
   Events apply in (segid, pgno) order; a delete
   event removes the term's postings in the document.
   With contentless_delete the _docsize origin column
   names the segment holding the live version: when
   that segment still exists only its events count
   for the document (an update's old version may
   still sit in an older segment), otherwise all
   events count (the version was merged into another
   segment, which drops tombstoned postings).  Either
   way the docsize validation below is the gate. *)
type cl_event =
  | Cl_post of int64 * string * int64 * (int * int) list
  (* segid, token, rowid, (column, position) list *)
  | Cl_delete of int64 * string * int64

let reconstruct_contentless img ti decl_columns options
    find_ti =
  let n_columns = List.length decl_columns in
  let skip detail =
    Error
      ("virtual table (module fts5): contentless \
        (content='') " ^ detail
       ^ "; shadow tables imported as ordinary tables")
  in
  let option_values name =
    List.filter_map
      (fun (k, v) -> if k = name then Some v else None)
      options
  in
  let known =
    [ "content"; "tokenize"; "prefix"; "detail";
      "columnsize"; "contentless_delete" ]
  in
  match
    List.find_opt
      (fun (k, _) -> not (List.mem k known))
      options
  with
  | Some (k, _) -> skip ("option " ^ k ^ " not rebuilt")
  | None -> (
      let single name =
        match option_values name with
        | [] -> Ok None
        | [ v ] -> Ok (Some (lowercase v))
        | _ -> Error ("duplicate option " ^ name)
      in
      let ( let* ) = Result.bind in
      let* detail = single "detail" in
      let* columnsize = single "columnsize" in
      let* delete_flag = single "contentless_delete" in
      let* prefix = single "prefix" in
      match (detail, columnsize, delete_flag) with
      | Some other, _, _
        when other <> "full" && other <> "column"
             && other <> "none" ->
          skip ("detail=" ^ other ^ " not rebuilt")
      | _, Some other, _
        when other <> "0" && other <> "1" ->
          skip ("columnsize=" ^ other ^ " not rebuilt")
      | _, _, Some other
        when other <> "0" && other <> "1" ->
          skip
            ("contentless_delete=" ^ other
             ^ " not rebuilt")
      | _, Some "0", Some "1" ->
          (* sqlite's CREATE refuses this combination;
             a hand-crafted declaration naming it is
             not rebuilt *)
          skip
            "contentless_delete=1 with columnsize=0 \
             not rebuilt"
      | _ -> (
          let detail_mode =
            match detail with
            | Some "column" -> `Column
            | Some "none" -> `None
            | _ -> `Full
          in
          let columnsize = columnsize <> Some "0" in
          let delete_flag = delete_flag = Some "1" in
          let prefix_bad =
            match prefix with
            | None -> None
            | Some value ->
                let parts =
                  List.filter
                    (fun s -> s <> "")
                    (String.split_on_char ' ' value)
                in
                if
                  List.exists
                    (fun part ->
                      match int_of_string_opt part with
                      | Some len -> len < 1 || len > 64
                      | None -> true)
                    parts
                then
                  Some
                    ("prefix='" ^ value
                     ^ "' not rebuilt (prefix length \
                        outside 1..64)")
                else None
          in
          match prefix_bad with
          | Some detail -> skip detail
          | None -> (
              let shadow suffix =
                find_ti (ti.ti_name ^ suffix)
              in
              match
                ( shadow "_data", shadow "_idx",
                  shadow "_docsize", shadow "_config" )
              with
              | Some data_ti, Some idx_ti, docsize_ti,
                Some config_ti
                when (not data_ti.ti_virtual)
                     && (not idx_ti.ti_virtual)
                     && (not config_ti.ti_virtual)
                     && (not data_ti.ti_without_rowid)
                     && List.map lowercase
                          data_ti.ti_columns
                        = [ "id"; "block" ]
                     && List.map lowercase idx_ti.ti_columns
                        = [ "segid"; "term"; "pgno" ]
                     && List.map lowercase
                          config_ti.ti_columns
                        = [ "k"; "v" ]
                     && (match docsize_ti with
                         | Some docsize_ti ->
                             (* columnsize=0 creates no
                                _docsize; one present
                                anyway is an ordinary
                                user table, neither read
                                nor consumed *)
                             (not columnsize)
                             || ((not
                                   docsize_ti.ti_virtual)
                             && (not
                                   docsize_ti
                                     .ti_without_rowid)
                             && (let cols =
                                   List.map lowercase
                                     docsize_ti.ti_columns
                                 in
                                 cols = [ "id"; "sz" ]
                                 || cols
                                    = [ "id"; "sz";
                                        "origin" ]))
                         | None -> not columnsize)
                -> (
                  try
                    let blob_of = function
                      | Blob s | Text s -> s
                      | _ -> bad_corrupt "shadow cell is not a blob"
                    in
                    let varint_opt s pos =
                      try Some (varint s pos)
                      with Bad _ -> None
                    in
                    (* live documents: rowid -> per-column
                       token counts, origin segment *)
                    let docs = Hashtbl.create 64 in
                    (if not columnsize then ()
                     else
                       match docsize_ti with
                       | None ->
                           bad_corrupt "missing _docsize shadow"
                       | Some docsize_ti ->
                           List.iter
                             (fun (rowid, values) ->
                               let sz =
                                 match values with
                                 | _ :: sz :: _ -> blob_of sz
                                 | _ -> bad_corrupt "bad _docsize row"
                               in
                               let origin =
                                 match values with
                                 | _ :: _ :: Int origin :: _ ->
                                     Some origin
                                 | _ -> None
                               in
                               let counts = ref [] in
                               let pos = ref 0 in
                               for _ = 1 to n_columns do
                                 match varint_opt sz !pos with
                                 | Some (count, next) ->
                                     if
                                       count < 0L
                                       || count > 100000000L
                                     then
                                       bad_corrupt "bad _docsize count";
                                     counts :=
                                       Int64.to_int count
                                       :: !counts;
                                     pos := next
                                 | None -> bad_corrupt "bad _docsize blob"
                               done;
                               if
                                 !pos <> String.length sz
                               then
                                 bad_corrupt
                                   "trailing _docsize bytes";
                               Hashtbl.replace docs rowid
                                 (List.rev !counts, origin))
                             (scan_table_image img
                                docsize_ti));
                    (* segment leaves in order; the
                       averages row (id 1) is carried
                       verbatim for the export spec *)
                    let averages = ref None in
                    let leaves =
                      scan_table_image img data_ti
                      |> List.filter_map
                           (fun (id, values) ->
                             if id = 1L then
                               (match values with
                                | _ :: block :: _ ->
                                    averages :=
                                      Some (blob_of block)
                                | _ -> bad_corrupt "bad _data row");
                             let segid =
                               Int64.shift_right_logical id
                                 37
                             in
                             let pgno =
                               Int64.logand id
                                 0x1fffffffffL
                             in
                             if
                               segid = 0L
                               || segid >= 65536L
                               || pgno >= 0x1000000000L
                             then None
                             else
                               match values with
                               | _ :: block :: _ ->
                                   Some
                                     ( segid, pgno,
                                       blob_of block )
                               | _ ->
                                   bad_corrupt "bad _data row")
                      |> List.sort
                           (fun (a, b, _) (c, d, _) ->
                             match Int64.compare a c with
                             | 0 -> Int64.compare b d
                             | n -> n)
                    in
                    let segids =
                      List.sort_uniq Int64.compare
                        (List.map
                           (fun (segid, _, _) -> segid)
                           leaves)
                    in
                    let events = ref [] in
                    (* last term of the previous leaf of
                       the current segment, for a
                       split-doclist resume region *)
                    let last_term = ref None in
                    (* doclist byte chunks per term: a
                       doclist can split across leaves at
                       any byte boundary (even inside one
                       document entry), so chunks for one
                       term in one segment are concatenated
                       before parsing *)
                    let chunks = ref [] in
                    let add_chunk segid token bytes =
                      chunks :=
                        (segid, token, [ bytes ]) :: !chunks
                    in
                    let resume_chunk bytes =
                      match !chunks with
                      | (segid, token, parts) :: rest ->
                          chunks :=
                            ( segid, token,
                              bytes :: parts )
                            :: rest
                      | [] ->
                          bad_corrupt
                            "split doclist with no \
                             previous leaf"
                    in
                    (* doclist parser, over the
                       concatenated bytes of one term *)
                    let doclist segid token leaf =
                      let stop = String.length leaf in
                      let pos = ref 0 in
                      let rowid = ref 0L in
                      let read () =
                        match varint_opt leaf !pos with
                        | Some (v, next)
                          when next <= stop ->
                            pos := next;
                            v
                        | _ -> bad_corrupt "truncated doclist"
                      in
                      while !pos < stop do
                        rowid :=
                          Int64.add !rowid (read ());
                        if detail_mode = `None then begin
                          (* detail=none: a bare rowid
                             delta per document; a
                             following 0 varint (never a
                             valid next delta) marks a
                             'delete' command entry,
                             probed against sqlite
                             segment bytes phase 81 *)
                          let deleted =
                            !pos < stop
                            && (match
                                  varint_opt leaf !pos
                                with
                                | Some (0L, next)
                                  when next <= stop ->
                                    pos := next;
                                    true
                                | _ -> false)
                          in
                          match token with
                          | Some token ->
                              events :=
                                (if deleted then
                                   Cl_delete
                                     (segid, token,
                                      !rowid)
                                 else
                                   Cl_post
                                     (segid, token,
                                      !rowid, []))
                                :: !events
                          | None -> ()
                        end
                        else
                        let header = read () in
                        if Int64.logand header 1L = 1L
                        then begin
                          if token <> None then
                            events :=
                              Cl_delete
                                ( segid,
                                  Option.get token,
                                  !rowid )
                              :: !events
                        end
                        else begin
                          let byte_len =
                            Int64.to_int
                              (Int64.shift_right_logical
                                 header 1)
                          in
                          let pos_stop = !pos + byte_len in
                          if pos_stop > stop then
                            bad_corrupt "doclist overruns leaf";
                          let positions = ref [] in
                          let col = ref 0 in
                          let prev_pos = ref 0 in
                          while !pos < pos_stop do
                            let v = read () in
                            if detail_mode = `Column
                            then begin
                              (* detail=column: each
                                 varint is column + 2,
                                 columns ascending, once
                                 per column; position
                                 -1 marks presence only *)
                              let column =
                                Int64.to_int v - 2
                              in
                              if
                                column < 0
                                || column >= n_columns
                                || (match !positions with
                                    | (prev, _) :: _
                                      when column <= prev
                                      -> true
                                    | _ -> false)
                              then
                                bad_corrupt
                                  "bad detail=column \
                                   doclist column";
                              positions :=
                                (column, -1)
                                :: !positions
                            end
                            else if v = 1L then begin
                              (* absolute column index,
                                 not a delta (phase 79) *)
                              let column = read () in
                              col := Int64.to_int column;
                              if
                                !col < 0
                                || !col >= n_columns
                              then
                                bad_corrupt
                                  "doclist column out \
                                   of range";
                              prev_pos := 0
                            end
                            else if v >= 2L then begin
                              let p =
                                !prev_pos
                                + Int64.to_int v - 2
                              in
                              if p < 0 then
                                bad_corrupt "bad doclist position";
                              positions :=
                                (!col, p) :: !positions;
                              prev_pos := p
                            end
                            else
                              bad_corrupt "bad doclist position \
                                   varint"
                          done;
                          if !pos <> pos_stop then
                            bad_corrupt "doclist length mismatch";
                          (match token with
                           | Some token ->
                               events :=
                                 Cl_post
                                   ( segid, token, !rowid,
                                     List.rev !positions )
                                 :: !events
                           | None -> ())
                        end
                      done
                    in
                    List.iter
                      (fun (segid, _pgno, leaf) ->
                        let len = String.length leaf in
                        if len < 4 then bad_corrupt "short segment leaf";
                        let footer32 =
                          Int64.to_int (u32be leaf 0)
                        in
                        let footer, resume_at =
                          if footer32 >= 4 && footer32 <= len
                          then (footer32, None)
                          else
                            let footer = u16be leaf 2 in
                            if footer < 4 || footer > len
                            then bad_corrupt "bad segment leaf header";
                            let word0 = u16be leaf 0 in
                            ( footer,
                              if word0 = 0 then None
                              else if word0 >= 4 then
                                Some word0
                              else
                                bad_corrupt
                                  "bad segment leaf \
                                   header" )
                        in
                        (* footer entry offsets *)
                        let offsets = ref [] in
                        let pos = ref footer in
                        let prev = ref 0 in
                        while !pos < len do
                          match varint_opt leaf !pos with
                          | Some (delta, next) ->
                              prev :=
                                !prev + Int64.to_int delta;
                              if
                                !prev < 4
                                || !prev >= footer
                              then
                                bad_corrupt "bad leaf entry offset";
                              offsets := !prev :: !offsets;
                              pos := next
                          | None -> bad_corrupt "bad leaf footer"
                        done;
                        let offsets = List.rev !offsets in
                        let first_offset =
                          match offsets with
                          | first :: _ -> first
                          | [] -> footer
                        in
                        (* split-doclist resume: the
                           completion region completes
                           the previous leaf's last
                           doclist entry.  With a
                           restart offset, bytes
                           [4, resume_at) complete it
                           and a fresh doclist for the
                           same term (absolute rowid
                           first) runs [resume_at,
                           first_offset); without one,
                           a first entry past offset 4
                           (or no entry at all) means
                           the completion alone runs
                           [4, first_offset) -- one
                           huge entry still completing
                           across pure-completion
                           leaves, or the doclist
                           ending in the completion
                           before the next term's
                           entries. *)
                        (match resume_at with
                         | Some start
                           when start <= first_offset -> (
                             match !last_term with
                             | Some (last_segid, term)
                               when last_segid = segid ->
                                 resume_chunk
                                   (String.sub leaf 4
                                      (start - 4));
                                 add_chunk segid
                                   (if term.[0] = '0' then
                                      Some
                                        (String.sub term 1
                                           (String.length
                                              term
                                            - 1))
                                    else None)
                                   (String.sub leaf start
                                      (first_offset - start))
                             | _ ->
                                 bad_corrupt
                                   "split doclist with no \
                                    previous leaf")
                         | Some _ ->
                             bad_corrupt "bad split-doclist leaf"
                         | None ->
                             if first_offset > 4 then
                               match !last_term with
                               | Some (last_segid, _)
                                 when last_segid = segid ->
                                   resume_chunk
                                     (String.sub leaf 4
                                        (first_offset - 4))
                               | _ ->
                                   bad_corrupt
                                     "split doclist with \
                                      no previous leaf"
                             else if offsets = [] then
                               bad_corrupt "empty segment leaf");
                        (* entries *)
                        let prev_term = ref None in
                        let spans =
                          let rec go = function
                            | [] -> []
                            | [ last ] ->
                                [ (last, footer) ]
                            | a :: (b :: _ as rest) ->
                                (a, b) :: go rest
                          in
                          go offsets
                        in
                        List.iter
                          (fun (start, stop) ->
                            let pos = ref start in
                            let read () =
                              match varint_opt leaf !pos with
                              | Some (v, next)
                                when next <= stop ->
                                  pos := next;
                                  v
                              | _ -> bad_corrupt "truncated leaf entry"
                            in
                            let term =
                              match !prev_term with
                              | None ->
                                  let term_len =
                                    Int64.to_int (read ())
                                  in
                                  if
                                    term_len < 1
                                    || !pos + term_len > stop
                                  then
                                    bad_corrupt "bad leaf term";
                                  let term =
                                    String.sub leaf !pos
                                      term_len
                                  in
                                  pos := !pos + term_len;
                                  term
                              | Some prev ->
                                  let common =
                                    Int64.to_int (read ())
                                  in
                                  let suffix_len =
                                    Int64.to_int (read ())
                                  in
                                  if
                                    common < 0
                                    || common
                                       > String.length prev
                                    || suffix_len < 0
                                    || !pos + suffix_len
                                       > stop
                                  then
                                    bad_corrupt "bad leaf term";
                                  let term =
                                    String.sub prev 0 common
                                    ^ String.sub leaf !pos
                                        suffix_len
                                  in
                                  pos := !pos + suffix_len;
                                  term
                            in
                            prev_term := Some term;
                            if term = "" then
                              bad_corrupt "empty leaf term";
                            let lead = term.[0] in
                            if lead = '0' then begin
                              let token =
                                String.sub term 1
                                  (String.length term - 1)
                              in
                              if
                                token = ""
                                || String.contains token ' '
                                || String.contains token
                                     '\000'
                              then
                                bad_corrupt
                                  "indexed term has no \
                                   pseudo-text form";
                              add_chunk segid (Some token)
                                (String.sub leaf !pos
                                   (stop - !pos))
                            end
                            else if lead > '0' then
                              (* prefix index: parse and
                                 discard *)
                              add_chunk segid None
                                (String.sub leaf !pos
                                   (stop - !pos))
                            else bad_corrupt "bad leaf term lead byte")
                          spans;
                        (match !prev_term with
                         | Some term ->
                             last_term :=
                               Some (segid, term)
                         | None -> ()))
                      leaves;
                    List.iter
                      (fun (segid, token, parts) ->
                        doclist segid token
                          (String.concat ""
                             (List.rev parts)))
                      (List.rev !chunks);
                    (* assemble live documents and
                       validate against _docsize *)
                    let events = List.rev !events in
                    let events_by_doc = Hashtbl.create 64 in
                    List.iter
                      (fun event ->
                        let doc =
                          match event with
                          | Cl_post (_, _, d, _) -> d
                          | Cl_delete (_, _, d) -> d
                        in
                        let existing =
                          Option.value
                            (Hashtbl.find_opt events_by_doc
                               doc)
                            ~default:[]
                        in
                        Hashtbl.replace events_by_doc doc
                          (event :: existing))
                      events;
                    (* postings of one document after
                       applying its events in order
                       (origin-filtered for
                       contentless_delete) *)
                    let postings_of rowid origin =
                      let origin_only =
                        match origin with
                        | Some segid
                          when List.mem segid segids ->
                            Some segid
                        | _ -> None
                      in
                      let postings = Hashtbl.create 16 in
                      List.iter
                        (fun event ->
                          let segid, token, doc =
                            match event with
                            | Cl_post (s, t, d, _) ->
                                (s, t, d)
                            | Cl_delete (s, t, d) ->
                                (s, t, d)
                          in
                          if
                            doc = rowid
                            && (origin_only = None
                                || origin_only = Some segid)
                          then
                            match event with
                            | Cl_post (_, _, _, positions) ->
                                let existing =
                                  Option.value
                                    (Hashtbl.find_opt
                                       postings token)
                                    ~default:[]
                                in
                                Hashtbl.replace postings
                                  token
                                  (existing @ positions)
                            | Cl_delete _ ->
                                Hashtbl.remove postings
                                  token)
                        (Option.value
                           (Hashtbl.find_opt events_by_doc
                              rowid)
                           ~default:[]
                        |> List.rev);
                      postings
                    in
                    (* pad [tokens] with repeats of
                       themselves (cycling) to [count];
                       the caller validated
                       0 < List.length tokens <= count *)
                    let pad_to count tokens =
                      let arr = Array.of_list tokens in
                      List.init count (fun i ->
                          if i < Array.length arr then
                            arr.(i)
                          else
                            arr.((i - Array.length arr)
                                 mod Array.length arr))
                    in
                    let cell_of tokens =
                      match tokens with
                      | [] -> Null
                      | _ ->
                          Text
                            (String.concat " " tokens)
                    in
                    let row_of rowid counts_opt postings =
                      let mismatch col =
                        bad_corrupt
                          (Printf.sprintf
                             "recovered terms for \
                              rowid %Ld column %d do \
                              not match _docsize \
                              (update/delete residue \
                              not yet merged)"
                             rowid col)
                      in
                      match detail_mode with
                      | `Full ->
                          let per_column =
                            Array.make n_columns []
                          in
                          Hashtbl.iter
                            (fun token positions ->
                              List.iter
                                (fun (col, pos) ->
                                  per_column.(col) <-
                                    (pos, token)
                                    :: per_column.(col))
                                positions)
                            postings;
                          List.mapi
                            (fun col (_, unindexed) ->
                              let here =
                                List.sort compare
                                  per_column.(col)
                              in
                              let count =
                                match counts_opt with
                                | Some counts ->
                                    List.nth counts col
                                | None -> List.length here
                              in
                              if
                                unindexed
                                && (count <> 0
                                    || here <> [])
                              then
                                bad_corrupt
                                  "UNINDEXED column has \
                                   a docsize";
                              if
                                List.length here <> count
                                || List.mapi
                                     (fun i (pos, _) ->
                                       pos = i)
                                     here
                                   |> List.exists
                                        (fun ok -> not ok)
                              then mismatch col;
                              cell_of (List.map snd here))
                            decl_columns
                      | `Column ->
                          let per_column =
                            Array.make n_columns []
                          in
                          Hashtbl.iter
                            (fun token positions ->
                              List.iter
                                (fun (col, _) ->
                                  per_column.(col) <-
                                    token
                                    :: per_column.(col))
                                positions)
                            postings;
                          List.mapi
                            (fun col (_, unindexed) ->
                              let distinct =
                                List.sort_uniq
                                  String.compare
                                  per_column.(col)
                              in
                              match counts_opt with
                              | None ->
                                  if unindexed
                                     && distinct <> []
                                  then
                                    bad_corrupt
                                      "UNINDEXED column \
                                       has postings";
                                  cell_of distinct
                              | Some counts ->
                                  let count =
                                    List.nth counts col
                                  in
                                  if unindexed && count <> 0
                                  then
                                    bad_corrupt
                                      "UNINDEXED column \
                                       has a docsize";
                                  if
                                    List.length distinct
                                    > count
                                    || (count > 0
                                        && distinct = [])
                                  then mismatch col;
                                  if count = 0 then Null
                                  else
                                    cell_of
                                      (pad_to count
                                         distinct))
                            decl_columns
                      | `None ->
                          let distinct =
                            Hashtbl.fold
                              (fun token _ acc ->
                                token :: acc)
                              postings []
                            |> List.sort_uniq
                                 String.compare
                          in
                          (match counts_opt with
                           | None ->
                               (* no column attribution
                                  is stored; the terms
                                  land in the first
                                  indexed column *)
                               let placed = ref false in
                               List.map
                                 (fun (_, unindexed) ->
                                   if
                                     (not unindexed)
                                     && not !placed
                                   then begin
                                     placed := true;
                                     cell_of distinct
                                   end
                                   else Null)
                                 decl_columns
                               |> fun row ->
                               if
                                 distinct <> []
                                 && not !placed
                               then
                                 bad_corrupt
                                   "postings with no \
                                    indexed column";
                               row
                           | Some counts ->
                               let total =
                                 List.fold_left ( + ) 0
                                   counts
                               in
                               if
                                 List.length distinct
                                 > total
                                 || (total > 0
                                     && distinct = [])
                               then mismatch 0;
                               List.iteri
                                 (fun col count ->
                                   let _, unindexed =
                                     List.nth
                                       decl_columns col
                                   in
                                   if
                                     unindexed
                                     && count <> 0
                                   then
                                     bad_corrupt
                                       "UNINDEXED \
                                        column has a \
                                        docsize")
                                 counts;
                               (* assign distinct terms
                                  to indexed columns up
                                  to their counts, then
                                  pad each column to its
                                  count; a column with a
                                  count but no assigned
                                  term pads with the
                                  first distinct term
                                  (invisible under
                                  detail=none) *)
                               let remaining =
                                 ref distinct
                               in
                               List.mapi
                                 (fun col
                                      (_, unindexed) ->
                                   let count =
                                     List.nth counts col
                                   in
                                   if count = 0 then Null
                                   else if unindexed then
                                     mismatch col
                                   else begin
                                     let rec take n acc =
                                       if n = 0 then
                                         List.rev acc
                                       else
                                         match !remaining
                                         with
                                         | [] ->
                                             List.rev acc
                                         | t :: rest ->
                                             remaining :=
                                               rest;
                                             take (n - 1)
                                               (t :: acc)
                                     in
                                     let assigned =
                                       take count []
                                     in
                                     let seed =
                                       match assigned with
                                       | [] ->
                                           [ List.hd
                                               distinct ]
                                       | _ -> assigned
                                     in
                                     cell_of
                                       (pad_to count seed)
                                   end)
                                 decl_columns)
                    in
                    let rows =
                      if columnsize then
                        Hashtbl.fold
                          (fun rowid (counts, origin)
                               acc ->
                            (rowid, counts, origin)
                            :: acc)
                          docs []
                        |> List.sort
                             (fun (a, _, _) (b, _, _) ->
                               Int64.compare a b)
                        |> List.map
                             (fun (rowid, counts, origin) ->
                               row_of rowid (Some counts)
                                 (postings_of rowid
                                    origin))
                      else
                        (* no _docsize: live documents
                           are those with postings left
                           after delete events; a
                           tokenless document leaves no
                           trace and does not rebuild *)
                        Hashtbl.fold
                          (fun rowid _ acc ->
                            rowid :: acc)
                          events_by_doc []
                        |> List.sort Int64.compare
                        |> List.filter_map (fun rowid ->
                               let postings =
                                 postings_of rowid None
                               in
                               if
                                 Hashtbl.length postings
                                 = 0
                               then None
                               else
                                 Some
                                   (row_of rowid None
                                      postings))
                    in
                    let averages =
                      match !averages with
                      | Some blob ->
                          if blob <> "" then begin
                            let pos = ref 0 in
                            for _ = 0 to n_columns do
                              match varint_opt blob !pos with
                              | Some (v, next) when v >= 0L ->
                                  pos := next
                              | _ ->
                                  bad_corrupt "bad averages blob"
                            done;
                            if !pos <> String.length blob
                            then bad_corrupt "bad averages blob"
                          end;
                          blob
                      | None -> bad_corrupt "no averages row in _data"
                    in
                    Ok
                      ( delete_flag, rows, averages,
                        if columnsize then
                          external_shadow_suffixes
                        else
                          [ "_data"; "_idx"; "_config" ] )
                  with Bad { Duck_db.message = msg; _ } ->
                    skip
                      ("index not rebuilt (" ^ msg ^ ")"))
              | _ ->
                  skip
                    "shadow tables missing or misshapen, \
                     not rebuilt")))

(* Plan per virtual table, keyed by lowercased name:
   rebuild or skip with this reason; plus the set of
   shadow table names (lowercased) the rebuilds
   consume.  [import_to_duck] additionally scans the
   external content table row by row (coerced
   content_rowid keys, phase 80) and can demote a
   plan there when the content table is unreadable;
   contentless plans are already validation-gated
   here (phase 67), so the derivation mirrors the
   import exactly. *)
let plan_virtual_tables img entries tis =
  let view_names =
    List.filter_map
      (fun e ->
        if e.se_type = "view" then
          Some (lowercase e.se_name)
        else None)
      entries
  in
  let find_ti name =
    List.find_opt
      (fun ti -> lowercase ti.ti_name = lowercase name)
      tis
  in
  let plans = Hashtbl.create 8 in
  let consumed = Hashtbl.create 16 in
  let claim ti suffixes rebuild =
    let shadows =
      List.filter
        (fun other ->
          (not other.ti_virtual)
          && List.exists
               (fun suffix ->
                 lowercase other.ti_name
                 = lowercase (ti.ti_name ^ suffix))
               suffixes)
        tis
    in
    if
      List.exists
        (fun other ->
          Hashtbl.mem consumed (lowercase other.ti_name))
        shadows
    then
      Error
        ("virtual table (module "
         ^ Option.value ti.ti_virtual_module
             ~default:"unknown"
         ^ "): shadow tables already consumed by \
            another rebuilt table; shadow tables \
            imported as ordinary tables")
    else begin
      List.iter
        (fun other ->
          Hashtbl.replace consumed
            (lowercase other.ti_name) ())
        shadows;
      Ok rebuild
    end
  in
  let external_plan ti decl_columns options ext_name =
    let columns = List.map fst decl_columns in
    let skip detail =
      Error
        ("virtual table (module fts5): external \
          content (content='"
         ^ ext_name ^ "') " ^ detail
         ^ "; shadow tables imported as ordinary tables")
    in
    if lowercase ext_name = lowercase ti.ti_name then
      skip "names the virtual table itself, not rebuilt"
    else if
      List.exists
        (fun suffix ->
          lowercase ext_name
          = lowercase (ti.ti_name ^ suffix))
        contentful_shadow_suffixes
    then
      skip "names its own shadow table, not rebuilt"
    else if
      String.length ext_name >= 7
      && lowercase (String.sub ext_name 0 7) = "sqlite_"
    then
      skip
        "names a sqlite internal table, not rebuilt"
    else
      match find_ti ext_name with
      | None ->
          if List.mem (lowercase ext_name) view_names
          then
            skip "content is a view, not rebuilt"
          else
            skip "content table not found, not rebuilt"
      | Some content_ti ->
          if content_ti.ti_virtual then
            skip
              "content is a virtual table, not rebuilt"
          else
            let col_index name =
              let rec go i = function
                | [] -> None
                | c :: rest ->
                    if lowercase c = lowercase name then
                      Some i
                    else go (i + 1) rest
              in
              go 0 content_ti.ti_columns
            in
            let generated name =
              List.exists
                (fun g -> lowercase g = lowercase name)
                content_ti.ti_virtual_generated
            in
            (match
               List.find_opt
                 (fun c -> col_index c = None)
                 columns
             with
             | Some missing ->
                 skip
                   ("declared column " ^ missing
                    ^ " not in content table, not \
                       rebuilt")
             | None ->
                 if List.exists generated columns then
                   skip
                     "declared column is VIRTUAL \
                      generated in content table, not \
                      rebuilt"
                 else
                   let indices =
                     List.map
                       (fun c ->
                         Option.get (col_index c))
                       columns
                   in
                   (match
                      List.assoc_opt "content_rowid"
                        options
                    with
                    | None ->
                        if
                          content_ti.ti_without_rowid
                        then
                          skip
                            "content table is WITHOUT \
                             ROWID and no \
                             content_rowid given, not \
                             rebuilt"
                        else
                          claim ti
                            external_shadow_suffixes
                            (Fts_external
                               ( decl_columns, options,
                                 content_ti, indices,
                                 None ))
                    | Some rowid_col ->
                        if generated rowid_col then
                          skip
                            "content_rowid column is \
                             VIRTUAL generated in \
                             content table, not \
                             rebuilt"
                        else
                          (match col_index rowid_col with
                           | Some i ->
                               claim ti
                                 external_shadow_suffixes
                                 (Fts_external
                                    ( decl_columns,
                                      options, content_ti,
                                      indices, Some i ))
                           | None ->
                               if
                                 lowercase rowid_col
                                 = "rowid"
                                 && not
                                      content_ti
                                        .ti_without_rowid
                               then
                                 claim ti
                                   external_shadow_suffixes
                                   (Fts_external
                                      ( decl_columns,
                                        options,
                                        content_ti,
                                        indices, None ))
                               else
                                 skip
                                   ("content_rowid \
                                     column "
                                    ^ rowid_col
                                    ^ " not in content \
                                       table, not \
                                       rebuilt"))))
  in
  List.iter
    (fun ti ->
      if ti.ti_virtual then begin
        let module_name =
          Option.value ti.ti_virtual_module
            ~default:"unknown"
        in
        let plan =
          if
            lowercase module_name = "rtree"
            || lowercase module_name = "rtree_i32"
          then
            match
              parse_rtree_decl
                ~i32:(lowercase module_name = "rtree_i32")
                ti.ti_sql
            with
            | Error detail ->
                Error
                  ("virtual table (module " ^ module_name
                   ^ "): unparseable declaration ("
                   ^ detail
                   ^ "); shadow tables imported as \
                      ordinary tables")
            | Ok decl -> (
                match
                  reconstruct_rtree img ti decl find_ti
                with
                | Ok rows ->
                    claim ti rtree_shadow_suffixes
                      (Rtree_rebuild (decl, rows))
                | Error reason -> Error reason)
          else if lowercase module_name = "geopoly" then
            match parse_geopoly_decl ti.ti_sql with
            | Error detail ->
                Error
                  ("virtual table (module " ^ module_name
                   ^ "): unparseable declaration ("
                   ^ detail
                   ^ "); shadow tables imported as \
                      ordinary tables")
            | Ok decl -> (
                match
                  reconstruct_geopoly img ti decl find_ti
                with
                | Ok rows ->
                    claim ti rtree_shadow_suffixes
                      (Geopoly_rebuild (decl, rows))
                | Error reason -> Error reason)
          else if lowercase module_name <> "fts5" then
            Error
              ("virtual table (module " ^ module_name
               ^ ")")
          else
            match parse_fts5_decl ti.ti_sql with
            | Error detail ->
                Error
                  ("virtual table (module fts5): \
                    unparseable declaration (" ^ detail
                   ^ "); shadow tables imported as \
                      ordinary tables")
            | Ok (columns, options) -> (
                match
                  List.assoc_opt "content" options
                with
                | Some "" -> (
                    match
                      reconstruct_contentless img ti
                        columns options find_ti
                    with
                    | Ok
                        ( delete_flag, rows, averages,
                          suffixes ) ->
                        claim ti suffixes
                          (Fts_contentless
                             ( columns, options,
                               delete_flag, rows,
                               averages ))
                    | Error reason -> Error reason)
                | Some ext_name ->
                    external_plan ti columns options
                      ext_name
                | None -> (
                    let content_name =
                      ti.ti_name ^ "_content"
                    in
                    match find_ti content_name with
                    | None ->
                        Error
                          ("virtual table (module \
                            fts5): no " ^ content_name
                           ^ " shadow table (not \
                              contentful); shadow \
                              tables imported as \
                              ordinary tables")
                    | Some content_ti ->
                        let expected =
                          "id"
                          :: List.mapi
                               (fun i _ ->
                                 "c" ^ string_of_int i)
                               columns
                        in
                        let actual =
                          List.map lowercase
                            content_ti.ti_columns
                        in
                        if
                          content_ti.ti_virtual
                          || content_ti.ti_without_rowid
                          || actual <> expected
                          || (match
                                content_ti
                                  .ti_rowid_alias
                              with
                              | Some alias ->
                                  lowercase alias <> "id"
                              | None -> true)
                        then
                          Error
                            ("virtual table (module \
                              fts5): " ^ content_name
                             ^ " shape does not match "
                             ^ string_of_int
                                 (List.length columns)
                             ^ " declared columns; \
                                shadow tables imported \
                                as ordinary tables")
                        else
                          claim ti
                            contentful_shadow_suffixes
                            (Fts_contentful
                               (columns, options, content_ti))))
        in
        Hashtbl.replace plans (lowercase ti.ti_name) plan
      end)
    tis;
  (plans, consumed)

let import_to_duck_classified path =
  with_image_classified path (fun img ->
      let entries = schema_of_image img in
      let tis =
        entries
        |> List.filter (fun e -> e.se_type = "table")
        |> List.map table_info_of_entry
      in
      let plans, consumed =
        plan_virtual_tables img entries tis
      in
      (* Phase 65 row-level validation of external
         plans, phase 80 coercion: the stored
         content_rowid value coerces to the index rowid
         as sqlite's rebuild coerces it (NULL/text/blob
         by integer-prefix parse, float truncated and
         clamped; fts_rowid_of_value), so every content
         row has a logical-row key.  Logical rows are
         cached in coerced content_rowid order, stable
         for duplicate keys (sqlite keeps duplicate-key
         rows; the derived export spec and duck MATCH
         refuse duplicates by name, as the index
         documents then share a rowid).  A content
         table this reader cannot scan demotes to a
         named skip (shadows back to ordinary import);
         its own ordinary import then skips by name
         too. *)
      let external_rows = Hashtbl.create 8 in
      List.iter
        (fun ti ->
          if ti.ti_virtual then
            match
              Hashtbl.find_opt plans
                (lowercase ti.ti_name)
            with
            | Some
                (Ok
                   (Fts_external
                      ( _columns, _options, content_ti,
                        indices, rowid_index ))) ->
                let demote detail =
                  List.iter
                    (fun other ->
                      if
                        List.exists
                          (fun suffix ->
                            lowercase other.ti_name
                            = lowercase
                                (ti.ti_name ^ suffix))
                          external_shadow_suffixes
                      then
                        Hashtbl.remove consumed
                          (lowercase other.ti_name))
                    tis;
                  Hashtbl.replace plans
                    (lowercase ti.ti_name)
                    (Error
                       ("virtual table (module fts5): \
                         external content (content='"
                        ^ content_ti.ti_name ^ "') "
                        ^ detail
                        ^ "; shadow tables imported \
                           as ordinary tables"))
                in
                (try
                   let rows =
                     scan_table_image img content_ti
                   in
                   let keyed =
                     List.map
                       (fun (rowid, values) ->
                         let key =
                           match rowid_index with
                           | None -> rowid
                           | Some i ->
                               fts_rowid_of_value
                                 (Option.value
                                    (List.nth_opt values i)
                                    ~default:Null)
                         in
                         ( key,
                           List.map
                             (fun i ->
                               Option.value
                                 (List.nth_opt values i)
                                 ~default:Null)
                             indices ))
                       rows
                   in
                   Hashtbl.replace external_rows
                     (lowercase ti.ti_name)
                     (keyed
                      |> List.stable_sort
                           (fun (a, _) (b, _) ->
                             Int64.compare a b)
                      |> List.map snd)
                 with Bad { Duck_db.message = msg; _ } ->
                   demote
                     ("content table not readable ("
                      ^ msg ^ "), not rebuilt"))
            | _ -> ())
        tis;
      let db = Duck_db.open_db () in
      let imported = ref [] in
      let skipped = ref [] in
      let float_cells = ref 0 in
      let shadow_tables = ref [] in
      let count_floats rows =
        List.iter
          (fun values ->
            List.iter
              (function
                | Float _ -> incr float_cells
                | _ -> ())
              values)
          rows
      in
      let create_and_import name columns duck_rows n_rows =
        (match
           Duck_db.create_table_classified db name columns
         with
         | Ok () -> ()
         | Error e -> bad_classified e);
        (match Duck_db.import_rows db name duck_rows with
         | Ok () -> ()
         | Error msg -> bad msg);
        imported := (name, n_rows) :: !imported
      in
      List.iter
        (fun ti ->
          if
            String.length ti.ti_name >= 7
            && String.sub ti.ti_name 0 7 = "sqlite_"
          then
            skipped :=
              (ti.ti_name, "sqlite internal table")
              :: !skipped
          else if Hashtbl.mem consumed (lowercase ti.ti_name)
          then
            shadow_tables := ti.ti_name :: !shadow_tables
          else if ti.ti_virtual then
            match
              Hashtbl.find_opt plans (lowercase ti.ti_name)
            with
            | Some (Error reason) ->
                skipped := (ti.ti_name, reason) :: !skipped
            | Some (Ok rebuild) ->
                let columns, logical =
                  match rebuild with
                  | Fts_contentful
                      (decl_columns, _options, content_ti)
                    ->
                      let rows =
                        scan_table_image img content_ti
                      in
                      ( List.map fst decl_columns,
                        List.map
                          (fun (_, values) ->
                            match values with
                            | _id :: rest -> rest
                            | [] -> [])
                          rows )
                  | Fts_external (decl_columns, _, _, _, _)
                    ->
                      ( List.map fst decl_columns,
                        Option.value
                          (Hashtbl.find_opt external_rows
                             (lowercase ti.ti_name))
                          ~default:[] )
                  | Fts_contentless
                      (decl_columns, _, _, rows, _) ->
                      (List.map fst decl_columns, rows)
                  | Rtree_rebuild (decl, rows) ->
                      (rtree_columns decl, rows)
                  | Geopoly_rebuild (decl, rows) ->
                      (geopoly_columns decl, rows)
                in
                count_floats logical;
                create_and_import ti.ti_name columns
                  (List.map
                     (List.map duck_cell_of_value)
                     logical)
                  (List.length logical)
            | None ->
                skipped :=
                  ( ti.ti_name,
                    "virtual table (module "
                    ^ Option.value ti.ti_virtual_module
                        ~default:"unknown"
                    ^ ")" )
                  :: !skipped
          else begin
            (* a WITHOUT ROWID table whose key order
               cannot be determined is skipped with the
               reason, like other unsupported tables;
               rowid-table corruption still fails the
               import whole *)
            let rows_opt =
              if ti.ti_without_rowid then
                try Some (scan_table_image img ti)
                with Bad { Duck_db.message = msg; _ } ->
                  skipped := (ti.ti_name, msg) :: !skipped;
                  None
              else Some (scan_table_image img ti)
            in
            match rows_opt with
            | None -> ()
            | Some rows ->
                (* FLOAT cells land as "%.17g" Text
                   (phase 53), counted in the report *)
                count_floats (List.map snd rows);
                create_and_import ti.ti_name ti.ti_columns
                  (List.map
                     (fun (_, values) ->
                       List.map duck_cell_of_value values)
                     rows)
                  (List.length rows)
          end)
        tis;
      ( db,
        { ir_imported = List.rev !imported;
          ir_skipped = List.rev !skipped;
          ir_float_cells = !float_cells;
          ir_shadow_tables = List.rev !shadow_tables } ))

(* ---- SQL dump export (duck -> sqlite) ---- *)

let import_to_duck path =
  Result.map_error Duck_db.classified_error_to_string
    (import_to_duck_classified path)

let quote_ident name =
  "\""
  ^ String.concat "\"\""
      (String.split_on_char '"' name)
  ^ "\""

let hex_of_string s =
  let buf = Buffer.create (2 * String.length s) in
  String.iter
    (fun c ->
      Buffer.add_string buf
        (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let valid_utf8 s =
  let n = String.length s in
  let rec go i =
    if i >= n then true
    else
      let c = Char.code s.[i] in
      if c < 0x80 then go (i + 1)
      else if c >= 0xc2 && c <= 0xdf then
        i + 1 < n
        && Char.code s.[i + 1] land 0xc0 = 0x80
        && go (i + 2)
      else if c >= 0xe0 && c <= 0xef then
        i + 2 < n
        && Char.code s.[i + 1] land 0xc0 = 0x80
        && Char.code s.[i + 2] land 0xc0 = 0x80
        && go (i + 3)
      else if c >= 0xf0 && c <= 0xf4 then
        i + 3 < n
        && Char.code s.[i + 1] land 0xc0 = 0x80
        && Char.code s.[i + 2] land 0xc0 = 0x80
        && Char.code s.[i + 3] land 0xc0 = 0x80
        && go (i + 4)
      else false
  in
  go 0

(* Dump every duck table as CREATE TABLE (untyped
   columns: duck cells carry their own type) + INSERTs.
   Text bytes go as CAST(x'<hex>' AS TEXT) when valid
   UTF-8, else as a blob literal x'<hex>' (duck Text is
   bytes; invalid UTF-8 cannot be sqlite TEXT, bytes
   are preserved and typeof becomes blob -- documented
   bound).  sqlite loads the dump with .read /
   executescript.  Declared duck indexes are not dumped
   (sqlite side recreates its own). *)
let dump_sql db =
  let buf = Buffer.create 4096 in
  Buffer.add_string buf
    "-- duck-db SQL dump (phase 30 interop export)\n\
     BEGIN TRANSACTION;\n";
  List.iter
    (fun name ->
      let columns =
        Option.value (Duck_db.table_columns db name)
          ~default:[]
      in
      Buffer.add_string buf
        (Printf.sprintf "CREATE TABLE %s (%s);\n"
           (quote_ident name)
           (String.concat ", "
              (List.map quote_ident columns)));
      match Duck_db.select_all db name with
      | Error msg ->
          Buffer.add_string buf
            (Printf.sprintf "-- dump error %s: %s\n" name msg)
      | Ok rows ->
          List.iter
            (fun row ->
              let literals =
                List.map
                  (function
                    | Duck_db.Null -> "NULL"
                    | Duck_db.Int i -> Int64.to_string i
                    | Duck_db.Text s ->
                        if valid_utf8 s then
                          Printf.sprintf "CAST(x'%s' AS TEXT)"
                            (hex_of_string s)
                        else
                          Printf.sprintf "x'%s'"
                            (hex_of_string s))
                  row
              in
              Buffer.add_string buf
                (Printf.sprintf "INSERT INTO %s VALUES (%s);\n"
                   (quote_ident name)
                   (String.concat ", " literals)))
            rows)
    (Duck_db.table_names db);
  Buffer.add_string buf "COMMIT;\n";
  Buffer.contents buf

(* ---- native sqlite file writer (duck -> sqlite file,
   phase 54; declared types + indexes phase 55) ----

   [write_sqlite_file] writes a real SQLite database file
   directly (no sqlite3 CLI subprocess, no bindings), the
   reverse direction of the reader above: every duck
   table becomes an ordinary rowid table with untyped
   columns (same CREATE TABLE shape as [dump_sql]),
   rowids assigned 1..n in [select_all] order, page size
   4096, UTF-8, legacy journal mode, no freelist, no
   WAL.  Table btrees are built bottom-up: leaf pages
   (0x0d) packed greedily, interior pages (0x05) above
   them with divider key = largest rowid of the left
   child, overflow pages for payloads past the table-leaf
   local limit (the same formula the reader applies).
   The schema btree is rooted at page 1, under the
   100-byte database header.

   Cells: Null/Int map to their serial types (smallest
   integer width, 0/1 as serial 8/9); Text that is valid
   UTF-8 is TEXT, Text that is not is BLOB bytes (duck
   Text is bytes; same bound as [dump_sql], counted in
   [wr_blob_cells]).  There is no float cell to write:
   a phase-53 "%.17g" float rendering stays TEXT.

   Phase 55: [write_sqlite_file_with_options] additionally
   takes per-column declared types and index declarations
   (single- or multi-column, ordinary or unique).
   Declared types land in the CREATE TABLE text and --
   this is the honest catch -- sqlite column affinity is
   applied to cells on write exactly as sqlite itself
   would store them: an INTEGER/NUMERIC column turns the
   text '123' into integer 123 and '1.5' into real 1.5
   (serial type 7; 'abc' stays TEXT), a TEXT column turns
   integer 123 into text '123', a REAL column turns
   integers and numeric text into REAL.  Converted cells
   are counted in [wr_affinity_conversions]; a duck ->
   sqlite -> duck round trip is cell-for-cell equal only
   where no affinity conversion fired (no declared types,
   or values already of the column's storage class).
   Indexes are real index btrees (leaf 0x0a / interior
   0x02, record = indexed values in declaration order
   plus rowid, sorted by the sqlite record comparison:
   NULL < numeric (int/real by value) < TEXT (BINARY
   byte order) < BLOB, rowid tiebreak; index overflow
   uses the index local-payload formula).  The values in
   index records are the post-affinity values, as sqlite
   stores them.  A unique index refuses duplicate key
   tuples by name (NULL components never conflict, as in
   sqlite).  With no options the output is byte-for-byte
   the phase-54 writer's.

   Phase 56: [wo_without_rowid] names tables to write as
   WITHOUT ROWID (the reader has read them since phase
   52): the option gives the primary-key columns in key
   order, the table becomes an index btree whose record
   is the key columns first (key order), then the other
   columns in table order, sorted by the sqlite record
   comparison on the key tuple -- the same layout the
   reader's [scan_table_image] aligns back.  The CREATE
   TABLE text carries a table-level PRIMARY KEY (...)
   clause and the WITHOUT ROWID tail; no autoindex
   schema row exists for such a key, as in sqlite.
   Primary-key columns are implicitly NOT NULL in a
   WITHOUT ROWID table and the key is unique, both
   checked on the post-affinity stored values (an
   INTEGER key holding text '007' and integer 7 is a
   duplicate, as sqlite stores both as 7): a NULL key
   component or a duplicate key refuses the export by
   duplicate key refuses the export by
   table name.  Key order is ASC BINARY unless
   [wo_without_rowid_order] declares DESC / COLLATE
   parts (phase 59).  A secondary index on a WITHOUT ROWID
   table carries, after the indexed columns, the
   primary-key columns not already among them (in key
   order) instead of a rowid, exactly as sqlite stores
   it; uniqueness still judges the indexed columns
   alone.

   Phase 57: [wo_constraints] adds rowid-table
   constraints -- PRIMARY KEY, NOT NULL, DEFAULT,
   CHECK, FOREIGN KEY -- produced in the CREATE TABLE
   text and validated against the snapshot rows before
   any file is created, with sqlite's own semantics:
   a single INTEGER primary key aliases the rowid
   (record slot NULL, NULL values auto-assign
   max(rowid)+1 in row order, non-integer values are a
   datatype mismatch, duplicates refuse; no autoindex);
   any other rowid primary key gets a real
   sqlite_autoindex_<table>_1 btree (schema sql NULL,
   record = key columns + rowid) and -- sqlite's
   historical quirk -- NULL key components are allowed
   and never conflict unless the columns are also
   declared NOT NULL.  CHECK takes a bounded expression
   AST (columns, literals, NOT/AND/OR, comparisons
   with sqlite affinity rules, IS [NOT] NULL, BETWEEN,
   IN, LIKE, arithmetic, abs/length/lower/upper/
   typeof/coalesce/ifnull/nullif) rendered fully
   parenthesized and evaluated per row under sqlite
   three-valued logic (only a false result refuses;
   NULL passes).  DEFAULT takes literal forms only
   (NULL/integer/real/text/blob/TRUE/FALSE/
   CURRENT_TIME/DATE/TIMESTAMP); it shapes future
   inserts, existing rows are complete, so it never
   rewrites a snapshot value.  FOREIGN KEY (ON
   DELETE/UPDATE actions; MATCH and DEFERRABLE since
   phase 62, below) is checked like
   foreign_key_check: under MATCH SIMPLE a NULL
   component passes, otherwise the tuple -- after the
   parent column's affinity is applied to the child
   values, as sqlite compares -- must exist in the
   parent key, which must be the parent primary key
   or a declared unique index (an omitted reference
   column list means the parent primary key).

   Phase 58: AUTOINCREMENT and partial indexes, the
   constraint long tail.  [wtc_autoincrement] is allowed
   only on the single INTEGER PRIMARY KEY rowid alias
   (sqlite's rule: not on a WITHOUT ROWID table, not on
   a composite or non-INTEGER key); the column definition
   renders PRIMARY KEY AUTOINCREMENT and one shared
   sqlite_sequence table is produced (schema row plus
   btree, columns name/seq, sql exactly as sqlite writes
   it) with one row per non-empty AUTOINCREMENT table,
   seq = max(0, largest alias rowid in the snapshot) --
   the state sqlite itself reaches after inserting those
   rows; an empty table has no sqlite_sequence row, as in
   sqlite, so its first insert takes rowid 1.  Deleted-row
   history is not in a snapshot and cannot raise seq.
   Phase 59: DESC / COLLATE key order.  [wi_order] on a
   write_index, [wtc_primary_key_order] on constraints and
   [wo_without_rowid_order] for a WITHOUT ROWID key give,
   per key column, a direction and a collation (BINARY /
   NOCASE / RTRIM, sqlite's three built-ins); an empty
   list means every part ASC BINARY, the pre-59 output
   byte-for-byte.  Index and key btrees are sorted by the
   declared order (DESC flips the whole part comparison,
   so NULLs sort last; NOCASE folds ASCII A-Z only;
   RTRIM ignores trailing U+0020 spaces; collation applies
   to TEXT/TEXT comparisons only, other storage classes
   keep the record rank order), unique checks judge
   equality under the collation ('A' = 'a' under NOCASE,
   'a' = 'a  ' under RTRIM), and a WITHOUT ROWID secondary
   index's primary-key suffix carries the key's own order,
   as sqlite stores it.  A single INTEGER primary key with
   DESC is not the rowid alias (sqlite's quirk): it renders
   column-level INTEGER [COLLATE x] PRIMARY KEY DESC with a
   real autoindex and NULLs allowed; COLLATE alone on the
   alias is refused rather than silently dropped, as is
   AUTOINCREMENT with any key order.  A foreign key whose
   parent key carries a non-BINARY collation is refused:
   sqlite itself reports a foreign key mismatch for such a
   parent (the column collation is BINARY; this writer
   does not produce column COLLATE), verified on 3.45.1.

   Phase 60: expression indexes.  [wi_keys] on a
   write_index gives the key parts directly, each either
   a plain column ([Wik_column]) or an expression
   ([Wik_expr]) reusing the CHECK expression AST and its
   sqlite evaluator; [wi_columns] remains the plain-only
   shorthand and the two must not both be given.  The
   btree key is the evaluated expression value (effective
   row values, column affinity already applied, alias
   column = rowid) followed by the rowid suffix, or on a
   WITHOUT ROWID table the primary-key columns not
   already present as plain key parts -- a bare-column
   expression counts as that column, as sqlite stores it
   (index_xinfo shows the column, not an expression).
   Rendering is [(expr) [COLLATE x] [DESC]] per part, so
   [wi_order] (phase 59) and [wi_where] (phase 58)
   compose: a unique expression index judges duplicates
   on evaluated values under the part collation (NULL
   results never conflict), a partial expression index
   holds only predicate-true rows.  Constant expressions
   are allowed, as sqlite allows them; [rowid] is not a
   column reference unless a real column bears the name,
   as sqlite.  An expression unique index is not a
   foreign-key parent (sqlite reports a foreign key
   mismatch), so FK parent validation accepts only
   all-plain key lists.  Evaluation errors on a row
   (e.g. abs of the minimum integer) refuse the export.

   Phase 62: MATCH FULL and DEFERRABLE foreign keys.
   [wfk_match] is MATCH SIMPLE (the default, rendered
   as nothing, the pre-62 output byte-for-byte) or
   MATCH FULL; [wfk_deferrable] is NOT DEFERRABLE
   (the default, likewise unrendered), DEFERRABLE,
   DEFERRABLE INITIALLY IMMEDIATE or DEFERRABLE
   INITIALLY DEFERRED.  Rendering order is ON DELETE,
   ON UPDATE, MATCH FULL, then the DEFERRABLE clause,
   as sqlite's grammar requires (DEFERRABLE before
   MATCH is a syntax error, verified on 3.45.1).
   DEFERRABLE is live in sqlite: an INITIALLY DEFERRED
   violation is only raised at COMMIT (and a failed
   COMMIT leaves the transaction open to fix), an
   INITIALLY IMMEDIATE one at the statement but can be
   deferred per-transaction by PRAGMA
   defer_foreign_keys, RESTRICT actions stay immediate
   even when deferred, and CASCADE/SET NULL actions
   run at the statement regardless.  None of that
   relaxes the snapshot check: the exported state must
   itself satisfy every foreign key, deferrable or
   not, exactly as foreign_key_check judges it.
   MATCH FULL is the opposite case: sqlite parses any
   MATCH name (FULL, PARTIAL, even an unknown name)
   but enforces MATCH SIMPLE for all of them -- a
   partial-NULL child row inserts cleanly under
   foreign_keys=ON and foreign_key_check reports
   nothing (verified on 3.45.1).  This writer
   nevertheless validates MATCH FULL by its standard
   meaning -- all components NULL, or all non-NULL
   with a parent row; a partial-NULL tuple refuses the
   export by name -- so an exported snapshot is
   stricter than sqlite requires and stays valid if
   the clause is ever enforced; future inserts into
   the exported file through sqlite itself will not
   enforce the FULL rule, only SIMPLE.  MATCH PARTIAL
   is not produced: it has no sqlite enforcement to
   mirror and no standard snapshot rule this writer
   will invent.  Explicit NOT DEFERRABLE text is not
   produced either (the default renders nothing).


   A user table named sqlite_sequence (any case) collides
   and refuses, as does any sqlite_-prefixed name already.
   [wi_where] on a write_index is a partial-index
   predicate reusing the CHECK expression AST and its
   sqlite three-valued evaluator: CREATE INDEX renders
   the WHERE clause, the index btree holds only rows
   whose predicate is true (false and NULL rows are
   excluded), and a unique partial index judges
   duplicates among included rows only.  The predicate
   may name only columns of its own table (the AST has
   no subquery form at all, matching sqlite's ban), and
   the reader-reserved-phrase guard applies as for CHECK.
   The native reader reads sqlite_sequence back as an
   ordinary table (import skips it as sqlite-internal).

   Honest bounds, refused by name before any file is
   created: target path (or a -wal/-journal sidecar)
   already exists -- export never clobbers; table name
   empty, NUL-bearing, or sqlite_-prefixed (reserved);
   zero columns; empty/NUL/duplicate (case-insensitive)
   column names; more than [max_write_pages] pages;
   options naming an unknown table/column (exact match
   required), a duplicate type or index declaration, an
   index name empty/NUL/sqlite_-prefixed or colliding
   (case-insensitive) with a table or another index, an
   index with no columns, duplicate values under a
   unique index, a declared type that is not a plain
   type name (letters/digits/space/underscore words with
   an optional (n) or (n,m) tail; constraint keywords
   such as PRIMARY KEY / NOT NULL / DEFAULT are refused
   in a declared type), a WITHOUT ROWID declaration
   with no key columns, a duplicate table or key column,
   a NULL key component, or a duplicate primary key, or
   a constraint declaration that is malformed (unknown
   or duplicate table/column, primary key also declared
   WITHOUT ROWID, non-finite or NUL-bearing literal,
   CHECK naming an unknown column or evaluating false
   or in error on a row, AUTOINCREMENT on anything but
   the INTEGER PRIMARY KEY rowid alias, a partial-index
   predicate naming an unknown column, NOT NULL over a
   NULL, a
   duplicate or datatype-mismatched primary key, a
   foreign key whose parent table/columns are unknown,
   whose column counts differ, whose parent columns
   are not a primary key or declared unique index, or
   whose child tuple has no parent row, or whose
   MATCH FULL child tuple is partial-NULL).  Constraint
   text that would trip this file's own reader
   heuristics (a literal containing "without rowid" or
   "create virtual table", a non-alias column
   definition containing both "integer" and
   "primary key") is likewise refused, so an exported
   file always reads back through the native reader.
   The file is
   written to a temp file in the same directory, fsynced,
   and renamed into place (mode 0600); a failure leaves
   no partial target.  This is a one-shot export of a
   duck snapshot, not same-file mutual write: column
   UNIQUE and column COLLATE
   (use a unique index), MATCH PARTIAL foreign keys
   and explicit NOT DEFERRABLE text, expression
   defaults and generated columns are not produced,
   virtual tables are not produced, and nothing here
   updates an existing sqlite file. *)

(* ---- constraints (phase 57) ---- *)

(* literal DEFAULT forms; expression defaults are not
   produced *)
type write_default =
  | Wd_null
  | Wd_int of int64
  | Wd_real of float
  | Wd_text of string
  | Wd_blob of string
  | Wd_true
  | Wd_false
  | Wd_current_time
  | Wd_current_date
  | Wd_current_timestamp

type write_check_op =
  | Wc_eq
  | Wc_ne
  | Wc_lt
  | Wc_le
  | Wc_gt
  | Wc_ge
  | Wc_is
  | Wc_is_not

(* bounded CHECK expression AST; rendered fully
   parenthesized and evaluated with sqlite semantics *)
type write_check_expr =
  | Wc_column of string
  | Wc_null
  | Wc_int of int64
  | Wc_real of float
  | Wc_text of string
  | Wc_blob of string
  | Wc_true
  | Wc_false
  | Wc_not of write_check_expr
  | Wc_and of write_check_expr * write_check_expr
  | Wc_or of write_check_expr * write_check_expr
  | Wc_compare of
      write_check_op * write_check_expr * write_check_expr
  | Wc_is_null of write_check_expr
  | Wc_is_not_null of write_check_expr
  (* negated flag first: NOT BETWEEN / NOT IN / NOT LIKE *)
  | Wc_between of
      bool * write_check_expr * write_check_expr
      * write_check_expr
  | Wc_in of bool * write_check_expr * write_check_expr list
  | Wc_like of bool * write_check_expr * write_check_expr
  | Wc_add of write_check_expr * write_check_expr
  | Wc_sub of write_check_expr * write_check_expr
  | Wc_mul of write_check_expr * write_check_expr
  | Wc_div of write_check_expr * write_check_expr
  | Wc_mod of write_check_expr * write_check_expr
  | Wc_neg of write_check_expr
  | Wc_abs of write_check_expr
  | Wc_length of write_check_expr
  | Wc_lower of write_check_expr
  | Wc_upper of write_check_expr
  | Wc_typeof of write_check_expr
  | Wc_coalesce of write_check_expr list
  | Wc_ifnull of write_check_expr * write_check_expr
  | Wc_nullif of write_check_expr * write_check_expr

(* an index to produce (phase 55); [wi_where] is the
   partial-index predicate (phase 58), reusing the CHECK
   expression AST -- it has no subquery form, as sqlite
   prohibits subqueries in partial-index WHERE clauses *)
(* key-part order (phase 59): direction + collation.
   NOCASE folds ASCII A-Z only, RTRIM ignores trailing
   spaces -- sqlite's built-in collations. *)
type write_collation =
  | Wcol_binary
  | Wcol_nocase
  | Wcol_rtrim

type write_key_order = {
  wko_desc : bool;
  wko_collate : write_collation;
}

let asc_binary_key_order =
  { wko_desc = false; wko_collate = Wcol_binary }

(* one index key part (phase 60): a plain column or an
   expression over the table's columns, evaluated with
   the CHECK evaluator *)
type write_index_key =
  | Wik_column of string
  | Wik_expr of write_check_expr

type write_index = {
  wi_name : string;
  wi_table : string;
  (* plain-column shorthand; [] when [wi_keys] is used.
     Giving both refuses. *)
  wi_columns : string list;
  wi_unique : bool;
  wi_where : write_check_expr option;
  (* per-part key order (phase 59), parallel to the key
     parts; [] means all ASC BINARY *)
  wi_order : write_key_order list;
  (* explicit key parts (phase 60); [] means the plain
     [wi_columns] shorthand *)
  wi_keys : write_index_key list;
}

(* effective key parts of an index declaration *)
let index_keys ix =
  if ix.wi_keys <> [] then ix.wi_keys
  else List.map (fun c -> Wik_column c) ix.wi_columns

(* plain columns of an all-plain key list, [None] if any
   part is a real expression; a bare-column expression
   counts as that column, as sqlite stores it *)
let index_plain_columns ix =
  let rec go acc = function
    | [] -> Some (List.rev acc)
    | Wik_column c :: rest -> go (c :: acc) rest
    | Wik_expr (Wc_column c) :: rest -> go (c :: acc) rest
    | Wik_expr _ :: _ -> None
  in
  go [] (index_keys ix)

type write_check = {
  wc_name : string option;
  wc_expr : write_check_expr;
}

type write_fk_action =
  | Wfk_no_action
  | Wfk_restrict
  | Wfk_set_null
  | Wfk_set_default
  | Wfk_cascade

(* MATCH clause (phase 62): SIMPLE is the default and
   renders nothing; FULL renders MATCH FULL and is
   validated by its standard meaning even though
   sqlite itself enforces SIMPLE for every MATCH name.
   MATCH PARTIAL is not produced. *)
type write_fk_match =
  | Wfk_match_simple
  | Wfk_match_full

(* DEFERRABLE clause (phase 62): NOT DEFERRABLE is the
   default and renders nothing (explicit text is not
   produced); the other three render as named.  Plain
   DEFERRABLE and DEFERRABLE INITIALLY IMMEDIATE have
   the same sqlite semantics and differ only in text. *)
type write_fk_deferrable =
  | Wfk_not_deferrable
  | Wfk_deferrable
  | Wfk_deferrable_initially_immediate
  | Wfk_deferrable_initially_deferred

type write_foreign_key = {
  wfk_columns : string list;
  wfk_ref_table : string;
  (* [] means the referenced table's primary key *)
  wfk_ref_columns : string list;
  wfk_on_delete : write_fk_action;
  wfk_on_update : write_fk_action;
  wfk_match : write_fk_match;
  wfk_deferrable : write_fk_deferrable;
}

type write_table_constraints = {
  (* primary-key columns in key order; [] = no key.
     A single column declared exactly INTEGER aliases
     the rowid; any other key gets an autoindex. *)
  wtc_primary_key : string list;
  wtc_not_null : string list;
  wtc_defaults : (string * write_default) list;
  wtc_checks : write_check list;
  wtc_foreign_keys : write_foreign_key list;
  (* AUTOINCREMENT on the INTEGER PRIMARY KEY rowid
     alias (phase 58); anything else refuses *)
  wtc_autoincrement : bool;
  (* per-column primary-key order (phase 59), parallel
     to [wtc_primary_key]; [] means all ASC BINARY *)
  wtc_primary_key_order : write_key_order list;
}

let no_write_table_constraints =
  { wtc_primary_key = []; wtc_not_null = [];
    wtc_defaults = []; wtc_checks = [];
    wtc_foreign_keys = []; wtc_autoincrement = false;
    wtc_primary_key_order = [] }

(* FTS5 virtual-table export (phase 66): a duck table
   named in [wo_fts5] is written as a real FTS5 virtual
   table -- CREATE VIRTUAL TABLE in sqlite_master
   (rootpage 0) plus its shadow tables (_data/_idx/
   _docsize/_config, and _content when contentful)
   with a synthesized single-segment index, so a real
   sqlite opening the file answers MATCH/bm25 and
   passes the FTS5 integrity-check.  The duck table's
   columns must be exactly the declared columns.
   Contentful rows are renumbered 1..N in duck row
   order (duck carries no rowids, the phase-63 bound).
   External content (Wfts_external (table,
   rowid_column)) builds the index from the content
   table's stored values instead, keyed by the
   rowid column's integer values (None = the content
   table's exported rowids 1..N in duck row order;
   refused when the content table has an INTEGER
   PRIMARY KEY alias, whose values are its rowids --
   name that column instead).  Contentless
   (Wfts_contentless delete_flag, phase 67) writes
   content='' (plus contentless_delete=1 when the
   flag is set, with the _docsize origin column
   naming segment 1) and no _content shadow; rows
   renumber 1..N like contentful.  With
   wf_pretokenized (contentless only) the duck cells
   already hold indexed terms space-joined -- the
   phase-67 reconstruction form -- and are indexed
   verbatim, so porter stems are not stemmed again;
   the declaration still carries the tokenizer for
   the query side.  Tokenizers produced: unicode61
   with remove_diacritics 0/1/2, ascii and (phase 68)
   trigram with case_sensitive 0/1 and
   remove_diacritics 0/1/2 (case_sensitive 1 with
   remove_diacritics >= 1 is refused, as sqlite's
   tokenizer constructor refuses it), each optionally
   porter-stemmed; prefix indexes, detail
   full/column/none and columnsize on/off are
   produced.  Phase 75: unicode61 also carries its
   categories/tokenchars/separators arguments
   (Wfts_unicode61_opts; the plain Wfts_unicode61
   form is the default-categories shorthand the
   derivation still produces when no such argument
   is present). *)
type unicode61_options = {
  u61_remove_diacritics : int; (* 0/1/2 *)
  (* normalized category entries, each exactly two
     characters ('L*', 'Lu', 'XX', ...); None is
     sqlite's default categories, Some [] is an
     explicit empty categories argument *)
  u61_categories : string list option;
  (* (is_tokenchars, characters) groups in argument
     order; a later group wins per character, as in
     sqlite's constructor *)
  u61_overrides : (bool * string) list;
}

type write_fts5_tokenizer =
  | Wfts_unicode61 of int (* remove_diacritics 0/1/2 *)
  | Wfts_unicode61_opts of unicode61_options
  | Wfts_ascii
  (* case_sensitive, remove_diacritics 0/1/2 *)
  | Wfts_trigram of bool * int

type write_fts5_detail =
  | Wfts_detail_full
  | Wfts_detail_column
  | Wfts_detail_none

type write_fts5_content =
  | Wfts_contentful
  (* contentless_delete flag *)
  | Wfts_contentless of bool
  (* content table, content_rowid column *)
  | Wfts_external of string * string option

type write_fts5 = {
  (* declared columns in order: (name, unindexed) *)
  wf_columns : (string * bool) list;
  wf_tokenizer : write_fts5_tokenizer;
  wf_porter : bool;
  (* prefix index lengths in characters; [] = none *)
  wf_prefix : int list;
  wf_detail : write_fts5_detail;
  wf_columnsize : bool;
  wf_content : write_fts5_content;
  (* cells hold space-joined indexed terms, indexed
     verbatim (contentless only, phase 67) *)
  wf_pretokenized : bool;
  (* verbatim _data averages blob carried from a
     contentless source index (phase 67): after
     deletes/updates sqlite's averages still count
     dead versions, and carrying the blob preserves
     bm25 scores exactly; None computes fresh
     averages from the documents *)
  wf_averages : string option;
}

(* Rtree virtual-table export (phase 69): a duck table
   named in [wo_rtree] is written as a real
   rtree/rtree_i32 virtual table -- CREATE VIRTUAL
   TABLE in sqlite_master (rootpage 0) plus its
   _rowid/_node/_parent shadows holding a synthesized
   balanced tree (fanout 51, the node capacity at the
   writer's 4096 page size), so a real sqlite opening
   the file answers range queries, passes rtreecheck
   and integrity_check, and accepts further
   insert/update/delete.  The duck table's columns
   must be exactly the declared columns.  The id cell
   must be an integer and unique (sqlite converts a
   non-integer id oddly; the writer refuses by name
   instead).  Coordinate cells convert as sqlite's
   insert does: NULL and non-numeric text are 0,
   numeric text parses by prefix; a float coordinate
   is stored float32 with sqlite's outward rounding
   (when the nearest float32 lies inward of the
   double, the value is first scaled by
   1 -/+ 2^-23 -- FLT_EPSILON -- away from the
   interior, then cast), an rtree_i32 coordinate is
   truncated toward zero and wrapped to 32 bits.
   A converted min > max refuses by name, as sqlite's
   rtree constraint does.  Auxiliary cells are stored
   as-is in _rowid (a float auxiliary value imported
   as "%.17g" Text exports as Text, the phase-53
   bound).  Tree shape and query result order are
   the writer's own, not the source tree's. *)
type write_rtree = rtree_decl

type write_options = {
  (* table -> (column, declared type) list *)
  wo_column_types : (string * (string * string) list) list;
  wo_indexes : write_index list;
  (* table -> primary-key columns in key order; the
     table is written WITHOUT ROWID (phase 56) *)
  wo_without_rowid : (string * string list) list;
  (* table -> constraints (phase 57) *)
  wo_constraints : (string * write_table_constraints) list;
  (* table -> WITHOUT ROWID primary-key order (phase 59),
     parallel to the key columns in [wo_without_rowid];
     a missing entry or [] means all ASC BINARY *)
  wo_without_rowid_order :
    (string * write_key_order list) list;
  (* table -> FTS5 virtual-table spec (phase 66) *)
  wo_fts5 : (string * write_fts5) list;
  (* table -> rtree virtual-table spec (phase 69) *)
  wo_rtree : (string * write_rtree) list;
  (* table -> geopoly virtual-table spec (phase 216) *)
  wo_geopoly : (string * geopoly_decl) list;
}

let no_write_options =
  { wo_column_types = []; wo_indexes = [];
    wo_without_rowid = []; wo_constraints = [];
    wo_without_rowid_order = []; wo_fts5 = [];
    wo_rtree = []; wo_geopoly = [] }

type write_report = {
  wr_tables : int;
  wr_rows : int;
  wr_pages : int;
  (* invalid-UTF-8 Text cells written as BLOB *)
  wr_blob_cells : int;
  wr_indexes : int;
  (* cells whose storage class changed under declared
     column affinity (phase 55) *)
  wr_affinity_conversions : int;
  (* tables written WITHOUT ROWID (phase 56) *)
  wr_without_rowid : int;
  (* constraint clauses produced (phase 57): one per
     primary key, NOT NULL column, DEFAULT column,
     CHECK and FOREIGN KEY; AUTOINCREMENT counts one
     more per table (phase 58) *)
  wr_constraints : int;
  (* partial indexes produced (phase 58), a subset of
     [wr_indexes] *)
  wr_partial_indexes : int;
  (* key parts with DESC or a non-BINARY collation across
     indexes, rowid primary keys and WITHOUT ROWID keys
     (phase 59) *)
  wr_key_order_parts : int;
  (* indexes with at least one expression key part, and
     expression key parts in total (phase 60) *)
  wr_expression_indexes : int;
  wr_expression_parts : int;
  (* foreign keys rendered MATCH FULL, and foreign
     keys rendered with a DEFERRABLE clause in any of
     its three forms (phase 62); subsets of the
     FOREIGN KEY count inside [wr_constraints] *)
  wr_match_full_fks : int;
  wr_deferrable_fks : int;
  (* FTS5 virtual tables produced (phase 66); their
     shadow tables are included in [wr_tables] *)
  wr_fts5_tables : int;
  (* rtree virtual tables produced (phase 69); their
     shadow tables are included in [wr_tables] *)
  wr_rtree_tables : int;
  (* geopoly virtual tables produced (phase 216);
     their shadow tables are included in [wr_tables] *)
  wr_geopoly_tables : int;
}

let write_page_size = 4096
let max_write_pages = 1_048_576 (* 4 GiB at 4096 *)

let varint_encode v =
  if v < 0L then bad "negative varint in sqlite writer";
  if v = 0L then "\000"
  else begin
    let bytes = ref [] in
    let x = ref v in
    while !x > 0L do
      bytes := Int64.to_int (Int64.logand !x 0x7fL) :: !bytes;
      x := Int64.shift_right_logical !x 7
    done;
    let n = List.length !bytes in
    if n > 8 then bad "varint too large in sqlite writer";
    let buf = Buffer.create n in
    List.iteri
      (fun i b ->
        Buffer.add_char buf
          (Char.chr (if i < n - 1 then b lor 0x80 else b)))
      !bytes;
    Buffer.contents buf
  end

let varint_len v = String.length (varint_encode v)

(* rowid varint: signed 64-bit; values outside
   [0, 2^56) take the 9-byte form (eight 7-bit groups
   plus a full final byte), as sqlite writes them --
   an INTEGER PRIMARY KEY may be negative or huge
   (phase 57) *)
let varint_encode_rowid v =
  if v >= 0L && v < 72057594037927936L then varint_encode v
  else begin
    let buf = Buffer.create 9 in
    for i = 0 to 7 do
      let shift = 64 - (7 * (i + 1)) in
      let b =
        Int64.to_int
          (Int64.logand (Int64.shift_right_logical v shift)
             0x7fL)
      in
      Buffer.add_char buf (Char.chr (b lor 0x80))
    done;
    Buffer.add_char buf
      (Char.chr (Int64.to_int (Int64.logand v 0xffL)));
    Buffer.contents buf
  end

let varint_len_rowid v = String.length (varint_encode_rowid v)

(* one value as it will be stored in the sqlite file;
   WFloat only arises from affinity conversion of numeric
   text / integers under a declared REAL (or NUMERIC /
   INTEGER) column -- duck itself has no float cell *)
type write_value =
  | WNull
  | WInt of int64
  | WFloat of float
  | WText of string
  | WBlob of string

let value_of_cell blob_cells = function
  | Duck_db.Null -> WNull
  | Duck_db.Int i -> WInt i
  | Duck_db.Text s ->
      if valid_utf8 s then WText s
      else begin
        incr blob_cells;
        WBlob s
      end

(* serial type + body for one stored value *)
let serial_of_value = function
  | WNull -> (0L, "")
  | WInt 0L -> (8L, "")
  | WInt 1L -> (9L, "")
  | WInt i ->
      let width =
        if i >= -128L && i <= 127L then 1
        else if i >= -32768L && i <= 32767L then 2
        else if i >= -8388608L && i <= 8388607L then 3
        else if i >= -2147483648L && i <= 2147483647L then 4
        else if i >= -140737488355328L
                && i <= 140737488355327L then 6
        else 8
      in
      let serial =
        match width with
        | 1 -> 1L | 2 -> 2L | 3 -> 3L | 4 -> 4L
        | 6 -> 5L | _ -> 6L
      in
      let buf = Buffer.create width in
      for k = width - 1 downto 0 do
        Buffer.add_char buf
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right_logical i (8 * k))
                   0xffL)))
      done;
      (serial, Buffer.contents buf)
  | WFloat f ->
      let bits = Int64.bits_of_float f in
      let buf = Buffer.create 8 in
      for k = 7 downto 0 do
        Buffer.add_char buf
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right_logical bits (8 * k))
                   0xffL)))
      done;
      (7L, Buffer.contents buf)
  | WText s ->
      (Int64.of_int (13 + (2 * String.length s)), s)
  | WBlob s ->
      (Int64.of_int (12 + (2 * String.length s)), s)

let record_of_values values =
  let parts = List.map serial_of_value values in
  let serials =
    String.concat "" (List.map (fun (s, _) -> varint_encode s) parts)
  in
  (* header length includes its own varint *)
  let rec fix hlen =
    let total = varint_len (Int64.of_int hlen) + String.length serials in
    if total = hlen then hlen else fix total
  in
  let hlen = fix (1 + String.length serials) in
  varint_encode (Int64.of_int hlen) ^ serials
  ^ String.concat "" (List.map snd parts)

let record_of_cells blob_cells cells =
  record_of_values (List.map (value_of_cell blob_cells) cells)

(* ---- declared types + column affinity (phase 55) ---- *)

type affinity =
  | Aff_integer
  | Aff_text
  | Aff_blob
  | Aff_real
  | Aff_numeric

(* sqlite affinity rules, in sqlite's order: INT ->
   INTEGER; CHAR/CLOB/TEXT -> TEXT; BLOB (or no type) ->
   BLOB; REAL/FLOA/DOUB -> REAL; otherwise NUMERIC.
   Substring match on the declared type, case-insensitive
   (so POINT has INTEGER affinity, as in sqlite). *)
let affinity_of_decl = function
  | None -> Aff_blob
  | Some decl ->
      let u = String.uppercase_ascii decl in
      let has needle = contains_sub u needle in
      if has "INT" then Aff_integer
      else if has "CHAR" || has "CLOB" || has "TEXT" then
        Aff_text
      else if has "BLOB" then Aff_blob
      else if has "REAL" || has "FLOA" || has "DOUB" then
        Aff_real
      else Aff_numeric

(* Case-insensitive association, sqlite identifier
   sense: an FTS5 declaration may name its columns
   (or its content table) in a different case than
   the content table declares them (TITLE over
   Title), and affinity lookup must still find the
   declared type (phase 79). *)
let assoc_ci key pairs =
  List.find_map
    (fun (k, v) ->
      if lowercase k = lowercase key then Some v
      else None)
    pairs

(* A declared type must be a plain type name: words of
   [A-Za-z_][A-Za-z0-9_]* separated by spaces, with an
   optional (n) or (n,m) tail (VARCHAR(10), DECIMAL(10,2),
   DOUBLE PRECISION, UNSIGNED BIG INT).  Anything else --
   semicolons, quotes, comment markers, constraint
   keywords -- is refused by name, so a declaration can
   never inject schema SQL or smuggle a constraint
   (INTEGER PRIMARY KEY would alias the rowid).  Returns
   the trimmed declaration as it will be written. *)
let validate_declared_type table column decl =
  let refuse () =
    bad
      (Printf.sprintf
         "sqlite export refuses declared type for %s.%s: %S"
         table column decl)
  in
  let decl = trim decl in
  let n = String.length decl in
  if n = 0 || n > 128 then refuse ();
  let is_alpha c =
    (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
  in
  let is_digit c = c >= '0' && c <= '9' in
  let i = ref 0 in
  let skip_spaces () =
    while !i < n && decl.[!i] = ' ' do incr i done
  in
  let forbidden =
    [ "PRIMARY"; "KEY"; "NOT"; "NULL"; "UNIQUE";
      "DEFAULT"; "CHECK"; "REFERENCES"; "COLLATE";
      "GENERATED"; "CONSTRAINT"; "AUTOINCREMENT"; "AS";
      "STRICT"; "WITHOUT"; "ROWID" ]
  in
  let rec words count =
    skip_spaces ();
    if !i < n && (is_alpha decl.[!i] || decl.[!i] = '_')
    then begin
      let start = !i in
      while
        !i < n
        && (is_alpha decl.[!i] || is_digit decl.[!i]
            || decl.[!i] = '_')
      do
        incr i
      done;
      let word =
        String.uppercase_ascii
          (String.sub decl start (!i - start))
      in
      if List.mem word forbidden then refuse ();
      words (count + 1)
    end
    else count
  in
  if words 0 = 0 then refuse ();
  skip_spaces ();
  if !i < n then begin
    (* optional (n) or (n,m) tail, then end of string *)
    if decl.[!i] <> '(' then refuse ();
    incr i;
    let number () =
      skip_spaces ();
      let start = !i in
      while !i < n && is_digit decl.[!i] do incr i done;
      let len = !i - start in
      if len = 0 || len > 9 then refuse ();
      skip_spaces ()
    in
    number ();
    if !i < n && decl.[!i] = ',' then begin
      incr i;
      number ()
    end;
    if !i >= n || decl.[!i] <> ')' then refuse ();
    incr i;
    skip_spaces ();
    if !i <> n then refuse ()
  end;
  decl

(* Well-formed numeric literal, sqlite's affinity sense:
   optional surrounding whitespace, optional sign, digits
   with an optional fraction and/or exponent (or a
   leading-dot fraction).  Hex text, underscores, 'inf',
   trailing junk are not well-formed and stay TEXT.
   Returns the parsed value; integer form that overflows
   int64 becomes a float, as in sqlite. *)
let parse_numeric_text s =
  let n = String.length s in
  let is_space c =
    c = ' ' || c = '\t' || c = '\n' || c = '\r'
    || c = '\x0b' || c = '\x0c'
  in
  let is_digit c = c >= '0' && c <= '9' in
  let lo = ref 0 and hi = ref (n - 1) in
  while !lo < n && is_space s.[!lo] do incr lo done;
  while !hi >= !lo && is_space s.[!hi] do decr hi done;
  if !hi < !lo then None
  else begin
    let i = ref !lo in
    if s.[!i] = '+' || s.[!i] = '-' then incr i;
    let int_digits = ref 0 in
    while !i <= !hi && is_digit s.[!i] do
      incr i;
      incr int_digits
    done;
    let real_form = ref false in
    let frac_digits = ref 0 in
    if !i <= !hi && s.[!i] = '.' then begin
      real_form := true;
      incr i;
      while !i <= !hi && is_digit s.[!i] do
        incr i;
        incr frac_digits
      done
    end;
    if !int_digits = 0 && !frac_digits = 0 then None
    else begin
      let ok = ref true in
      if !i <= !hi && (s.[!i] = 'e' || s.[!i] = 'E') then begin
        real_form := true;
        incr i;
        if !i <= !hi && (s.[!i] = '+' || s.[!i] = '-')
        then incr i;
        let exp_digits = ref 0 in
        while !i <= !hi && is_digit s.[!i] do
          incr i;
          incr exp_digits
        done;
        if !exp_digits = 0 then ok := false
      end;
      if not !ok || !i <= !hi then None
      else begin
        let text = String.sub s !lo (!hi - !lo + 1) in
        if !real_form then
          Some (`Float (float_of_string text))
        else
          match Int64.of_string_opt text with
          | Some v -> Some (`Int v)
          | None -> Some (`Float (float_of_string text))
      end
    end
  end

(* Apply column affinity to one value, as sqlite would
   store it.  Returns the stored value and whether the
   storage class changed.  Verified against sqlite 3.45.1
   typeof readings (docs phase 55): INTEGER/NUMERIC turn
   well-formed numeric text into INTEGER when the value
   is integral and strictly inside int64 range (the
   float -2^63 itself stays REAL), else REAL; REAL turns
   integers and numeric text into REAL (-0.0 normalizes
   to 0.0); TEXT turns integers into their decimal text;
   BLOB affinity, NULL and BLOB values never convert. *)
let apply_affinity aff value =
  match (aff, value) with
  | _, WNull | _, WBlob _ | Aff_blob, _ -> (value, false)
  | Aff_text, WInt i -> (WText (Int64.to_string i), true)
  | Aff_text, _ -> (value, false)
  | Aff_real, WInt i -> (WFloat (Int64.to_float i), true)
  | Aff_real, WFloat _ -> (value, false)
  | Aff_real, WText s -> (
      match parse_numeric_text s with
      | None -> (value, false)
      | Some (`Int i) -> (WFloat (Int64.to_float i), true)
      | Some (`Float f) ->
          (WFloat (if f = 0.0 then 0.0 else f), true))
  | (Aff_integer | Aff_numeric), WInt _ -> (value, false)
  | (Aff_integer | Aff_numeric), WFloat _ -> (value, false)
  | (Aff_integer | Aff_numeric), WText s -> (
      match parse_numeric_text s with
      | None -> (value, false)
      | Some (`Int i) -> (WInt i, true)
      | Some (`Float f) ->
          if
            f = Float.trunc f
            && f > -9223372036854775808.0
            && f < 9223372036854775808.0
          then (WInt (Int64.of_float f), true)
          else (WFloat (if f = 0.0 then 0.0 else f), true))

(* external FTS5 index rowid of one post-affinity
   stored content_rowid value (phase 80) *)
let fts_rowid_of_write_value = function
  | WNull -> 0L
  | WInt k -> k
  | WFloat f -> fts_rowid_of_value (Float f)
  | WText s | WBlob s -> fts_rowid_of_text s

(* sqlite record comparison for index keys: NULL <
   numeric (INTEGER and REAL compared by value) < TEXT
   (BINARY collation: unsigned byte order) < BLOB. *)
let compare_int_float i f =
  if f >= 9223372036854775808.0 then -1
  else if f < -9223372036854775808.0 then 1
  else if f = Float.trunc f then
    Int64.compare i (Int64.of_float f)
  else if i <= Int64.of_float (Float.floor f) then -1
  else 1

let compare_write_value a b =
  let rank = function
    | WNull -> 0
    | WInt _ | WFloat _ -> 1
    | WText _ -> 2
    | WBlob _ -> 3
  in
  match (a, b) with
  | WInt x, WInt y -> Int64.compare x y
  | WFloat x, WFloat y ->
      if x = y then 0 else if x < y then -1 else 1
  | WInt x, WFloat y -> compare_int_float x y
  | WFloat x, WInt y -> -compare_int_float y x
  | WText x, WText y -> String.compare x y
  | WBlob x, WBlob y -> String.compare x y
  | _ -> compare (rank a) (rank b)

let rec compare_write_values a b =
  match (a, b) with
  | [], [] -> 0
  | x :: xs, y :: ys ->
      let c = compare_write_value x y in
      if c <> 0 then c else compare_write_values xs ys
  | [], _ -> -1
  | _, [] -> 1

(* collation-aware comparison (phase 59): collation
   applies to TEXT/TEXT only, as in sqlite; NOCASE folds
   ASCII A-Z, RTRIM strips trailing U+0020 spaces *)
let compare_write_value_coll coll a b =
  match (coll, a, b) with
  | Wcol_binary, _, _ -> compare_write_value a b
  | Wcol_nocase, WText x, WText y ->
      let fold s =
        String.map
          (fun c ->
            if c >= 'A' && c <= 'Z' then
              Char.chr (Char.code c + 32)
            else c)
          s
      in
      String.compare (fold x) (fold y)
  | Wcol_rtrim, WText x, WText y ->
      let strip s =
        let n = ref (String.length s) in
        while !n > 0 && s.[!n - 1] = ' ' do
          decr n
        done;
        String.sub s 0 !n
      in
      String.compare (strip x) (strip y)
  | _ -> compare_write_value a b

(* key tuples under per-part order; DESC flips the whole
   part comparison, so NULLs sort last under DESC *)
let rec compare_key_parts orders a b =
  match (orders, a, b) with
  | [], [], [] -> 0
  | o :: os, x :: xs, y :: ys ->
      let c = compare_write_value_coll o.wko_collate x y in
      let c = if o.wko_desc then -c else c in
      if c <> 0 then c else compare_key_parts os xs ys
  | _ -> compare_write_values a b

(* expand an order list: [] means all ASC BINARY *)
let expand_key_order orders n =
  if orders = [] then
    List.init n (fun _ -> asc_binary_key_order)
  else orders

let key_order_is_default o =
  (not o.wko_desc) && o.wko_collate = Wcol_binary

(* [COLLATE x] [DESC] suffix of a rendered key part *)
let render_key_order_suffix o =
  (match o.wko_collate with
   | Wcol_binary -> ""
   | Wcol_nocase -> " COLLATE NOCASE"
   | Wcol_rtrim -> " COLLATE RTRIM")
  ^ if o.wko_desc then " DESC" else ""

(* render one key part: "col" [COLLATE x] [DESC] *)
let render_key_part cname o =
  quote_ident cname ^ render_key_order_suffix o

(* local payload bytes kept on a table leaf page; the
   inverse of the reader's [local_payload_len] at
   reserved = 0 *)
let write_local_len payload_len =
  let usable = write_page_size in
  let max_local = usable - 35 in
  if payload_len <= max_local then payload_len
  else
    let min_local = ((usable - 12) * 32 / 255) - 23 in
    let local =
      min_local + ((payload_len - min_local) mod (usable - 4))
    in
    if local <= max_local then local else min_local

type page_store = {
  ps_pages : (int, Bytes.t) Hashtbl.t;
  mutable ps_next : int;
}

let ps_alloc ps =
  if ps.ps_next > max_write_pages then
    bad
      (Printf.sprintf
         "sqlite export over %d pages (bounded writer)"
         max_write_pages);
  let pgno = ps.ps_next in
  ps.ps_next <- pgno + 1;
  Hashtbl.replace ps.ps_pages pgno
    (Bytes.make write_page_size '\000');
  pgno

let ps_page ps pgno =
  match Hashtbl.find_opt ps.ps_pages pgno with
  | Some p -> p
  | None ->
      let p = Bytes.make write_page_size '\000' in
      Hashtbl.replace ps.ps_pages pgno p;
      p

let put_u16 page pos v =
  Bytes.set page pos (Char.chr ((v lsr 8) land 0xff));
  Bytes.set page (pos + 1) (Char.chr (v land 0xff))

let put_u32 page pos v =
  for k = 0 to 3 do
    Bytes.set page (pos + k)
      (Char.chr ((v lsr (8 * (3 - k))) land 0xff))
  done

(* write overflow chain for [payload] past [local] bytes;
   returns first overflow page *)
let write_overflow ps payload local =
  let total = String.length payload in
  let chunk = write_page_size - 4 in
  let rec go off =
    let pgno = ps_alloc ps in
    let page = ps_page ps pgno in
    let take = min chunk (total - off) in
    Bytes.blit_string payload off page 4 take;
    if off + take < total then begin
      let next = go (off + take) in
      put_u32 page 0 next
    end;
    pgno
  in
  go local

(* one leaf cell as it will sit on the page, overflow
   pointer excluded (allocated at write time) *)
let leaf_cell_size rowid payload_len =
  let local = write_local_len payload_len in
  varint_len (Int64.of_int payload_len)
  + varint_len_rowid rowid + local
  + if local < payload_len then 4 else 0

(* pack (rowid, payload) rows into leaf groups that fit
   a page whose btree header starts at [hdr_off] *)
let pack_leaves ~hdr_off rows =
  let capacity n_cells =
    write_page_size - hdr_off - 8 - (2 * n_cells)
  in
  let rec go acc cur cur_size = function
    | [] -> List.rev (if cur = [] then acc else List.rev cur :: acc)
    | ((rowid, payload) as row) :: rest ->
        let size = leaf_cell_size rowid (String.length payload) in
        if cur <> []
           && cur_size + size > capacity (List.length cur + 1)
        then go (List.rev cur :: acc) [ row ] size rest
        else go acc (row :: cur) (cur_size + size) rest
  in
  go [] [] 0 rows

let write_leaf_page ps ~hdr_off pgno rows =
  let page = ps_page ps pgno in
  let n = List.length rows in
  Bytes.set page hdr_off '\x0d';
  put_u16 page (hdr_off + 1) 0;
  put_u16 page (hdr_off + 3) n;
  let content_start = ref write_page_size in
  let ptrs = ref [] in
  List.iter
    (fun (rowid, payload) ->
      let plen = String.length payload in
      let local = write_local_len plen in
      let overflow =
        if local < plen then
          Some (write_overflow ps payload local)
        else None
      in
      let cell =
        varint_encode (Int64.of_int plen)
        ^ varint_encode_rowid rowid
        ^ String.sub payload 0 local
        ^ (match overflow with
           | None -> ""
           | Some first ->
               let b = Bytes.make 4 '\000' in
               put_u32 b 0 first;
               Bytes.to_string b)
      in
      content_start := !content_start - String.length cell;
      if !content_start < hdr_off + 8 + (2 * n) then
        bad "sqlite writer leaf overflowed its page";
      Bytes.blit_string cell 0 page !content_start
        (String.length cell);
      ptrs := !content_start :: !ptrs)
    rows;
  put_u16 page (hdr_off + 5)
    (if !content_start = 65536 then 0 else !content_start);
  Bytes.set page (hdr_off + 7) '\000';
  List.iteri
    (fun i ptr -> put_u16 page (hdr_off + 8 + (2 * i)) ptr)
    (List.rev !ptrs)

(* interior page over [children] = (pgno, max rowid) in
   key order; at least two children *)
let write_interior_page ps ~hdr_off pgno children =
  let page = ps_page ps pgno in
  let cells, rightmost =
    match List.rev children with
    | last :: rest -> (List.rev rest, fst last)
    | [] -> bad "sqlite writer interior with no children"
  in
  let n = List.length cells in
  Bytes.set page hdr_off '\x05';
  put_u16 page (hdr_off + 1) 0;
  put_u16 page (hdr_off + 3) n;
  put_u32 page (hdr_off + 8) rightmost;
  let content_start = ref write_page_size in
  let ptrs = ref [] in
  List.iter
    (fun (child, key) ->
      let cell =
        let b = Bytes.make 4 '\000' in
        put_u32 b 0 child;
        Bytes.to_string b ^ varint_encode_rowid key
      in
      content_start := !content_start - String.length cell;
      if !content_start < hdr_off + 12 + (2 * n) then
        bad "sqlite writer interior overflowed its page";
      Bytes.blit_string cell 0 page !content_start
        (String.length cell);
      ptrs := !content_start :: !ptrs)
    cells;
  put_u16 page (hdr_off + 5) !content_start;
  Bytes.set page (hdr_off + 7) '\000';
  List.iteri
    (fun i ptr -> put_u16 page (hdr_off + 12 + (2 * i)) ptr)
    (List.rev !ptrs)

(* group children into interior pages; a page whose
   btree header starts at [hdr_off] holds dividers for
   all but its rightmost child *)
let pack_interior ~hdr_off children =
  let capacity n_cells =
    write_page_size - hdr_off - 12 - (2 * n_cells)
  in
  (* greedy groups of children; group cost counts a
     divider cell per child but the last *)
  let rec go acc cur cur_size = function
    | [] -> List.rev (if cur = [] then acc else List.rev cur :: acc)
    | ((_, key) as child) :: rest ->
        let size = 4 + varint_len_rowid key in
        if List.length cur >= 2
           && cur_size + size > capacity (List.length cur)
        then go (List.rev cur :: acc) [ child ] 0 rest
        else
          go acc (child :: cur)
            (if cur = [] then 0 else cur_size + size)
            rest
  in
  let groups = go [] [] 0 children in
  (* a trailing singleton group cannot form an interior
     page; move one child over from the previous group *)
  match List.rev groups with
  | [ single ] :: prev :: rest when List.length prev >= 3 ->
      let prev_rev = List.rev prev in
      let moved = List.hd prev_rev in
      let prev' = List.rev (List.tl prev_rev) in
      List.rev ([ moved; single ] :: prev' :: rest)
  | _ -> groups

(* build a table btree over rows; [root] forces the root
   page (schema btree: page 1, header offset 100).
   Returns root page number. *)
let build_btree ps ~root rows =
  let hdr_off_of pgno = if pgno = 1 then 100 else 0 in
  let rec level children =
    (* children: (pgno, max rowid) list, key order *)
    match children with
    | [ (pgno, _) ] -> pgno
    | _ ->
        let groups = pack_interior ~hdr_off:0 children in
        if List.length groups = 1 then begin
          match root with
          | Some r ->
              write_interior_page ps ~hdr_off:(hdr_off_of r) r
                children;
              r
          | None ->
              let pgno = ps_alloc ps in
              write_interior_page ps ~hdr_off:0 pgno children;
              pgno
        end
        else begin
          let parents =
            List.map
              (fun group ->
                let pgno = ps_alloc ps in
                write_interior_page ps ~hdr_off:0 pgno group;
                (pgno, snd (List.hd (List.rev group))))
              groups
          in
          level parents
        end
  in
  match rows with
  | [] ->
      let pgno =
        match root with Some r -> r | None -> ps_alloc ps
      in
      write_leaf_page ps ~hdr_off:(hdr_off_of pgno) pgno [];
      pgno
  | _ ->
      let groups = pack_leaves ~hdr_off:0 rows in
      (match (groups, root) with
       | [ group ], Some r ->
           (* single leaf on the forced root must also fit
              under the database header *)
           let fits =
             pack_leaves ~hdr_off:(hdr_off_of r) rows
             |> List.length = 1
           in
           if fits then begin
             write_leaf_page ps ~hdr_off:(hdr_off_of r) r group;
             r
           end
           else if List.length group < 2 then
             bad
               "sqlite writer: single schema record too \
                large for page 1"
           else begin
             (* split the leaf in two under an interior
                root on the forced page *)
             let half = List.length group / 2 in
             let rec split i acc = function
               | [] -> (List.rev acc, [])
               | l when i = 0 -> (List.rev acc, l)
               | x :: rest -> split (i - 1) (x :: acc) rest
             in
             let left, right = split half [] group in
             let children =
               List.map
                 (fun g ->
                   let pgno = ps_alloc ps in
                   write_leaf_page ps ~hdr_off:0 pgno g;
                   (pgno, fst (List.hd (List.rev g))))
                 [ left; right ]
             in
             level children
           end
       | [ group ], None ->
           let pgno = ps_alloc ps in
           write_leaf_page ps ~hdr_off:0 pgno group;
           pgno
       | _ ->
           let children =
             List.map
               (fun group ->
                 let pgno = ps_alloc ps in
                 write_leaf_page ps ~hdr_off:0 pgno group;
                 (pgno, fst (List.hd (List.rev group))))
               groups
           in
           level children)

(* ---- index btree builder (phase 55) ----

   Index btrees differ from table btrees in two ways:
   interior cells are real entries (each entry appears
   exactly once, in a leaf or an interior cell; inorder
   walk is child, cell, child, ..., rightmost child),
   and the local-payload formula keeps far less on the
   page (max_local is 64/255 of usable, not usable-35).
   Bulk load is bottom-up like the table builder: pack
   entries into leaves greedily, then pull the last
   entry of every leaf but the final one up as the
   separator entry of the interior level above; repeat
   level by level.  A node is (page, separator) where
   the separator is the entry that follows the node's
   whole subtree (None only for the last node of a
   level); grouping nodes into an interior page turns
   every child's separator but the last into a cell of
   that page, and the last child's separator rises to
   the next level. *)

(* local payload bytes kept on an index page; the inverse
   of the reader's [local_payload_len_index] at
   reserved = 0 *)
let write_local_len_index payload_len =
  let usable = write_page_size in
  let max_local = ((usable - 12) * 64 / 255) - 23 in
  if payload_len <= max_local then payload_len
  else
    let min_local = ((usable - 12) * 32 / 255) - 23 in
    let local =
      min_local + ((payload_len - min_local) mod (usable - 4))
    in
    if local <= max_local then local else min_local

(* one index cell as it will sit on the page, excluding
   the 4-byte child pointer of an interior cell and the
   overflow pointer (allocated at write time) *)
let index_cell_size payload_len =
  let local = write_local_len_index payload_len in
  varint_len (Int64.of_int payload_len) + local
  + if local < payload_len then 4 else 0

let index_cell_bytes ps payload =
  let plen = String.length payload in
  let local = write_local_len_index plen in
  let overflow =
    if local < plen then
      Some (write_overflow ps payload local)
    else None
  in
  varint_encode (Int64.of_int plen)
  ^ String.sub payload 0 local
  ^ (match overflow with
     | None -> ""
     | Some first ->
         let b = Bytes.make 4 '\000' in
         put_u32 b 0 first;
         Bytes.to_string b)

(* write one index page: [cells] are full cell byte
   strings in key order; interior pages (0x02) carry a
   12-byte header with the rightmost child pointer,
   leaf pages (0x0a) an 8-byte header *)
let write_index_page ps pgno page_type rightmost cells =
  let page = ps_page ps pgno in
  let n = List.length cells in
  let hdr = if page_type = 0x02 then 12 else 8 in
  Bytes.set page 0 (Char.chr page_type);
  put_u16 page 1 0;
  put_u16 page 3 n;
  (match rightmost with
   | Some child -> put_u32 page 8 child
   | None -> ());
  let content_start = ref write_page_size in
  let ptrs = ref [] in
  List.iter
    (fun cell ->
      content_start := !content_start - String.length cell;
      if !content_start < hdr + (2 * n) then
        bad "sqlite writer index page overflowed";
      Bytes.blit_string cell 0 page !content_start
        (String.length cell);
      ptrs := !content_start :: !ptrs)
    cells;
  put_u16 page 5 !content_start;
  Bytes.set page 7 '\000';
  List.iteri
    (fun i ptr -> put_u16 page (hdr + (2 * i)) ptr)
    (List.rev !ptrs)

let write_index_leaf_page ps pgno payloads =
  write_index_page ps pgno 0x0a None
    (List.map (index_cell_bytes ps) payloads)

(* interior page over [children] = (pgno, separator
   payload option) in key order, at least two children;
   every child but the last carries its separator *)
let write_index_interior_page ps pgno children =
  let cells, rightmost =
    match List.rev children with
    | (last, _) :: rest -> (List.rev rest, last)
    | [] -> bad "sqlite writer index interior with no children"
  in
  let cell_bytes =
    List.map
      (fun (child, sep) ->
        let payload =
          match sep with
          | Some p -> p
          | None ->
              bad "sqlite writer index separator missing"
        in
        let b = Bytes.make 4 '\000' in
        put_u32 b 0 child;
        Bytes.to_string b ^ index_cell_bytes ps payload)
      cells
  in
  write_index_page ps pgno 0x02 (Some rightmost) cell_bytes

(* pack sorted entry payloads into leaf groups that fit
   an index leaf page *)
let pack_index_leaves payloads =
  let capacity n_cells =
    write_page_size - 8 - (2 * n_cells)
  in
  let rec go acc cur cur_size = function
    | [] -> List.rev (if cur = [] then acc else List.rev cur :: acc)
    | payload :: rest ->
        let size = index_cell_size (String.length payload) in
        if cur <> []
           && cur_size + size > capacity (List.length cur + 1)
        then go (List.rev cur :: acc) [ payload ] size rest
        else go acc (payload :: cur) (cur_size + size) rest
  in
  go [] [] 0 payloads

(* group level nodes into interior pages; a group of k
   children carries k-1 separator cells *)
let pack_index_interior nodes =
  let capacity n_cells =
    write_page_size - 12 - (2 * n_cells)
  in
  let rec go acc cur cur_size = function
    | [] -> List.rev (if cur = [] then acc else List.rev cur :: acc)
    | node :: rest ->
        (* adding [node] turns the previous child's
           separator into a cell of this page *)
        let added =
          match cur with
          | [] -> 0
          | (_, Some sep) :: _ ->
              4 + index_cell_size (String.length sep)
          | (_, None) :: _ -> 0
        in
        if List.length cur >= 2
           && cur_size + added > capacity (List.length cur)
        then go (List.rev cur :: acc) [ node ] 0 rest
        else go acc (node :: cur) (cur_size + added) rest
  in
  let groups = go [] [] 0 nodes in
  (* a trailing singleton group cannot form an interior
     page; move one child over from the previous group
     (or merge, which the cell-size bound -- one cell is
     at most ~1013 bytes -- always lets fit) *)
  match List.rev groups with
  | [ single ] :: prev :: rest when List.length prev >= 3 ->
      let prev_rev = List.rev prev in
      let moved = List.hd prev_rev in
      let prev' = List.rev (List.tl prev_rev) in
      List.rev ([ moved; single ] :: prev' :: rest)
  | [ single ] :: prev :: rest ->
      List.rev ((prev @ [ single ]) :: rest)
  | _ -> groups

(* build an index btree over sorted entry payloads;
   returns the root page number *)
let build_index_btree ps payloads =
  match payloads with
  | [] ->
      let pgno = ps_alloc ps in
      write_index_leaf_page ps pgno [];
      pgno
  | _ ->
      let groups = pack_index_leaves payloads in
      (* leaf nodes: the last entry of every group but
         the final one rises as that leaf's separator.
         A full leaf always holds at least four entries
         (one cell is at most ~1009 bytes: local payload
         <= 1001 plus varint and overflow pointer), so
         the leaf left behind is never empty. *)
      let rec leaf_nodes acc = function
        | [] -> List.rev acc
        | [ group ] ->
            let pgno = ps_alloc ps in
            write_index_leaf_page ps pgno group;
            List.rev ((pgno, None) :: acc)
        | group :: rest -> (
            match List.rev group with
            | sep :: rev_leaf when rev_leaf <> [] ->
                let pgno = ps_alloc ps in
                write_index_leaf_page ps pgno
                  (List.rev rev_leaf);
                leaf_nodes ((pgno, Some sep) :: acc) rest
            | _ ->
                bad "sqlite writer index leaf group too small")
      in
      let rec level nodes =
        match nodes with
        | [ (pgno, _) ] -> pgno
        | _ ->
            let parents =
              List.map
                (fun group ->
                  let pgno = ps_alloc ps in
                  write_index_interior_page ps pgno group;
                  (pgno, snd (List.hd (List.rev group))))
                (pack_index_interior nodes)
            in
            level parents
      in
      level (leaf_nodes [] groups)

(* ---- constraint rendering + CHECK evaluation
   (phase 57) ---- *)

let sql_text_literal s =
  "'"
  ^ String.concat "''" (String.split_on_char '\'' s)
  ^ "'"

let sql_blob_literal s = "X'" ^ hex_of_string s ^ "'"

(* real literal that parses back to the same double *)
let sql_real_literal f =
  let s = Printf.sprintf "%.17g" f in
  if contains_sub s "." || contains_sub s "e" then s
  else s ^ ".0"

let sql_default_literal = function
  | Wd_null -> "NULL"
  | Wd_int i -> Int64.to_string i
  | Wd_real f -> sql_real_literal f
  | Wd_text s -> sql_text_literal s
  | Wd_blob s -> sql_blob_literal s
  | Wd_true -> "TRUE"
  | Wd_false -> "FALSE"
  | Wd_current_time -> "CURRENT_TIME"
  | Wd_current_date -> "CURRENT_DATE"
  | Wd_current_timestamp -> "CURRENT_TIMESTAMP"

let validate_write_literal table what = function
  | `Real f ->
      if not (Float.is_finite f) then
        bad
          (Printf.sprintf
             "sqlite export refuses non-finite %s literal \
              for table %s"
             what table)
  | `Text s ->
      if String.contains s '\000' || not (valid_utf8 s)
      then
        bad
          (Printf.sprintf
             "sqlite export refuses %s text literal with \
              NUL or invalid UTF-8 for table %s"
             what table)
  | `Other -> ()

let validate_write_default table = function
  | Wd_real f -> validate_write_literal table "DEFAULT" (`Real f)
  | Wd_text s -> validate_write_literal table "DEFAULT" (`Text s)
  | _ -> ()

(* constraint text must not trip this file's own reader
   heuristics, or the export would not read back *)
let guard_constraint_text table text =
  let low = lowercase text in
  if
    contains_sub low "without rowid"
    || contains_sub low "create virtual table"
  then
    bad
      (Printf.sprintf
         "sqlite export refuses constraint text for %s \
          containing a reader-reserved phrase"
         table)

let rec check_expr_columns acc = function
  | Wc_column c -> c :: acc
  | Wc_null | Wc_int _ | Wc_real _ | Wc_text _ | Wc_blob _
  | Wc_true | Wc_false ->
      acc
  | Wc_not e | Wc_is_null e | Wc_is_not_null e | Wc_neg e
  | Wc_abs e | Wc_length e | Wc_lower e | Wc_upper e
  | Wc_typeof e ->
      check_expr_columns acc e
  | Wc_and (a, b) | Wc_or (a, b) | Wc_like (_, a, b)
  | Wc_add (a, b) | Wc_sub (a, b) | Wc_mul (a, b)
  | Wc_div (a, b) | Wc_mod (a, b) | Wc_ifnull (a, b)
  | Wc_nullif (a, b) ->
      check_expr_columns (check_expr_columns acc a) b
  | Wc_compare (_, a, b) ->
      check_expr_columns (check_expr_columns acc a) b
  | Wc_between (_, x, lo, hi) ->
      check_expr_columns
        (check_expr_columns (check_expr_columns acc x) lo)
        hi
  | Wc_in (_, x, items) ->
      List.fold_left check_expr_columns
        (check_expr_columns acc x) items
  | Wc_coalesce items ->
      List.fold_left check_expr_columns acc items

let rec validate_check_expr what table = function
  | Wc_real f ->
      validate_write_literal table what (`Real f)
  | Wc_text s ->
      validate_write_literal table what (`Text s)
  | Wc_column _ | Wc_null | Wc_int _ | Wc_blob _ | Wc_true
  | Wc_false ->
      ()
  | Wc_not e | Wc_is_null e | Wc_is_not_null e | Wc_neg e
  | Wc_abs e | Wc_length e | Wc_lower e | Wc_upper e
  | Wc_typeof e ->
      validate_check_expr what table e
  | Wc_and (a, b) | Wc_or (a, b) | Wc_like (_, a, b)
  | Wc_add (a, b) | Wc_sub (a, b) | Wc_mul (a, b)
  | Wc_div (a, b) | Wc_mod (a, b) | Wc_ifnull (a, b)
  | Wc_nullif (a, b) ->
      validate_check_expr what table a;
      validate_check_expr what table b
  | Wc_compare (_, a, b) ->
      validate_check_expr what table a;
      validate_check_expr what table b
  | Wc_between (_, x, lo, hi) ->
      validate_check_expr what table x;
      validate_check_expr what table lo;
      validate_check_expr what table hi
  | Wc_in (_, x, items) ->
      validate_check_expr what table x;
      List.iter (validate_check_expr what table) items
  | Wc_coalesce [] ->
      bad
        ("sqlite export refuses empty coalesce in " ^ what
         ^ " for table " ^ table)
  | Wc_coalesce items ->
      List.iter (validate_check_expr what table) items

let rec render_check_expr = function
  | Wc_column c -> quote_ident c
  | Wc_null -> "NULL"
  | Wc_int i -> Int64.to_string i
  | Wc_real f -> sql_real_literal f
  | Wc_text s -> sql_text_literal s
  | Wc_blob s -> sql_blob_literal s
  | Wc_true -> "TRUE"
  | Wc_false -> "FALSE"
  | Wc_not e -> "(NOT " ^ render_check_expr e ^ ")"
  | Wc_and (a, b) ->
      "(" ^ render_check_expr a ^ " AND "
      ^ render_check_expr b ^ ")"
  | Wc_or (a, b) ->
      "(" ^ render_check_expr a ^ " OR "
      ^ render_check_expr b ^ ")"
  | Wc_compare (op, a, b) ->
      let op =
        match op with
        | Wc_eq -> "=" | Wc_ne -> "<>" | Wc_lt -> "<"
        | Wc_le -> "<=" | Wc_gt -> ">" | Wc_ge -> ">="
        | Wc_is -> "IS" | Wc_is_not -> "IS NOT"
      in
      "(" ^ render_check_expr a ^ " " ^ op ^ " "
      ^ render_check_expr b ^ ")"
  | Wc_is_null e -> "(" ^ render_check_expr e ^ " IS NULL)"
  | Wc_is_not_null e ->
      "(" ^ render_check_expr e ^ " IS NOT NULL)"
  | Wc_between (neg, x, lo, hi) ->
      "(" ^ render_check_expr x
      ^ (if neg then " NOT BETWEEN " else " BETWEEN ")
      ^ render_check_expr lo ^ " AND "
      ^ render_check_expr hi ^ ")"
  | Wc_in (neg, x, items) ->
      "(" ^ render_check_expr x
      ^ (if neg then " NOT IN (" else " IN (")
      ^ String.concat ", " (List.map render_check_expr items)
      ^ "))"
  | Wc_like (neg, x, pat) ->
      "(" ^ render_check_expr x
      ^ (if neg then " NOT LIKE " else " LIKE ")
      ^ render_check_expr pat ^ ")"
  | Wc_add (a, b) -> render_binop "+" a b
  | Wc_sub (a, b) -> render_binop "-" a b
  | Wc_mul (a, b) -> render_binop "*" a b
  | Wc_div (a, b) -> render_binop "/" a b
  | Wc_mod (a, b) -> render_binop "%" a b
  | Wc_neg e -> "(- " ^ render_check_expr e ^ ")"
  | Wc_abs e -> "abs(" ^ render_check_expr e ^ ")"
  | Wc_length e -> "length(" ^ render_check_expr e ^ ")"
  | Wc_lower e -> "lower(" ^ render_check_expr e ^ ")"
  | Wc_upper e -> "upper(" ^ render_check_expr e ^ ")"
  | Wc_typeof e -> "typeof(" ^ render_check_expr e ^ ")"
  | Wc_coalesce items ->
      "coalesce("
      ^ String.concat ", " (List.map render_check_expr items)
      ^ ")"
  | Wc_ifnull (a, b) ->
      "ifnull(" ^ render_check_expr a ^ ", "
      ^ render_check_expr b ^ ")"
  | Wc_nullif (a, b) ->
      "nullif(" ^ render_check_expr a ^ ", "
      ^ render_check_expr b ^ ")"

and render_binop op a b =
  "(" ^ render_check_expr a ^ " " ^ op ^ " "
  ^ render_check_expr b ^ ")"

(* render one index key part (phase 60): a plain column,
   or [(expr) [COLLATE x] [DESC]] for an expression *)
let render_index_key_part key o =
  (match key with
   | Wik_column cname -> quote_ident cname
   | Wik_expr expr -> "(" ^ render_check_expr expr ^ ")")
  ^ render_key_order_suffix o

let render_fk_action = function
  | Wfk_no_action -> None
  | Wfk_restrict -> Some "RESTRICT"
  | Wfk_set_null -> Some "SET NULL"
  | Wfk_set_default -> Some "SET DEFAULT"
  | Wfk_cascade -> Some "CASCADE"

(* phase 62: defaults render nothing, keeping pre-62
   output byte-for-byte *)
let render_fk_match = function
  | Wfk_match_simple -> None
  | Wfk_match_full -> Some "MATCH FULL"

let render_fk_deferrable = function
  | Wfk_not_deferrable -> None
  | Wfk_deferrable -> Some "DEFERRABLE"
  | Wfk_deferrable_initially_immediate ->
      Some "DEFERRABLE INITIALLY IMMEDIATE"
  | Wfk_deferrable_initially_deferred ->
      Some "DEFERRABLE INITIALLY DEFERRED"

(* sqlite float-to-text shape (%!.15g): 15 significant
   digits, always a decimal point.  Digit ties at the
   15th place may differ from sqlite's exact renderer;
   this only feeds length/lower/upper/LIKE and text
   affinity inside CHECK evaluation. *)
let sqlite_float_text f =
  if Float.is_nan f then "NaN"
  else if f = Float.infinity then "Inf"
  else if f = Float.neg_infinity then "-Inf"
  else if f = 0.0 then
    if Int64.bits_of_float f < 0L then "-0.0" else "0.0"
  else begin
    let s = Printf.sprintf "%.15g" f in
    match String.index_opt s 'e' with
    | Some i ->
        let mantissa = String.sub s 0 i in
        let rest = String.sub s i (String.length s - i) in
        if contains_sub mantissa "." then s
        else mantissa ^ ".0" ^ rest
    | None -> if contains_sub s "." then s else s ^ ".0"
  end

(* numeric prefix parse, sqlite's arithmetic cast:
   leading whitespace, sign, digits/fraction/exponent
   prefix; no digits at all is integer 0 ('abc'+0 = 0,
   '1abc'+0 = 1, '1.5x'*2 = 3.0, '0x10'+0 = 0) *)
let parse_numeric_prefix s =
  let n = String.length s in
  let is_space c =
    c = ' ' || c = '\t' || c = '\n' || c = '\r'
    || c = '\x0b' || c = '\x0c'
  in
  let is_digit c = c >= '0' && c <= '9' in
  let i = ref 0 in
  while !i < n && is_space s.[!i] do incr i done;
  let start = !i in
  if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
  let int_digits = ref 0 in
  while !i < n && is_digit s.[!i] do
    incr i;
    incr int_digits
  done;
  let real_form = ref false in
  let frac_digits = ref 0 in
  if !i < n && s.[!i] = '.' then begin
    real_form := true;
    incr i;
    while !i < n && is_digit s.[!i] do
      incr i;
      incr frac_digits
    done
  end;
  if !int_digits = 0 && !frac_digits = 0 then `Int 0L
  else begin
    if !i < n && (s.[!i] = 'e' || s.[!i] = 'E') then begin
      let j = ref (!i + 1) in
      if !j < n && (s.[!j] = '+' || s.[!j] = '-') then
        incr j;
      let exp_digits = ref 0 in
      while !j < n && is_digit s.[!j] do
        incr j;
        incr exp_digits
      done;
      if !exp_digits > 0 then begin
        real_form := true;
        i := !j
      end
    end;
    let text = String.sub s start (!i - start) in
    if !real_form then `Float (float_of_string text)
    else
      match Int64.of_string_opt text with
      | Some v -> `Int v
      | None -> `Float (float_of_string text)
  end

(* operand of arithmetic / boolean conversion *)
let numeric_operand = function
  | WNull -> None
  | WInt i -> Some (`Int i)
  | WFloat f -> Some (`Float f)
  | WText s | WBlob s -> Some (parse_numeric_prefix s)

let value_truth = function
  | WNull -> None
  | WInt i -> Some (i <> 0L)
  | WFloat f -> Some (f <> 0.0)
  | WText s | WBlob s -> (
      match parse_numeric_prefix s with
      | `Int i -> Some (i <> 0L)
      | `Float f -> Some (f <> 0.0))

let bool_value = function
  | None -> WNull
  | Some b -> WInt (if b then 1L else 0L)

(* affinity conversions inside comparisons: numeric
   affinity parses text, text affinity renders numbers *)
let convert_numeric_affinity v =
  fst (apply_affinity Aff_numeric v)

let convert_text_affinity = function
  | WInt i -> WText (Int64.to_string i)
  | WFloat f -> WText (sqlite_float_text f)
  | v -> v

let is_numeric_affinity = function
  | Some (Aff_integer | Aff_real | Aff_numeric) -> true
  | _ -> false

(* sqlite comparison affinity rules: a numeric-affinity
   operand forces numeric affinity on the other unless
   it too is numeric; else a TEXT-affinity operand
   forces text affinity on an affinity-less other *)
let apply_comparison_affinity (a, aff_a) (b, aff_b) =
  if is_numeric_affinity aff_a && not (is_numeric_affinity aff_b)
  then (a, convert_numeric_affinity b)
  else if
    is_numeric_affinity aff_b && not (is_numeric_affinity aff_a)
  then (convert_numeric_affinity a, b)
  else if aff_a = Some Aff_text && aff_b = None then
    (a, convert_text_affinity b)
  else if aff_b = Some Aff_text && aff_a = None then
    (convert_text_affinity a, b)
  else (a, b)

(* affinity of the left operand applied to a BETWEEN
   bound / IN item / foreign-key child value *)
let apply_left_affinity aff v =
  if is_numeric_affinity aff then convert_numeric_affinity v
  else if aff = Some Aff_text then convert_text_affinity v
  else v

let utf8_codepoints s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then List.rev acc
    else
      let c = Char.code s.[i] in
      if c < 0x80 then go (i + 1) (c :: acc)
      else if c >= 0xc2 && c < 0xe0 && i + 1 < n then
        go (i + 2)
          ((((c land 0x1f) lsl 6)
            lor (Char.code s.[i + 1] land 0x3f))
           :: acc)
      else if c >= 0xe0 && c < 0xf0 && i + 2 < n then
        go (i + 3)
          ((((c land 0x0f) lsl 12)
            lor ((Char.code s.[i + 1] land 0x3f) lsl 6)
            lor (Char.code s.[i + 2] land 0x3f))
           :: acc)
      else if c >= 0xf0 && c < 0xf5 && i + 3 < n then
        go (i + 4)
          ((((c land 0x07) lsl 18)
            lor ((Char.code s.[i + 1] land 0x3f) lsl 12)
            lor ((Char.code s.[i + 2] land 0x3f) lsl 6)
            lor (Char.code s.[i + 3] land 0x3f))
           :: acc)
      else go (i + 1) (c :: acc)
  in
  Array.of_list (go 0 [])

(* sqlite LIKE: % any run, _ one character, ASCII
   case-insensitive, no escape character *)
let like_match value pattern =
  let v = utf8_codepoints value in
  let p = utf8_codepoints pattern in
  let lower_ascii c =
    if c >= 65 && c <= 90 then c + 32 else c
  in
  let nv = Array.length v and np = Array.length p in
  (* greedy wildcard match with % backtracking *)
  let rec go vi pi star_v star_p =
    if pi < np && p.(pi) = 37 (* % *) then
      go vi (pi + 1) vi pi
    else if
      vi < nv && pi < np
      && (p.(pi) = 95 (* _ *)
          || lower_ascii p.(pi) = lower_ascii v.(vi))
    then go (vi + 1) (pi + 1) star_v star_p
    else if pi = np && vi = nv then true
    else if star_p >= 0 && star_v < nv then
      go (star_v + 1) (star_p + 1) (star_v + 1) star_p
    else false
  in
  go 0 0 (-1) (-1)

let textify_value = function
  | WText s -> Some s
  | WInt i -> Some (Int64.to_string i)
  | WFloat f -> Some (sqlite_float_text f)
  | WNull | WBlob _ -> None

let ascii_case_map upper s =
  String.map
    (fun c ->
      if upper && c >= 'a' && c <= 'z' then
        Char.chr (Char.code c - 32)
      else if (not upper) && c >= 'A' && c <= 'Z' then
        Char.chr (Char.code c + 32)
      else c)
    s

(* CHECK evaluation.  [env] maps column name to
   (declared affinity, effective stored value).  The
   result carries the expression's affinity for
   comparison rules: only a bare column reference has
   one.  Evaluation errors sqlite would raise on
   insert (abs of the minimum integer) refuse the
   export by name. *)
let rec eval_check_expr what table env expr =
  let ev e = eval_check_expr what table env e in
  let plain v = (v, None) in
  match expr with
  | Wc_column c -> (
      match List.assoc_opt c env with
      | Some (aff, v) -> (v, Some aff)
      | None ->
          bad
            (Printf.sprintf
               "sqlite export %s on unknown column %s.%s"
               what table c))
  | Wc_null -> plain WNull
  | Wc_int i -> plain (WInt i)
  | Wc_real f -> plain (WFloat f)
  | Wc_text s -> plain (WText s)
  | Wc_blob s -> plain (WBlob s)
  | Wc_true -> plain (WInt 1L)
  | Wc_false -> plain (WInt 0L)
  | Wc_not e ->
      plain
        (bool_value
           (Option.map not (value_truth (fst (ev e)))))
  | Wc_and (a, b) ->
      let ta = value_truth (fst (ev a)) in
      let tb = value_truth (fst (ev b)) in
      plain
        (bool_value
           (match (ta, tb) with
            | Some false, _ | _, Some false -> Some false
            | Some true, Some true -> Some true
            | _ -> None))
  | Wc_or (a, b) ->
      let ta = value_truth (fst (ev a)) in
      let tb = value_truth (fst (ev b)) in
      plain
        (bool_value
           (match (ta, tb) with
            | Some true, _ | _, Some true -> Some true
            | Some false, Some false -> Some false
            | _ -> None))
  | Wc_compare (op, a, b) ->
      let va, vb = apply_comparison_affinity (ev a) (ev b) in
      plain
        (match (va, vb) with
         | WNull, WNull ->
             bool_value
               (match op with
                | Wc_is -> Some true
                | Wc_is_not -> Some false
                | _ -> None)
         | WNull, _ | _, WNull ->
             bool_value
               (match op with
                | Wc_is -> Some false
                | Wc_is_not -> Some true
                | _ -> None)
         | _ ->
             let c = compare_write_value va vb in
             bool_value
               (Some
                  (match op with
                   | Wc_eq | Wc_is -> c = 0
                   | Wc_ne | Wc_is_not -> c <> 0
                   | Wc_lt -> c < 0
                   | Wc_le -> c <= 0
                   | Wc_gt -> c > 0
                   | Wc_ge -> c >= 0)))
  | Wc_is_null e ->
      plain (bool_value (Some (fst (ev e) = WNull)))
  | Wc_is_not_null e ->
      plain (bool_value (Some (fst (ev e) <> WNull)))
  | Wc_between (neg, x, lo, hi) ->
      let vx, aff_x = ev x in
      let vlo = apply_left_affinity aff_x (fst (ev lo)) in
      let vhi = apply_left_affinity aff_x (fst (ev hi)) in
      let cmp a b =
        match (a, b) with
        | WNull, _ | _, WNull -> None
        | _ -> Some (compare_write_value a b)
      in
      let ge = Option.map (fun c -> c >= 0) (cmp vx vlo) in
      let le = Option.map (fun c -> c <= 0) (cmp vx vhi) in
      let result =
        match (ge, le) with
        | Some false, _ | _, Some false -> Some false
        | Some true, Some true -> Some true
        | _ -> None
      in
      plain
        (bool_value
           (if neg then Option.map not result else result))
  | Wc_in (neg, x, items) ->
      if items = [] then
        plain (WInt (if neg then 1L else 0L))
      else begin
        let vx, aff_x = ev x in
        let values =
          List.map
            (fun item ->
              apply_left_affinity aff_x (fst (ev item)))
            items
        in
        let found =
          vx <> WNull
          && List.exists
               (fun v ->
                 v <> WNull && compare_write_value vx v = 0)
               values
        in
        let result =
          if found then Some true
          else if
            vx = WNull || List.exists (fun v -> v = WNull) values
          then None
          else Some false
        in
        plain
          (bool_value
             (if neg then Option.map not result else result))
      end
  | Wc_like (neg, x, pat) ->
      let vx = fst (ev x) and vp = fst (ev pat) in
      plain
        (match (vx, vp) with
         | WNull, _ | _, WNull -> WNull
         | WBlob _, _ | _, WBlob _ ->
             WInt (if neg then 1L else 0L)
         | _ -> (
             match (textify_value vx, textify_value vp) with
             | Some s, Some p ->
                 let m = like_match s p in
                 WInt (if m <> neg then 1L else 0L)
             | _ -> WNull))
  | Wc_add (a, b) -> plain (eval_arith table `Add (fst (ev a)) (fst (ev b)))
  | Wc_sub (a, b) -> plain (eval_arith table `Sub (fst (ev a)) (fst (ev b)))
  | Wc_mul (a, b) -> plain (eval_arith table `Mul (fst (ev a)) (fst (ev b)))
  | Wc_div (a, b) -> plain (eval_arith table `Div (fst (ev a)) (fst (ev b)))
  | Wc_mod (a, b) -> plain (eval_arith table `Mod (fst (ev a)) (fst (ev b)))
  | Wc_neg e -> (
      plain
        (match numeric_operand (fst (ev e)) with
         | None -> WNull
         | Some (`Int i) ->
             if i = Int64.min_int then
               WFloat (-. Int64.to_float i)
             else WInt (Int64.neg i)
         | Some (`Float f) -> float_result (-.f)))
  | Wc_abs e -> (
      plain
        (match fst (ev e) with
         | WNull -> WNull
         | WInt i ->
             if i = Int64.min_int then
               bad
                 ("sqlite export " ^ what
                  ^ " evaluation error (integer overflow \
                     in abs) for table " ^ table)
             else WInt (Int64.abs i)
         | WFloat f -> WFloat (Float.abs f)
         | WText s | WBlob s ->
             (* text/blob abs converts to real *)
             let f =
               match parse_numeric_prefix s with
               | `Int i -> Int64.to_float i
               | `Float f -> f
             in
             WFloat (Float.abs f)))
  | Wc_length e -> (
      plain
        (match fst (ev e) with
         | WNull -> WNull
         | WBlob s -> WInt (Int64.of_int (String.length s))
         | WText s ->
             WInt
               (Int64.of_int
                  (Array.length (utf8_codepoints s)))
         | WInt i ->
             WInt
               (Int64.of_int
                  (String.length (Int64.to_string i)))
         | WFloat f ->
             WInt
               (Int64.of_int
                  (String.length (sqlite_float_text f)))))
  | Wc_lower e -> plain (eval_case_map false (fst (ev e)))
  | Wc_upper e -> plain (eval_case_map true (fst (ev e)))
  | Wc_typeof e ->
      plain
        (WText
           (match fst (ev e) with
            | WNull -> "null"
            | WInt _ -> "integer"
            | WFloat _ -> "real"
            | WText _ -> "text"
            | WBlob _ -> "blob"))
  | Wc_coalesce items ->
      let rec go = function
        | [] -> WNull
        | item :: rest ->
            let v = fst (ev item) in
            if v = WNull then go rest else v
      in
      plain (go items)
  | Wc_ifnull (a, b) ->
      let va = fst (ev a) in
      plain (if va = WNull then fst (ev b) else va)
  | Wc_nullif (a, b) ->
      (* no affinity in nullif, as sqlite evaluates it *)
      let va = fst (ev a) and vb = fst (ev b) in
      plain
        (if
           va <> WNull && vb <> WNull
           && compare_write_value va vb = 0
         then WNull
         else va)

and float_result f = if Float.is_nan f then WNull else WFloat f

and eval_case_map upper = function
  | WNull -> WNull
  | WBlob s -> WText (ascii_case_map upper s)
  | v -> (
      match textify_value v with
      | Some s -> WText (ascii_case_map upper s)
      | None -> WNull)

and eval_arith _table op a b =
  match (numeric_operand a, numeric_operand b) with
  | None, _ | _, None -> WNull
  | Some x, Some y -> (
      let to_float = function
        | `Int i -> Int64.to_float i
        | `Float f -> f
      in
      match (op, x, y) with
      | `Mod, _, _ ->
          let cast_int = function
            | `Int i -> i
            | `Float f ->
                if Float.is_nan f then 0L
                else if f >= 9223372036854775808.0 then
                  Int64.max_int
                else if f < -9223372036854775808.0 then
                  Int64.min_int
                else Int64.of_float f
          in
          let xi = cast_int x and yi = cast_int y in
          if yi = 0L then WNull
          else
            let r =
              if xi = Int64.min_int && yi = -1L then 0L
              else Int64.rem xi yi
            in
            (match (x, y) with
             | `Int _, `Int _ -> WInt r
             | _ -> WFloat (Int64.to_float r))
      | `Div, _, `Int 0L -> WNull
      | `Div, _, `Float f when f = 0.0 -> WNull
      | `Div, `Int xi, `Int yi ->
          if xi = Int64.min_int && yi = -1L then
            WFloat (-. Int64.to_float xi)
          else WInt (Int64.div xi yi)
      | (`Add | `Sub | `Mul), `Int xi, `Int yi ->
          (* integer overflow promotes to real, as sqlite *)
          let overflow, result =
            match op with
            | `Add ->
                ( (yi > 0L && xi > Int64.sub Int64.max_int yi)
                  || (yi < 0L
                      && xi < Int64.sub Int64.min_int yi),
                  Int64.add xi yi )
            | `Sub ->
                ( (yi < 0L && xi > Int64.add Int64.max_int yi)
                  || (yi > 0L
                      && xi < Int64.add Int64.min_int yi),
                  Int64.sub xi yi )
            | _ ->
                let r = Int64.mul xi yi in
                ( xi <> 0L && Int64.div r xi <> yi
                  || xi = -1L && yi = Int64.min_int
                  || yi = -1L && xi = Int64.min_int,
                  r )
          in
          if overflow then
            float_result
              (match op with
               | `Add -> to_float x +. to_float y
               | `Sub -> to_float x -. to_float y
               | _ -> to_float x *. to_float y)
          else WInt result
      | _ ->
          float_result
            (match op with
             | `Add -> to_float x +. to_float y
             | `Sub -> to_float x -. to_float y
             | `Mul -> to_float x *. to_float y
             | `Div -> to_float x /. to_float y
             | `Mod -> 0.0))

(* ---- FTS5 virtual-table export (phase 66) ----

   The writer synthesizes one FTS5 segment (segid 1,
   level 0) from the logical rows: term entries sorted
   by term bytes ('0' ^ token for the main index,
   chr (0x31 + position) ^ prefix for a prefix index
   -- the lead byte is the index number, not the
   prefix length; phase 68 corrected the phase-66
   length-based lead, which only coincided for
   prefix='2 3'), packed into segment leaves of about
   4050 bytes split between terms; a doclist longer
   than one leaf body splits across leaves with
   completion/fresh regions like sqlite's own
   (phase 76, see fts_build_segment), and a doclist
   spanning at least five leaves gets a doclist
   index interior page (phase 134).
   Leaf format, structure/averages records, docsize
   and _idx rows replicate the state sqlite reaches
   after one insert transaction / one rebuild:
   _data row 1 = averages (varint nDoc, then per
   column varint total tokens; empty blob when no
   documents), row 10 = structure (4-byte cookie 0,
   varint nLevel, nSegment, nMerge = leaf count,
   then per level varint 0, varint nSegmentInLevel,
   per segment varint segid, 1, pgnoLast), segment
   leaves at rowid (segid lsl 37) lor pgno, doclist
   index pages at (segid lsl 37) lor (1 lsl 36) lor
   start leaf, _idx (segid, first term of leaf or
   '' for the first, 2 * pgno + 1 when that leaf
   has a doclist index page), _docsize sz =
   per-column token counts
   as varints (UNINDEXED columns 0), _config
   version = 4.  No documents with tokens means no
   segment at all (structure nLevel 0), exactly the
   empty-table state.  Automerge/usermerge config is
   not carried: the exported table has sqlite's
   defaults. *)

(* signed sqlite varint (rowid deltas can be negative) *)
let fts_varint_encode v =
  let buf = Buffer.create 9 in
  if v >= 0L && v < 0x0100000000000000L then begin
    if v = 0L then Buffer.add_char buf '\000'
    else begin
      let groups = ref [] in
      let x = ref v in
      while !x > 0L do
        groups :=
          Int64.to_int (Int64.logand !x 0x7fL) :: !groups;
        x := Int64.shift_right_logical !x 7
      done;
      let last = List.length !groups - 1 in
      List.iteri
        (fun i g ->
          Buffer.add_char buf
            (Char.chr (if i = last then g else g lor 0x80)))
        !groups
    end
  end
  else begin
    (* 9-byte form: eight 7-bit groups, then the low
       byte whole *)
    let hi = Int64.shift_right_logical v 8 in
    for k = 7 downto 0 do
      Buffer.add_char buf
        (Char.chr
           (Int64.to_int
              (Int64.logand
                 (Int64.shift_right_logical hi (7 * k))
                 0x7fL)
            lor 0x80))
    done;
    Buffer.add_char buf
      (Char.chr (Int64.to_int (Int64.logand v 0xffL)))
  end;
  Buffer.contents buf

let fts_varint_len v = String.length (fts_varint_encode v)

(* unicode61 classification and folding tables, derived
   by differential probe against sqlite 3.45.1
   fts5vocab (phase 66): every codepoint
   0x20..0x2FFFF was indexed as q<cp>q under
   remove_diacritics 0/1/2 and the resulting term
   recorded.  Token ranges are where the codepoint
   joins a token; fold runs map cp -> cp+delta over
   [lo,hi].  Codepoints >= 0x30000 are token
   characters except the tags/variation plane
   0xE0000..0xE0FFF (probed); invalid 5/6-byte UTF-8
   sequences are separators here where sqlite's
   permissive decoder makes them token characters
   (documented bound, valid UTF-8 unaffected). *)
let fts_token_ranges =
  [|
    (0x30,0x39); (0x41,0x5a); (0x61,0x7a); (0xaa,0xaa); (0xb2,0xb3); (0xb5,0xb5);
    (0xb9,0xba); (0xbc,0xbe); (0xc0,0xd6); (0xd8,0xf6); (0xf8,0x2c1); (0x2c6,0x2d1);
    (0x2e0,0x2e4); (0x2ec,0x2ec); (0x2ee,0x2ee); (0x300,0x304); (0x306,0x30c); (0x30f,0x30f);
    (0x311,0x311); (0x31b,0x31b); (0x323,0x328); (0x32d,0x32e); (0x330,0x331); (0x370,0x374);
    (0x376,0x37d); (0x37f,0x383); (0x386,0x386); (0x388,0x3f5); (0x3f7,0x481); (0x48a,0x559);
    (0x560,0x588); (0x58b,0x58e); (0x590,0x590); (0x5c8,0x5f2); (0x5f5,0x5ff); (0x605,0x605);
    (0x61c,0x61d); (0x620,0x64a); (0x660,0x669); (0x66e,0x66f); (0x671,0x6d3); (0x6d5,0x6d5);
    (0x6e5,0x6e6); (0x6ee,0x6fc); (0x6ff,0x6ff); (0x70e,0x70e); (0x710,0x710); (0x712,0x72f);
    (0x74b,0x7a5); (0x7b1,0x7ea); (0x7f4,0x7f5); (0x7fa,0x815); (0x81a,0x81a); (0x824,0x824);
    (0x828,0x828); (0x82e,0x82f); (0x83f,0x858); (0x85c,0x85d); (0x85f,0x8e3); (0x8ff,0x8ff);
    (0x904,0x939); (0x93d,0x93d); (0x950,0x950); (0x958,0x961); (0x966,0x96f); (0x971,0x980);
    (0x984,0x9bb); (0x9bd,0x9bd); (0x9c5,0x9c6); (0x9c9,0x9ca); (0x9ce,0x9d6); (0x9d8,0x9e1);
    (0x9e4,0x9f1); (0x9f4,0x9f9); (0x9fc,0xa00); (0xa04,0xa3b); (0xa3d,0xa3d); (0xa43,0xa46);
    (0xa49,0xa4a); (0xa4e,0xa50); (0xa52,0xa6f); (0xa72,0xa74); (0xa76,0xa80); (0xa84,0xabb);
    (0xabd,0xabd); (0xac6,0xac6); (0xaca,0xaca); (0xace,0xae1); (0xae4,0xaef); (0xaf2,0xb00);
    (0xb04,0xb3b); (0xb3d,0xb3d); (0xb45,0xb46); (0xb49,0xb4a); (0xb4e,0xb55); (0xb58,0xb61);
    (0xb64,0xb6f); (0xb71,0xb81); (0xb83,0xbbd); (0xbc3,0xbc5); (0xbc9,0xbc9); (0xbce,0xbd6);
    (0xbd8,0xbf2); (0xbfb,0xc00); (0xc04,0xc3d); (0xc45,0xc45); (0xc49,0xc49); (0xc4e,0xc54);
    (0xc57,0xc61); (0xc64,0xc7e); (0xc80,0xc81); (0xc84,0xcbb); (0xcbd,0xcbd); (0xcc5,0xcc5);
    (0xcc9,0xcc9); (0xcce,0xcd4); (0xcd7,0xce1); (0xce4,0xd01); (0xd04,0xd3d); (0xd45,0xd45);
    (0xd49,0xd49); (0xd4e,0xd56); (0xd58,0xd61); (0xd64,0xd78); (0xd7a,0xd81); (0xd84,0xdc9);
    (0xdcb,0xdce); (0xdd5,0xdd5); (0xdd7,0xdd7); (0xde0,0xdf1); (0xdf5,0xe30); (0xe32,0xe33);
    (0xe3b,0xe3e); (0xe40,0xe46); (0xe50,0xe59); (0xe5c,0xeb0); (0xeb2,0xeb3); (0xeba,0xeba);
    (0xebd,0xec7); (0xece,0xf00); (0xf20,0xf33); (0xf40,0xf70); (0xf88,0xf8c); (0xf98,0xf98);
    (0xfbd,0xfbd); (0xfcd,0xfcd); (0xfdb,0x102a); (0x103f,0x1049); (0x1050,0x1055); (0x105a,0x105d);
    (0x1061,0x1061); (0x1065,0x1066); (0x106e,0x1070); (0x1075,0x1081); (0x108e,0x108e); (0x1090,0x1099);
    (0x10a0,0x10fa); (0x10fc,0x135c); (0x1369,0x138f); (0x139a,0x13ff); (0x1401,0x166c); (0x166f,0x167f);
    (0x1681,0x169a); (0x169d,0x16ea); (0x16ee,0x1711); (0x1715,0x1731); (0x1737,0x1751); (0x1754,0x1771);
    (0x1774,0x17b3); (0x17d7,0x17d7); (0x17dc,0x17dc); (0x17de,0x17ff); (0x180f,0x18a8); (0x18aa,0x191f);
    (0x192c,0x192f); (0x193c,0x193f); (0x1941,0x1943); (0x1946,0x19af); (0x19c1,0x19c7); (0x19ca,0x19dd);
    (0x1a00,0x1a16); (0x1a1c,0x1a1d); (0x1a20,0x1a54); (0x1a5f,0x1a5f); (0x1a7d,0x1a7e); (0x1a80,0x1a9f);
    (0x1aa7,0x1aa7); (0x1aae,0x1aff); (0x1b05,0x1b33); (0x1b45,0x1b59); (0x1b7d,0x1b7f); (0x1b83,0x1ba0);
    (0x1bae,0x1be5); (0x1bf4,0x1bfb); (0x1c00,0x1c23); (0x1c38,0x1c3a); (0x1c40,0x1c7d); (0x1c80,0x1cbf);
    (0x1cc8,0x1ccf); (0x1ce9,0x1cec); (0x1cee,0x1cf1); (0x1cf5,0x1dbf); (0x1de7,0x1dfb); (0x1e00,0x1fbc);
    (0x1fbe,0x1fbe); (0x1fc2,0x1fcc); (0x1fd0,0x1fdc); (0x1fe0,0x1fec); (0x1ff0,0x1ffc); (0x1fff,0x1fff);
    (0x2065,0x2069); (0x2070,0x2079); (0x207f,0x2089); (0x208f,0x209f); (0x20ba,0x20cf); (0x20f1,0x20ff);
    (0x2102,0x2102); (0x2107,0x2107); (0x210a,0x2113); (0x2115,0x2115); (0x2119,0x211d); (0x2124,0x2124);
    (0x2126,0x2126); (0x2128,0x2128); (0x212a,0x212d); (0x212f,0x2139); (0x213c,0x213f); (0x2145,0x2149);
    (0x214e,0x214e); (0x2150,0x218f); (0x23f4,0x23ff); (0x2427,0x243f); (0x244b,0x249b); (0x24ea,0x24ff);
    (0x2700,0x2700); (0x2776,0x2793); (0x2b4d,0x2b4f); (0x2b5a,0x2ce4); (0x2ceb,0x2cee); (0x2cf2,0x2cf8);
    (0x2cfd,0x2cfd); (0x2d00,0x2d6f); (0x2d71,0x2d7e); (0x2d80,0x2ddf); (0x2e2f,0x2e2f); (0x2e3c,0x2e7f);
    (0x2e9a,0x2e9a); (0x2ef4,0x2eff); (0x2fd6,0x2fef); (0x2ffc,0x2fff); (0x3005,0x3007); (0x3021,0x3029);
    (0x3031,0x3035); (0x3038,0x303c); (0x3040,0x3098); (0x309d,0x309f); (0x30a1,0x30fa); (0x30fc,0x318f);
    (0x3192,0x3195); (0x31a0,0x31bf); (0x31e4,0x31ff); (0x321f,0x3229); (0x3248,0x324f); (0x3251,0x325f);
    (0x3280,0x3289); (0x32b1,0x32bf); (0x32ff,0x32ff); (0x3400,0x4dbf); (0x4e00,0xa48f); (0xa4c7,0xa4fd);
    (0xa500,0xa60c); (0xa610,0xa66e); (0xa67f,0xa69e); (0xa6a0,0xa6ef); (0xa6f8,0xa6ff); (0xa717,0xa71f);
    (0xa722,0xa788); (0xa78b,0xa801); (0xa803,0xa805); (0xa807,0xa80a); (0xa80c,0xa822); (0xa82c,0xa835);
    (0xa83a,0xa873); (0xa878,0xa87f); (0xa882,0xa8b3); (0xa8c5,0xa8cd); (0xa8d0,0xa8df); (0xa8f2,0xa8f7);
    (0xa8fb,0xa925); (0xa930,0xa946); (0xa954,0xa95e); (0xa960,0xa97f); (0xa984,0xa9b2); (0xa9ce,0xa9dd);
    (0xa9e0,0xaa28); (0xaa37,0xaa42); (0xaa44,0xaa4b); (0xaa4e,0xaa5b); (0xaa60,0xaa76); (0xaa7a,0xaa7a);
    (0xaa7c,0xaaaf); (0xaab1,0xaab1); (0xaab5,0xaab6); (0xaab9,0xaabd); (0xaac0,0xaac0); (0xaac2,0xaadd);
    (0xaae0,0xaaea); (0xaaf2,0xaaf4); (0xaaf7,0xabe2); (0xabee,0xd7ff); (0xe000,0xfb1d); (0xfb1f,0xfb28);
    (0xfb2a,0xfbb1); (0xfbc2,0xfd3d); (0xfd40,0xfdfb); (0xfdfe,0xfdff); (0xfe1a,0xfe1f); (0xfe27,0xfe2f);
    (0xfe53,0xfe53); (0xfe67,0xfe67); (0xfe6c,0xfefe); (0xff00,0xff00); (0xff10,0xff19); (0xff21,0xff3a);
    (0xff41,0xff5a); (0xff66,0xffdf); (0xffe7,0xffe7); (0xffef,0xfff8); (0x10000,0x100ff); (0x10103,0x10136);
    (0x10140,0x10178); (0x1018a,0x1018f); (0x1019c,0x101cf); (0x101fe,0x1039e); (0x103a0,0x103cf); (0x103d1,0x10856);
    (0x10858,0x1091e); (0x10920,0x1093e); (0x10940,0x10a00); (0x10a04,0x10a04); (0x10a07,0x10a0b); (0x10a10,0x10a37);
    (0x10a3b,0x10a3e); (0x10a40,0x10a4f); (0x10a59,0x10a7e); (0x10a80,0x10b38); (0x10b40,0x10fff); (0x11003,0x11037);
    (0x1104e,0x1107f); (0x11083,0x110af); (0x110c2,0x110ff); (0x11103,0x11126); (0x11135,0x1113f); (0x11144,0x1117f);
    (0x11183,0x111b2); (0x111c1,0x111c4); (0x111c9,0x116aa); (0x116b8,0x1246f); (0x12474,0x16f50); (0x16f7f,0x16f8e);
    (0x16f93,0x1cfff); (0x1d0f6,0x1d0ff); (0x1d127,0x1d128); (0x1d1de,0x1d1ff); (0x1d246,0x1d2ff); (0x1d357,0x1d6c0);
    (0x1d6c2,0x1d6da); (0x1d6dc,0x1d6fa); (0x1d6fc,0x1d714); (0x1d716,0x1d734); (0x1d736,0x1d74e); (0x1d750,0x1d76e);
    (0x1d770,0x1d788); (0x1d78a,0x1d7a8); (0x1d7aa,0x1d7c2); (0x1d7c4,0x1eeef); (0x1eef2,0x1efff); (0x1f02c,0x1f02f);
    (0x1f094,0x1f09f); (0x1f0af,0x1f0b0); (0x1f0bf,0x1f0c0); (0x1f0d0,0x1f0d0); (0x1f0e0,0x1f10f); (0x1f12f,0x1f12f);
    (0x1f16c,0x1f16f); (0x1f19b,0x1f1e5); (0x1f203,0x1f20f); (0x1f23b,0x1f23f); (0x1f249,0x1f24f); (0x1f252,0x1f2ff);
    (0x1f321,0x1f32f); (0x1f336,0x1f336); (0x1f37d,0x1f37f); (0x1f394,0x1f39f); (0x1f3c5,0x1f3c5); (0x1f3cb,0x1f3df);
    (0x1f3f1,0x1f3ff); (0x1f43f,0x1f43f); (0x1f441,0x1f441); (0x1f4f8,0x1f4f8); (0x1f4fd,0x1f4ff); (0x1f53e,0x1f53f);
    (0x1f544,0x1f54f); (0x1f568,0x1f5fa); (0x1f641,0x1f644); (0x1f650,0x1f67f); (0x1f6c6,0x1f6ff); (0x1f774,0x2ffff) |]
let fts_dropped_marks =
  [|
    0x300; 0x301; 0x302; 0x303; 0x304; 0x306;
    0x307; 0x308; 0x309; 0x30a; 0x30b; 0x30c;
    0x30f; 0x311; 0x31b; 0x323; 0x324; 0x325;
    0x326; 0x327; 0x328; 0x32d; 0x32e; 0x330;
    0x331 |]
let fts_fold_rd0 =
  [|
    (0x41,0x5a,32); (0xb5,0xb5,775); (0xc0,0xd6,32); (0xd8,0xde,32); (0x100,0x100,1); (0x102,0x102,1);
    (0x104,0x104,1); (0x106,0x106,1); (0x108,0x108,1); (0x10a,0x10a,1); (0x10c,0x10c,1); (0x10e,0x10e,1);
    (0x110,0x110,1); (0x112,0x112,1); (0x114,0x114,1); (0x116,0x116,1); (0x118,0x118,1); (0x11a,0x11a,1);
    (0x11c,0x11c,1); (0x11e,0x11e,1); (0x120,0x120,1); (0x122,0x122,1); (0x124,0x124,1); (0x126,0x126,1);
    (0x128,0x128,1); (0x12a,0x12a,1); (0x12c,0x12c,1); (0x12e,0x12e,1); (0x132,0x132,1); (0x134,0x134,1);
    (0x136,0x136,1); (0x139,0x139,1); (0x13b,0x13b,1); (0x13d,0x13d,1); (0x13f,0x13f,1); (0x141,0x141,1);
    (0x143,0x143,1); (0x145,0x145,1); (0x147,0x147,1); (0x14a,0x14a,1); (0x14c,0x14c,1); (0x14e,0x14e,1);
    (0x150,0x150,1); (0x152,0x152,1); (0x154,0x154,1); (0x156,0x156,1); (0x158,0x158,1); (0x15a,0x15a,1);
    (0x15c,0x15c,1); (0x15e,0x15e,1); (0x160,0x160,1); (0x162,0x162,1); (0x164,0x164,1); (0x166,0x166,1);
    (0x168,0x168,1); (0x16a,0x16a,1); (0x16c,0x16c,1); (0x16e,0x16e,1); (0x170,0x170,1); (0x172,0x172,1);
    (0x174,0x174,1); (0x176,0x176,1); (0x178,0x178,-121); (0x179,0x179,1); (0x17b,0x17b,1); (0x17d,0x17d,1);
    (0x17f,0x17f,-268); (0x181,0x181,210); (0x182,0x182,1); (0x184,0x184,1); (0x186,0x186,206); (0x187,0x187,1);
    (0x189,0x18a,205); (0x18b,0x18b,1); (0x18e,0x18e,79); (0x18f,0x18f,202); (0x190,0x190,203); (0x191,0x191,1);
    (0x193,0x193,205); (0x194,0x194,207); (0x196,0x196,211); (0x197,0x197,209); (0x198,0x198,1); (0x19c,0x19c,211);
    (0x19d,0x19d,213); (0x19f,0x19f,214); (0x1a0,0x1a0,1); (0x1a2,0x1a2,1); (0x1a4,0x1a4,1); (0x1a6,0x1a6,218);
    (0x1a7,0x1a7,1); (0x1a9,0x1a9,218); (0x1ac,0x1ac,1); (0x1ae,0x1ae,218); (0x1af,0x1af,1); (0x1b1,0x1b2,217);
    (0x1b3,0x1b3,1); (0x1b5,0x1b5,1); (0x1b7,0x1b7,219); (0x1b8,0x1b8,1); (0x1bc,0x1bc,1); (0x1c4,0x1c4,2);
    (0x1c5,0x1c5,1); (0x1c7,0x1c7,2); (0x1c8,0x1c8,1); (0x1ca,0x1ca,2); (0x1cb,0x1cb,1); (0x1cd,0x1cd,1);
    (0x1cf,0x1cf,1); (0x1d1,0x1d1,1); (0x1d3,0x1d3,1); (0x1d5,0x1d5,1); (0x1d7,0x1d7,1); (0x1d9,0x1d9,1);
    (0x1db,0x1db,1); (0x1de,0x1de,1); (0x1e0,0x1e0,1); (0x1e2,0x1e2,1); (0x1e4,0x1e4,1); (0x1e6,0x1e6,1);
    (0x1e8,0x1e8,1); (0x1ea,0x1ea,1); (0x1ec,0x1ec,1); (0x1ee,0x1ee,1); (0x1f1,0x1f1,2); (0x1f2,0x1f2,1);
    (0x1f4,0x1f4,1); (0x1f6,0x1f6,-97); (0x1f7,0x1f7,-56); (0x1f8,0x1f8,1); (0x1fa,0x1fa,1); (0x1fc,0x1fc,1);
    (0x1fe,0x1fe,1); (0x200,0x200,1); (0x202,0x202,1); (0x204,0x204,1); (0x206,0x206,1); (0x208,0x208,1);
    (0x20a,0x20a,1); (0x20c,0x20c,1); (0x20e,0x20e,1); (0x210,0x210,1); (0x212,0x212,1); (0x214,0x214,1);
    (0x216,0x216,1); (0x218,0x218,1); (0x21a,0x21a,1); (0x21c,0x21c,1); (0x21e,0x21e,1); (0x220,0x220,-130);
    (0x222,0x222,1); (0x224,0x224,1); (0x226,0x226,1); (0x228,0x228,1); (0x22a,0x22a,1); (0x22c,0x22c,1);
    (0x22e,0x22e,1); (0x230,0x230,1); (0x232,0x232,1); (0x23a,0x23a,10795); (0x23b,0x23b,1); (0x23d,0x23d,-163);
    (0x23e,0x23e,10792); (0x241,0x241,1); (0x243,0x243,-195); (0x244,0x244,69); (0x245,0x245,71); (0x246,0x246,1);
    (0x248,0x248,1); (0x24a,0x24a,1); (0x24c,0x24c,1); (0x24e,0x24e,1); (0x370,0x370,1); (0x372,0x372,1);
    (0x376,0x376,1); (0x386,0x386,38); (0x388,0x38a,37); (0x38c,0x38c,64); (0x38e,0x38f,63); (0x391,0x3a1,32);
    (0x3a3,0x3ab,32); (0x3c2,0x3c2,1); (0x3cf,0x3cf,8); (0x3d0,0x3d0,-30); (0x3d1,0x3d1,-25); (0x3d5,0x3d5,-15);
    (0x3d6,0x3d6,-22); (0x3d8,0x3d8,1); (0x3da,0x3da,1); (0x3dc,0x3dc,1); (0x3de,0x3de,1); (0x3e0,0x3e0,1);
    (0x3e2,0x3e2,1); (0x3e4,0x3e4,1); (0x3e6,0x3e6,1); (0x3e8,0x3e8,1); (0x3ea,0x3ea,1); (0x3ec,0x3ec,1);
    (0x3ee,0x3ee,1); (0x3f0,0x3f0,-54); (0x3f1,0x3f1,-48); (0x3f4,0x3f4,-60); (0x3f5,0x3f5,-64); (0x3f7,0x3f7,1);
    (0x3f9,0x3f9,-7); (0x3fa,0x3fa,1); (0x3fd,0x3ff,-130); (0x400,0x40f,80); (0x410,0x42f,32); (0x460,0x460,1);
    (0x462,0x462,1); (0x464,0x464,1); (0x466,0x466,1); (0x468,0x468,1); (0x46a,0x46a,1); (0x46c,0x46c,1);
    (0x46e,0x46e,1); (0x470,0x470,1); (0x472,0x472,1); (0x474,0x474,1); (0x476,0x476,1); (0x478,0x478,1);
    (0x47a,0x47a,1); (0x47c,0x47c,1); (0x47e,0x47e,1); (0x480,0x480,1); (0x48a,0x48a,1); (0x48c,0x48c,1);
    (0x48e,0x48e,1); (0x490,0x490,1); (0x492,0x492,1); (0x494,0x494,1); (0x496,0x496,1); (0x498,0x498,1);
    (0x49a,0x49a,1); (0x49c,0x49c,1); (0x49e,0x49e,1); (0x4a0,0x4a0,1); (0x4a2,0x4a2,1); (0x4a4,0x4a4,1);
    (0x4a6,0x4a6,1); (0x4a8,0x4a8,1); (0x4aa,0x4aa,1); (0x4ac,0x4ac,1); (0x4ae,0x4ae,1); (0x4b0,0x4b0,1);
    (0x4b2,0x4b2,1); (0x4b4,0x4b4,1); (0x4b6,0x4b6,1); (0x4b8,0x4b8,1); (0x4ba,0x4ba,1); (0x4bc,0x4bc,1);
    (0x4be,0x4be,1); (0x4c0,0x4c0,15); (0x4c1,0x4c1,1); (0x4c3,0x4c3,1); (0x4c5,0x4c5,1); (0x4c7,0x4c7,1);
    (0x4c9,0x4c9,1); (0x4cb,0x4cb,1); (0x4cd,0x4cd,1); (0x4d0,0x4d0,1); (0x4d2,0x4d2,1); (0x4d4,0x4d4,1);
    (0x4d6,0x4d6,1); (0x4d8,0x4d8,1); (0x4da,0x4da,1); (0x4dc,0x4dc,1); (0x4de,0x4de,1); (0x4e0,0x4e0,1);
    (0x4e2,0x4e2,1); (0x4e4,0x4e4,1); (0x4e6,0x4e6,1); (0x4e8,0x4e8,1); (0x4ea,0x4ea,1); (0x4ec,0x4ec,1);
    (0x4ee,0x4ee,1); (0x4f0,0x4f0,1); (0x4f2,0x4f2,1); (0x4f4,0x4f4,1); (0x4f6,0x4f6,1); (0x4f8,0x4f8,1);
    (0x4fa,0x4fa,1); (0x4fc,0x4fc,1); (0x4fe,0x4fe,1); (0x500,0x500,1); (0x502,0x502,1); (0x504,0x504,1);
    (0x506,0x506,1); (0x508,0x508,1); (0x50a,0x50a,1); (0x50c,0x50c,1); (0x50e,0x50e,1); (0x510,0x510,1);
    (0x512,0x512,1); (0x514,0x514,1); (0x516,0x516,1); (0x518,0x518,1); (0x51a,0x51a,1); (0x51c,0x51c,1);
    (0x51e,0x51e,1); (0x520,0x520,1); (0x522,0x522,1); (0x524,0x524,1); (0x526,0x526,1); (0x531,0x556,48);
    (0x10a0,0x10c5,7264); (0x10c7,0x10c7,7264); (0x10cd,0x10cd,7264); (0x1e00,0x1e00,1); (0x1e02,0x1e02,1); (0x1e04,0x1e04,1);
    (0x1e06,0x1e06,1); (0x1e08,0x1e08,1); (0x1e0a,0x1e0a,1); (0x1e0c,0x1e0c,1); (0x1e0e,0x1e0e,1); (0x1e10,0x1e10,1);
    (0x1e12,0x1e12,1); (0x1e14,0x1e14,1); (0x1e16,0x1e16,1); (0x1e18,0x1e18,1); (0x1e1a,0x1e1a,1); (0x1e1c,0x1e1c,1);
    (0x1e1e,0x1e1e,1); (0x1e20,0x1e20,1); (0x1e22,0x1e22,1); (0x1e24,0x1e24,1); (0x1e26,0x1e26,1); (0x1e28,0x1e28,1);
    (0x1e2a,0x1e2a,1); (0x1e2c,0x1e2c,1); (0x1e2e,0x1e2e,1); (0x1e30,0x1e30,1); (0x1e32,0x1e32,1); (0x1e34,0x1e34,1);
    (0x1e36,0x1e36,1); (0x1e38,0x1e38,1); (0x1e3a,0x1e3a,1); (0x1e3c,0x1e3c,1); (0x1e3e,0x1e3e,1); (0x1e40,0x1e40,1);
    (0x1e42,0x1e42,1); (0x1e44,0x1e44,1); (0x1e46,0x1e46,1); (0x1e48,0x1e48,1); (0x1e4a,0x1e4a,1); (0x1e4c,0x1e4c,1);
    (0x1e4e,0x1e4e,1); (0x1e50,0x1e50,1); (0x1e52,0x1e52,1); (0x1e54,0x1e54,1); (0x1e56,0x1e56,1); (0x1e58,0x1e58,1);
    (0x1e5a,0x1e5a,1); (0x1e5c,0x1e5c,1); (0x1e5e,0x1e5e,1); (0x1e60,0x1e60,1); (0x1e62,0x1e62,1); (0x1e64,0x1e64,1);
    (0x1e66,0x1e66,1); (0x1e68,0x1e68,1); (0x1e6a,0x1e6a,1); (0x1e6c,0x1e6c,1); (0x1e6e,0x1e6e,1); (0x1e70,0x1e70,1);
    (0x1e72,0x1e72,1); (0x1e74,0x1e74,1); (0x1e76,0x1e76,1); (0x1e78,0x1e78,1); (0x1e7a,0x1e7a,1); (0x1e7c,0x1e7c,1);
    (0x1e7e,0x1e7e,1); (0x1e80,0x1e80,1); (0x1e82,0x1e82,1); (0x1e84,0x1e84,1); (0x1e86,0x1e86,1); (0x1e88,0x1e88,1);
    (0x1e8a,0x1e8a,1); (0x1e8c,0x1e8c,1); (0x1e8e,0x1e8e,1); (0x1e90,0x1e90,1); (0x1e92,0x1e92,1); (0x1e94,0x1e94,1);
    (0x1e9b,0x1e9b,-58); (0x1e9e,0x1e9e,-7615); (0x1ea0,0x1ea0,1); (0x1ea2,0x1ea2,1); (0x1ea4,0x1ea4,1); (0x1ea6,0x1ea6,1);
    (0x1ea8,0x1ea8,1); (0x1eaa,0x1eaa,1); (0x1eac,0x1eac,1); (0x1eae,0x1eae,1); (0x1eb0,0x1eb0,1); (0x1eb2,0x1eb2,1);
    (0x1eb4,0x1eb4,1); (0x1eb6,0x1eb6,1); (0x1eb8,0x1eb8,1); (0x1eba,0x1eba,1); (0x1ebc,0x1ebc,1); (0x1ebe,0x1ebe,1);
    (0x1ec0,0x1ec0,1); (0x1ec2,0x1ec2,1); (0x1ec4,0x1ec4,1); (0x1ec6,0x1ec6,1); (0x1ec8,0x1ec8,1); (0x1eca,0x1eca,1);
    (0x1ecc,0x1ecc,1); (0x1ece,0x1ece,1); (0x1ed0,0x1ed0,1); (0x1ed2,0x1ed2,1); (0x1ed4,0x1ed4,1); (0x1ed6,0x1ed6,1);
    (0x1ed8,0x1ed8,1); (0x1eda,0x1eda,1); (0x1edc,0x1edc,1); (0x1ede,0x1ede,1); (0x1ee0,0x1ee0,1); (0x1ee2,0x1ee2,1);
    (0x1ee4,0x1ee4,1); (0x1ee6,0x1ee6,1); (0x1ee8,0x1ee8,1); (0x1eea,0x1eea,1); (0x1eec,0x1eec,1); (0x1eee,0x1eee,1);
    (0x1ef0,0x1ef0,1); (0x1ef2,0x1ef2,1); (0x1ef4,0x1ef4,1); (0x1ef6,0x1ef6,1); (0x1ef8,0x1ef8,1); (0x1efa,0x1efa,1);
    (0x1efc,0x1efc,1); (0x1efe,0x1efe,1); (0x1f08,0x1f0f,-8); (0x1f18,0x1f1d,-8); (0x1f28,0x1f2f,-8); (0x1f38,0x1f3f,-8);
    (0x1f48,0x1f4d,-8); (0x1f59,0x1f59,-8); (0x1f5b,0x1f5b,-8); (0x1f5d,0x1f5d,-8); (0x1f5f,0x1f5f,-8); (0x1f68,0x1f6f,-8);
    (0x1f88,0x1f8f,-8); (0x1f98,0x1f9f,-8); (0x1fa8,0x1faf,-8); (0x1fb8,0x1fb9,-8); (0x1fba,0x1fbb,-74); (0x1fbc,0x1fbc,-9);
    (0x1fbe,0x1fbe,-7173); (0x1fc8,0x1fcb,-86); (0x1fcc,0x1fcc,-9); (0x1fd8,0x1fd9,-8); (0x1fda,0x1fdb,-100); (0x1fe8,0x1fe9,-8);
    (0x1fea,0x1feb,-112); (0x1fec,0x1fec,-7); (0x1ff8,0x1ff9,-128); (0x1ffa,0x1ffb,-126); (0x1ffc,0x1ffc,-9); (0x2126,0x2126,-7517);
    (0x212a,0x212a,-8383); (0x212b,0x212b,-8262); (0x2132,0x2132,28); (0x2160,0x216f,16); (0x2183,0x2183,1); (0x2c00,0x2c2e,48);
    (0x2c60,0x2c60,1); (0x2c62,0x2c62,-10743); (0x2c63,0x2c63,-3814); (0x2c64,0x2c64,-10727); (0x2c67,0x2c67,1); (0x2c69,0x2c69,1);
    (0x2c6b,0x2c6b,1); (0x2c6d,0x2c6d,-10780); (0x2c6e,0x2c6e,-10749); (0x2c6f,0x2c6f,-10783); (0x2c70,0x2c70,-10782); (0x2c72,0x2c72,1);
    (0x2c75,0x2c75,1); (0x2c7e,0x2c7f,-10815); (0x2c80,0x2c80,1); (0x2c82,0x2c82,1); (0x2c84,0x2c84,1); (0x2c86,0x2c86,1);
    (0x2c88,0x2c88,1); (0x2c8a,0x2c8a,1); (0x2c8c,0x2c8c,1); (0x2c8e,0x2c8e,1); (0x2c90,0x2c90,1); (0x2c92,0x2c92,1);
    (0x2c94,0x2c94,1); (0x2c96,0x2c96,1); (0x2c98,0x2c98,1); (0x2c9a,0x2c9a,1); (0x2c9c,0x2c9c,1); (0x2c9e,0x2c9e,1);
    (0x2ca0,0x2ca0,1); (0x2ca2,0x2ca2,1); (0x2ca4,0x2ca4,1); (0x2ca6,0x2ca6,1); (0x2ca8,0x2ca8,1); (0x2caa,0x2caa,1);
    (0x2cac,0x2cac,1); (0x2cae,0x2cae,1); (0x2cb0,0x2cb0,1); (0x2cb2,0x2cb2,1); (0x2cb4,0x2cb4,1); (0x2cb6,0x2cb6,1);
    (0x2cb8,0x2cb8,1); (0x2cba,0x2cba,1); (0x2cbc,0x2cbc,1); (0x2cbe,0x2cbe,1); (0x2cc0,0x2cc0,1); (0x2cc2,0x2cc2,1);
    (0x2cc4,0x2cc4,1); (0x2cc6,0x2cc6,1); (0x2cc8,0x2cc8,1); (0x2cca,0x2cca,1); (0x2ccc,0x2ccc,1); (0x2cce,0x2cce,1);
    (0x2cd0,0x2cd0,1); (0x2cd2,0x2cd2,1); (0x2cd4,0x2cd4,1); (0x2cd6,0x2cd6,1); (0x2cd8,0x2cd8,1); (0x2cda,0x2cda,1);
    (0x2cdc,0x2cdc,1); (0x2cde,0x2cde,1); (0x2ce0,0x2ce0,1); (0x2ce2,0x2ce2,1); (0x2ceb,0x2ceb,1); (0x2ced,0x2ced,1);
    (0x2cf2,0x2cf2,1); (0xa640,0xa640,1); (0xa642,0xa642,1); (0xa644,0xa644,1); (0xa646,0xa646,1); (0xa648,0xa648,1);
    (0xa64a,0xa64a,1); (0xa64c,0xa64c,1); (0xa64e,0xa64e,1); (0xa650,0xa650,1); (0xa652,0xa652,1); (0xa654,0xa654,1);
    (0xa656,0xa656,1); (0xa658,0xa658,1); (0xa65a,0xa65a,1); (0xa65c,0xa65c,1); (0xa65e,0xa65e,1); (0xa660,0xa660,1);
    (0xa662,0xa662,1); (0xa664,0xa664,1); (0xa666,0xa666,1); (0xa668,0xa668,1); (0xa66a,0xa66a,1); (0xa66c,0xa66c,1);
    (0xa680,0xa680,1); (0xa682,0xa682,1); (0xa684,0xa684,1); (0xa686,0xa686,1); (0xa688,0xa688,1); (0xa68a,0xa68a,1);
    (0xa68c,0xa68c,1); (0xa68e,0xa68e,1); (0xa690,0xa690,1); (0xa692,0xa692,1); (0xa694,0xa694,1); (0xa696,0xa696,1);
    (0xa722,0xa722,1); (0xa724,0xa724,1); (0xa726,0xa726,1); (0xa728,0xa728,1); (0xa72a,0xa72a,1); (0xa72c,0xa72c,1);
    (0xa72e,0xa72e,1); (0xa732,0xa732,1); (0xa734,0xa734,1); (0xa736,0xa736,1); (0xa738,0xa738,1); (0xa73a,0xa73a,1);
    (0xa73c,0xa73c,1); (0xa73e,0xa73e,1); (0xa740,0xa740,1); (0xa742,0xa742,1); (0xa744,0xa744,1); (0xa746,0xa746,1);
    (0xa748,0xa748,1); (0xa74a,0xa74a,1); (0xa74c,0xa74c,1); (0xa74e,0xa74e,1); (0xa750,0xa750,1); (0xa752,0xa752,1);
    (0xa754,0xa754,1); (0xa756,0xa756,1); (0xa758,0xa758,1); (0xa75a,0xa75a,1); (0xa75c,0xa75c,1); (0xa75e,0xa75e,1);
    (0xa760,0xa760,1); (0xa762,0xa762,1); (0xa764,0xa764,1); (0xa766,0xa766,1); (0xa768,0xa768,1); (0xa76a,0xa76a,1);
    (0xa76c,0xa76c,1); (0xa76e,0xa76e,1); (0xa779,0xa779,1); (0xa77b,0xa77b,1); (0xa77d,0xa77d,-35332); (0xa77e,0xa77e,1);
    (0xa780,0xa780,1); (0xa782,0xa782,1); (0xa784,0xa784,1); (0xa786,0xa786,1); (0xa78b,0xa78b,1); (0xa78d,0xa78d,-42280);
    (0xa790,0xa790,1); (0xa792,0xa792,1); (0xa7a0,0xa7a0,1); (0xa7a2,0xa7a2,1); (0xa7a4,0xa7a4,1); (0xa7a6,0xa7a6,1);
    (0xa7a8,0xa7a8,1); (0xa7aa,0xa7aa,-42308); (0xff21,0xff3a,32); (0x10400,0x10427,40) |]
let fts_fold_rd1 =
  [|
    (0x41,0x5a,32); (0xb5,0xb5,775); (0xc0,0xc0,-95); (0xc1,0xc1,-96); (0xc2,0xc2,-97); (0xc3,0xc3,-98);
    (0xc4,0xc4,-99); (0xc5,0xc5,-100); (0xc6,0xc6,32); (0xc7,0xc7,-100); (0xc8,0xc8,-99); (0xc9,0xc9,-100);
    (0xca,0xca,-101); (0xcb,0xcb,-102); (0xcc,0xcc,-99); (0xcd,0xcd,-100); (0xce,0xce,-101); (0xcf,0xcf,-102);
    (0xd0,0xd0,32); (0xd1,0xd2,-99); (0xd3,0xd3,-100); (0xd4,0xd4,-101); (0xd5,0xd5,-102); (0xd6,0xd6,-103);
    (0xd8,0xd8,32); (0xd9,0xd9,-100); (0xda,0xda,-101); (0xdb,0xdb,-102); (0xdc,0xdc,-103); (0xdd,0xdd,-100);
    (0xde,0xde,32); (0xe0,0xe0,-127); (0xe1,0xe1,-128); (0xe2,0xe2,-129); (0xe3,0xe3,-130); (0xe4,0xe4,-131);
    (0xe5,0xe5,-132); (0xe7,0xe7,-132); (0xe8,0xe8,-131); (0xe9,0xe9,-132); (0xea,0xea,-133); (0xeb,0xeb,-134);
    (0xec,0xec,-131); (0xed,0xed,-132); (0xee,0xee,-133); (0xef,0xef,-134); (0xf1,0xf2,-131); (0xf3,0xf3,-132);
    (0xf4,0xf4,-133); (0xf5,0xf5,-134); (0xf6,0xf6,-135); (0xf9,0xf9,-132); (0xfa,0xfa,-133); (0xfb,0xfb,-134);
    (0xfc,0xfc,-135); (0xfd,0xfd,-132); (0xff,0xff,-134); (0x100,0x100,-159); (0x101,0x101,-160); (0x102,0x102,-161);
    (0x103,0x103,-162); (0x104,0x104,-163); (0x105,0x105,-164); (0x106,0x106,-163); (0x107,0x107,-164); (0x108,0x108,-165);
    (0x109,0x109,-166); (0x10a,0x10a,-167); (0x10b,0x10b,-168); (0x10c,0x10c,-169); (0x10d,0x10e,-170); (0x10f,0x10f,-171);
    (0x110,0x110,1); (0x112,0x112,-173); (0x113,0x113,-174); (0x114,0x114,-175); (0x115,0x115,-176); (0x116,0x116,-177);
    (0x117,0x117,-178); (0x118,0x118,-179); (0x119,0x119,-180); (0x11a,0x11a,-181); (0x11b,0x11b,-182); (0x11c,0x11c,-181);
    (0x11d,0x11d,-182); (0x11e,0x11e,-183); (0x11f,0x11f,-184); (0x120,0x120,-185); (0x121,0x121,-186); (0x122,0x122,-187);
    (0x123,0x124,-188); (0x125,0x125,-189); (0x126,0x126,1); (0x128,0x128,-191); (0x129,0x129,-192); (0x12a,0x12a,-193);
    (0x12b,0x12b,-194); (0x12c,0x12c,-195); (0x12d,0x12d,-196); (0x12e,0x12e,-197); (0x12f,0x12f,-198); (0x130,0x130,-199);
    (0x132,0x132,1); (0x134,0x134,-202); (0x135,0x136,-203); (0x137,0x137,-204); (0x139,0x139,-205); (0x13a,0x13a,-206);
    (0x13b,0x13b,-207); (0x13c,0x13c,-208); (0x13d,0x13d,-209); (0x13e,0x13e,-210); (0x13f,0x13f,1); (0x141,0x141,1);
    (0x143,0x143,-213); (0x144,0x144,-214); (0x145,0x145,-215); (0x146,0x146,-216); (0x147,0x147,-217); (0x148,0x148,-218);
    (0x14a,0x14a,1); (0x14c,0x14c,-221); (0x14d,0x14d,-222); (0x14e,0x14e,-223); (0x14f,0x14f,-224); (0x150,0x150,-225);
    (0x151,0x151,-226); (0x152,0x152,1); (0x154,0x154,-226); (0x155,0x155,-227); (0x156,0x156,-228); (0x157,0x157,-229);
    (0x158,0x158,-230); (0x159,0x15a,-231); (0x15b,0x15b,-232); (0x15c,0x15c,-233); (0x15d,0x15d,-234); (0x15e,0x15e,-235);
    (0x15f,0x15f,-236); (0x160,0x160,-237); (0x161,0x162,-238); (0x163,0x163,-239); (0x164,0x164,-240); (0x165,0x165,-241);
    (0x166,0x166,1); (0x168,0x168,-243); (0x169,0x169,-244); (0x16a,0x16a,-245); (0x16b,0x16b,-246); (0x16c,0x16c,-247);
    (0x16d,0x16d,-248); (0x16e,0x16e,-249); (0x16f,0x16f,-250); (0x170,0x170,-251); (0x171,0x171,-252); (0x172,0x172,-253);
    (0x173,0x173,-254); (0x174,0x174,-253); (0x175,0x175,-254); (0x176,0x176,-253); (0x177,0x177,-254); (0x178,0x179,-255);
    (0x17a,0x17a,-256); (0x17b,0x17b,-257); (0x17c,0x17c,-258); (0x17d,0x17d,-259); (0x17e,0x17e,-260); (0x17f,0x17f,-268);
    (0x181,0x181,210); (0x182,0x182,1); (0x184,0x184,1); (0x186,0x186,206); (0x187,0x187,1); (0x189,0x18a,205);
    (0x18b,0x18b,1); (0x18e,0x18e,79); (0x18f,0x18f,202); (0x190,0x190,203); (0x191,0x191,1); (0x193,0x193,205);
    (0x194,0x194,207); (0x196,0x196,211); (0x197,0x197,209); (0x198,0x198,1); (0x19c,0x19c,211); (0x19d,0x19d,213);
    (0x19f,0x19f,214); (0x1a0,0x1a0,-305); (0x1a1,0x1a1,-306); (0x1a2,0x1a2,1); (0x1a4,0x1a4,1); (0x1a6,0x1a6,218);
    (0x1a7,0x1a7,1); (0x1a9,0x1a9,218); (0x1ac,0x1ac,1); (0x1ae,0x1ae,218); (0x1af,0x1af,-314); (0x1b0,0x1b0,-315);
    (0x1b1,0x1b2,217); (0x1b3,0x1b3,1); (0x1b5,0x1b5,1); (0x1b7,0x1b7,219); (0x1b8,0x1b8,1); (0x1bc,0x1bc,1);
    (0x1c4,0x1c4,2); (0x1c5,0x1c5,1); (0x1c7,0x1c7,2); (0x1c8,0x1c8,1); (0x1ca,0x1ca,2); (0x1cb,0x1cb,1);
    (0x1cd,0x1cd,-364); (0x1ce,0x1ce,-365); (0x1cf,0x1cf,-358); (0x1d0,0x1d0,-359); (0x1d1,0x1d1,-354); (0x1d2,0x1d2,-355);
    (0x1d3,0x1d3,-350); (0x1d4,0x1d4,-351); (0x1d5,0x1d5,1); (0x1d7,0x1d7,1); (0x1d9,0x1d9,1); (0x1db,0x1db,1);
    (0x1de,0x1de,1); (0x1e0,0x1e0,1); (0x1e2,0x1e2,1); (0x1e4,0x1e4,1); (0x1e6,0x1e6,-383); (0x1e7,0x1e7,-384);
    (0x1e8,0x1e8,-381); (0x1e9,0x1e9,-382); (0x1ea,0x1ea,-379); (0x1eb,0x1eb,-380); (0x1ec,0x1ec,1); (0x1ee,0x1ee,1);
    (0x1f0,0x1f0,-390); (0x1f1,0x1f1,2); (0x1f2,0x1f2,1); (0x1f4,0x1f4,-397); (0x1f5,0x1f5,-398); (0x1f6,0x1f6,-97);
    (0x1f7,0x1f7,-56); (0x1f8,0x1f8,-394); (0x1f9,0x1f9,-395); (0x1fa,0x1fa,1); (0x1fc,0x1fc,1); (0x1fe,0x1fe,1);
    (0x200,0x200,-415); (0x201,0x201,-416); (0x202,0x202,-417); (0x203,0x203,-418); (0x204,0x204,-415); (0x205,0x205,-416);
    (0x206,0x206,-417); (0x207,0x207,-418); (0x208,0x208,-415); (0x209,0x209,-416); (0x20a,0x20a,-417); (0x20b,0x20b,-418);
    (0x20c,0x20c,-413); (0x20d,0x20d,-414); (0x20e,0x20e,-415); (0x20f,0x20f,-416); (0x210,0x210,-414); (0x211,0x211,-415);
    (0x212,0x212,-416); (0x213,0x213,-417); (0x214,0x214,-415); (0x215,0x215,-416); (0x216,0x216,-417); (0x217,0x217,-418);
    (0x218,0x218,-421); (0x219,0x21a,-422); (0x21b,0x21b,-423); (0x21c,0x21c,1); (0x21e,0x21e,-438); (0x21f,0x21f,-439);
    (0x220,0x220,-130); (0x222,0x222,1); (0x224,0x224,1); (0x226,0x226,-453); (0x227,0x227,-454); (0x228,0x228,-451);
    (0x229,0x229,-452); (0x22a,0x22a,1); (0x22c,0x22c,1); (0x22e,0x22e,-447); (0x22f,0x22f,-448); (0x230,0x230,1);
    (0x232,0x232,-441); (0x233,0x233,-442); (0x23a,0x23a,10795); (0x23b,0x23b,1); (0x23d,0x23d,-163); (0x23e,0x23e,10792);
    (0x241,0x241,1); (0x243,0x243,-195); (0x244,0x244,69); (0x245,0x245,71); (0x246,0x246,1); (0x248,0x248,1);
    (0x24a,0x24a,1); (0x24c,0x24c,1); (0x24e,0x24e,1); (0x370,0x370,1); (0x372,0x372,1); (0x376,0x376,1);
    (0x386,0x386,38); (0x388,0x38a,37); (0x38c,0x38c,64); (0x38e,0x38f,63); (0x391,0x3a1,32); (0x3a3,0x3ab,32);
    (0x3c2,0x3c2,1); (0x3cf,0x3cf,8); (0x3d0,0x3d0,-30); (0x3d1,0x3d1,-25); (0x3d5,0x3d5,-15); (0x3d6,0x3d6,-22);
    (0x3d8,0x3d8,1); (0x3da,0x3da,1); (0x3dc,0x3dc,1); (0x3de,0x3de,1); (0x3e0,0x3e0,1); (0x3e2,0x3e2,1);
    (0x3e4,0x3e4,1); (0x3e6,0x3e6,1); (0x3e8,0x3e8,1); (0x3ea,0x3ea,1); (0x3ec,0x3ec,1); (0x3ee,0x3ee,1);
    (0x3f0,0x3f0,-54); (0x3f1,0x3f1,-48); (0x3f4,0x3f4,-60); (0x3f5,0x3f5,-64); (0x3f7,0x3f7,1); (0x3f9,0x3f9,-7);
    (0x3fa,0x3fa,1); (0x3fd,0x3ff,-130); (0x400,0x40f,80); (0x410,0x42f,32); (0x460,0x460,1); (0x462,0x462,1);
    (0x464,0x464,1); (0x466,0x466,1); (0x468,0x468,1); (0x46a,0x46a,1); (0x46c,0x46c,1); (0x46e,0x46e,1);
    (0x470,0x470,1); (0x472,0x472,1); (0x474,0x474,1); (0x476,0x476,1); (0x478,0x478,1); (0x47a,0x47a,1);
    (0x47c,0x47c,1); (0x47e,0x47e,1); (0x480,0x480,1); (0x48a,0x48a,1); (0x48c,0x48c,1); (0x48e,0x48e,1);
    (0x490,0x490,1); (0x492,0x492,1); (0x494,0x494,1); (0x496,0x496,1); (0x498,0x498,1); (0x49a,0x49a,1);
    (0x49c,0x49c,1); (0x49e,0x49e,1); (0x4a0,0x4a0,1); (0x4a2,0x4a2,1); (0x4a4,0x4a4,1); (0x4a6,0x4a6,1);
    (0x4a8,0x4a8,1); (0x4aa,0x4aa,1); (0x4ac,0x4ac,1); (0x4ae,0x4ae,1); (0x4b0,0x4b0,1); (0x4b2,0x4b2,1);
    (0x4b4,0x4b4,1); (0x4b6,0x4b6,1); (0x4b8,0x4b8,1); (0x4ba,0x4ba,1); (0x4bc,0x4bc,1); (0x4be,0x4be,1);
    (0x4c0,0x4c0,15); (0x4c1,0x4c1,1); (0x4c3,0x4c3,1); (0x4c5,0x4c5,1); (0x4c7,0x4c7,1); (0x4c9,0x4c9,1);
    (0x4cb,0x4cb,1); (0x4cd,0x4cd,1); (0x4d0,0x4d0,1); (0x4d2,0x4d2,1); (0x4d4,0x4d4,1); (0x4d6,0x4d6,1);
    (0x4d8,0x4d8,1); (0x4da,0x4da,1); (0x4dc,0x4dc,1); (0x4de,0x4de,1); (0x4e0,0x4e0,1); (0x4e2,0x4e2,1);
    (0x4e4,0x4e4,1); (0x4e6,0x4e6,1); (0x4e8,0x4e8,1); (0x4ea,0x4ea,1); (0x4ec,0x4ec,1); (0x4ee,0x4ee,1);
    (0x4f0,0x4f0,1); (0x4f2,0x4f2,1); (0x4f4,0x4f4,1); (0x4f6,0x4f6,1); (0x4f8,0x4f8,1); (0x4fa,0x4fa,1);
    (0x4fc,0x4fc,1); (0x4fe,0x4fe,1); (0x500,0x500,1); (0x502,0x502,1); (0x504,0x504,1); (0x506,0x506,1);
    (0x508,0x508,1); (0x50a,0x50a,1); (0x50c,0x50c,1); (0x50e,0x50e,1); (0x510,0x510,1); (0x512,0x512,1);
    (0x514,0x514,1); (0x516,0x516,1); (0x518,0x518,1); (0x51a,0x51a,1); (0x51c,0x51c,1); (0x51e,0x51e,1);
    (0x520,0x520,1); (0x522,0x522,1); (0x524,0x524,1); (0x526,0x526,1); (0x531,0x556,48); (0x10a0,0x10c5,7264);
    (0x10c7,0x10c7,7264); (0x10cd,0x10cd,7264); (0x1e00,0x1e00,-7583); (0x1e01,0x1e02,-7584); (0x1e03,0x1e03,-7585); (0x1e04,0x1e04,-7586);
    (0x1e05,0x1e05,-7587); (0x1e06,0x1e06,-7588); (0x1e07,0x1e07,-7589); (0x1e08,0x1e08,1); (0x1e0a,0x1e0a,-7590); (0x1e0b,0x1e0b,-7591);
    (0x1e0c,0x1e0c,-7592); (0x1e0d,0x1e0d,-7593); (0x1e0e,0x1e0e,-7594); (0x1e0f,0x1e0f,-7595); (0x1e10,0x1e10,-7596); (0x1e11,0x1e11,-7597);
    (0x1e12,0x1e12,-7598); (0x1e13,0x1e13,-7599); (0x1e14,0x1e14,1); (0x1e16,0x1e16,1); (0x1e18,0x1e18,-7603); (0x1e19,0x1e19,-7604);
    (0x1e1a,0x1e1a,-7605); (0x1e1b,0x1e1b,-7606); (0x1e1c,0x1e1c,1); (0x1e1e,0x1e1e,-7608); (0x1e1f,0x1e20,-7609); (0x1e21,0x1e22,-7610);
    (0x1e23,0x1e23,-7611); (0x1e24,0x1e24,-7612); (0x1e25,0x1e25,-7613); (0x1e26,0x1e26,-7614); (0x1e27,0x1e27,-7615); (0x1e28,0x1e28,-7616);
    (0x1e29,0x1e29,-7617); (0x1e2a,0x1e2a,-7618); (0x1e2b,0x1e2c,-7619); (0x1e2d,0x1e2d,-7620); (0x1e2e,0x1e2e,1); (0x1e30,0x1e30,-7621);
    (0x1e31,0x1e31,-7622); (0x1e32,0x1e32,-7623); (0x1e33,0x1e33,-7624); (0x1e34,0x1e34,-7625); (0x1e35,0x1e36,-7626); (0x1e37,0x1e37,-7627);
    (0x1e38,0x1e38,1); (0x1e3a,0x1e3a,-7630); (0x1e3b,0x1e3b,-7631); (0x1e3c,0x1e3c,-7632); (0x1e3d,0x1e3e,-7633); (0x1e3f,0x1e3f,-7634);
    (0x1e40,0x1e40,-7635); (0x1e41,0x1e41,-7636); (0x1e42,0x1e42,-7637); (0x1e43,0x1e44,-7638); (0x1e45,0x1e45,-7639); (0x1e46,0x1e46,-7640);
    (0x1e47,0x1e47,-7641); (0x1e48,0x1e48,-7642); (0x1e49,0x1e49,-7643); (0x1e4a,0x1e4a,-7644); (0x1e4b,0x1e4b,-7645); (0x1e4c,0x1e4c,1);
    (0x1e4e,0x1e4e,1); (0x1e50,0x1e50,1); (0x1e52,0x1e52,1); (0x1e54,0x1e54,-7652); (0x1e55,0x1e55,-7653); (0x1e56,0x1e56,-7654);
    (0x1e57,0x1e57,-7655); (0x1e58,0x1e58,-7654); (0x1e59,0x1e59,-7655); (0x1e5a,0x1e5a,-7656); (0x1e5b,0x1e5b,-7657); (0x1e5c,0x1e5c,1);
    (0x1e5e,0x1e5e,-7660); (0x1e5f,0x1e60,-7661); (0x1e61,0x1e61,-7662); (0x1e62,0x1e62,-7663); (0x1e63,0x1e63,-7664); (0x1e64,0x1e64,1);
    (0x1e66,0x1e66,1); (0x1e68,0x1e68,1); (0x1e6a,0x1e6a,-7670); (0x1e6b,0x1e6b,-7671); (0x1e6c,0x1e6c,-7672); (0x1e6d,0x1e6d,-7673);
    (0x1e6e,0x1e6e,-7674); (0x1e6f,0x1e6f,-7675); (0x1e70,0x1e70,-7676); (0x1e71,0x1e72,-7677); (0x1e73,0x1e73,-7678); (0x1e74,0x1e74,-7679);
    (0x1e75,0x1e75,-7680); (0x1e76,0x1e76,-7681); (0x1e77,0x1e77,-7682); (0x1e78,0x1e78,1); (0x1e7a,0x1e7a,1); (0x1e7c,0x1e7c,-7686);
    (0x1e7d,0x1e7d,-7687); (0x1e7e,0x1e7e,-7688); (0x1e7f,0x1e80,-7689); (0x1e81,0x1e81,-7690); (0x1e82,0x1e82,-7691); (0x1e83,0x1e83,-7692);
    (0x1e84,0x1e84,-7693); (0x1e85,0x1e85,-7694); (0x1e86,0x1e86,-7695); (0x1e87,0x1e87,-7696); (0x1e88,0x1e88,-7697); (0x1e89,0x1e8a,-7698);
    (0x1e8b,0x1e8b,-7699); (0x1e8c,0x1e8c,-7700); (0x1e8d,0x1e8e,-7701); (0x1e8f,0x1e90,-7702); (0x1e91,0x1e91,-7703); (0x1e92,0x1e92,-7704);
    (0x1e93,0x1e93,-7705); (0x1e94,0x1e94,-7706); (0x1e95,0x1e95,-7707); (0x1e96,0x1e96,-7726); (0x1e97,0x1e97,-7715); (0x1e98,0x1e98,-7713);
    (0x1e99,0x1e99,-7712); (0x1e9b,0x1e9b,-7720); (0x1e9e,0x1e9e,-7615); (0x1ea0,0x1ea0,-7743); (0x1ea1,0x1ea1,-7744); (0x1ea2,0x1ea2,-7745);
    (0x1ea3,0x1ea3,-7746); (0x1ea4,0x1ea4,1); (0x1ea6,0x1ea6,1); (0x1ea8,0x1ea8,1); (0x1eaa,0x1eaa,1); (0x1eac,0x1eac,1);
    (0x1eae,0x1eae,1); (0x1eb0,0x1eb0,1); (0x1eb2,0x1eb2,1); (0x1eb4,0x1eb4,1); (0x1eb6,0x1eb6,1); (0x1eb8,0x1eb8,-7763);
    (0x1eb9,0x1eb9,-7764); (0x1eba,0x1eba,-7765); (0x1ebb,0x1ebb,-7766); (0x1ebc,0x1ebc,-7767); (0x1ebd,0x1ebd,-7768); (0x1ebe,0x1ebe,1);
    (0x1ec0,0x1ec0,1); (0x1ec2,0x1ec2,1); (0x1ec4,0x1ec4,1); (0x1ec6,0x1ec6,1); (0x1ec8,0x1ec8,-7775); (0x1ec9,0x1ec9,-7776);
    (0x1eca,0x1eca,-7777); (0x1ecb,0x1ecb,-7778); (0x1ecc,0x1ecc,-7773); (0x1ecd,0x1ecd,-7774); (0x1ece,0x1ece,-7775); (0x1ecf,0x1ecf,-7776);
    (0x1ed0,0x1ed0,1); (0x1ed2,0x1ed2,1); (0x1ed4,0x1ed4,1); (0x1ed6,0x1ed6,1); (0x1ed8,0x1ed8,1); (0x1eda,0x1eda,1);
    (0x1edc,0x1edc,1); (0x1ede,0x1ede,1); (0x1ee0,0x1ee0,1); (0x1ee2,0x1ee2,1); (0x1ee4,0x1ee4,-7791); (0x1ee5,0x1ee5,-7792);
    (0x1ee6,0x1ee6,-7793); (0x1ee7,0x1ee7,-7794); (0x1ee8,0x1ee8,1); (0x1eea,0x1eea,1); (0x1eec,0x1eec,1); (0x1eee,0x1eee,1);
    (0x1ef0,0x1ef0,1); (0x1ef2,0x1ef2,-7801); (0x1ef3,0x1ef3,-7802); (0x1ef4,0x1ef4,-7803); (0x1ef5,0x1ef5,-7804); (0x1ef6,0x1ef6,-7805);
    (0x1ef7,0x1ef7,-7806); (0x1ef8,0x1ef8,-7807); (0x1ef9,0x1ef9,-7808); (0x1efa,0x1efa,1); (0x1efc,0x1efc,1); (0x1efe,0x1efe,1);
    (0x1f08,0x1f0f,-8); (0x1f18,0x1f1d,-8); (0x1f28,0x1f2f,-8); (0x1f38,0x1f3f,-8); (0x1f48,0x1f4d,-8); (0x1f59,0x1f59,-8);
    (0x1f5b,0x1f5b,-8); (0x1f5d,0x1f5d,-8); (0x1f5f,0x1f5f,-8); (0x1f68,0x1f6f,-8); (0x1f88,0x1f8f,-8); (0x1f98,0x1f9f,-8);
    (0x1fa8,0x1faf,-8); (0x1fb8,0x1fb9,-8); (0x1fba,0x1fbb,-74); (0x1fbc,0x1fbc,-9); (0x1fbe,0x1fbe,-7173); (0x1fc8,0x1fcb,-86);
    (0x1fcc,0x1fcc,-9); (0x1fd8,0x1fd9,-8); (0x1fda,0x1fdb,-100); (0x1fe8,0x1fe9,-8); (0x1fea,0x1feb,-112); (0x1fec,0x1fec,-7);
    (0x1ff8,0x1ff9,-128); (0x1ffa,0x1ffb,-126); (0x1ffc,0x1ffc,-9); (0x2126,0x2126,-7517); (0x212a,0x212a,-8383); (0x212b,0x212b,-8394);
    (0x2132,0x2132,28); (0x2160,0x216f,16); (0x2183,0x2183,1); (0x2c00,0x2c2e,48); (0x2c60,0x2c60,1); (0x2c62,0x2c62,-10743);
    (0x2c63,0x2c63,-3814); (0x2c64,0x2c64,-10727); (0x2c67,0x2c67,1); (0x2c69,0x2c69,1); (0x2c6b,0x2c6b,1); (0x2c6d,0x2c6d,-10780);
    (0x2c6e,0x2c6e,-10749); (0x2c6f,0x2c6f,-10783); (0x2c70,0x2c70,-10782); (0x2c72,0x2c72,1); (0x2c75,0x2c75,1); (0x2c7e,0x2c7f,-10815);
    (0x2c80,0x2c80,1); (0x2c82,0x2c82,1); (0x2c84,0x2c84,1); (0x2c86,0x2c86,1); (0x2c88,0x2c88,1); (0x2c8a,0x2c8a,1);
    (0x2c8c,0x2c8c,1); (0x2c8e,0x2c8e,1); (0x2c90,0x2c90,1); (0x2c92,0x2c92,1); (0x2c94,0x2c94,1); (0x2c96,0x2c96,1);
    (0x2c98,0x2c98,1); (0x2c9a,0x2c9a,1); (0x2c9c,0x2c9c,1); (0x2c9e,0x2c9e,1); (0x2ca0,0x2ca0,1); (0x2ca2,0x2ca2,1);
    (0x2ca4,0x2ca4,1); (0x2ca6,0x2ca6,1); (0x2ca8,0x2ca8,1); (0x2caa,0x2caa,1); (0x2cac,0x2cac,1); (0x2cae,0x2cae,1);
    (0x2cb0,0x2cb0,1); (0x2cb2,0x2cb2,1); (0x2cb4,0x2cb4,1); (0x2cb6,0x2cb6,1); (0x2cb8,0x2cb8,1); (0x2cba,0x2cba,1);
    (0x2cbc,0x2cbc,1); (0x2cbe,0x2cbe,1); (0x2cc0,0x2cc0,1); (0x2cc2,0x2cc2,1); (0x2cc4,0x2cc4,1); (0x2cc6,0x2cc6,1);
    (0x2cc8,0x2cc8,1); (0x2cca,0x2cca,1); (0x2ccc,0x2ccc,1); (0x2cce,0x2cce,1); (0x2cd0,0x2cd0,1); (0x2cd2,0x2cd2,1);
    (0x2cd4,0x2cd4,1); (0x2cd6,0x2cd6,1); (0x2cd8,0x2cd8,1); (0x2cda,0x2cda,1); (0x2cdc,0x2cdc,1); (0x2cde,0x2cde,1);
    (0x2ce0,0x2ce0,1); (0x2ce2,0x2ce2,1); (0x2ceb,0x2ceb,1); (0x2ced,0x2ced,1); (0x2cf2,0x2cf2,1); (0xa640,0xa640,1);
    (0xa642,0xa642,1); (0xa644,0xa644,1); (0xa646,0xa646,1); (0xa648,0xa648,1); (0xa64a,0xa64a,1); (0xa64c,0xa64c,1);
    (0xa64e,0xa64e,1); (0xa650,0xa650,1); (0xa652,0xa652,1); (0xa654,0xa654,1); (0xa656,0xa656,1); (0xa658,0xa658,1);
    (0xa65a,0xa65a,1); (0xa65c,0xa65c,1); (0xa65e,0xa65e,1); (0xa660,0xa660,1); (0xa662,0xa662,1); (0xa664,0xa664,1);
    (0xa666,0xa666,1); (0xa668,0xa668,1); (0xa66a,0xa66a,1); (0xa66c,0xa66c,1); (0xa680,0xa680,1); (0xa682,0xa682,1);
    (0xa684,0xa684,1); (0xa686,0xa686,1); (0xa688,0xa688,1); (0xa68a,0xa68a,1); (0xa68c,0xa68c,1); (0xa68e,0xa68e,1);
    (0xa690,0xa690,1); (0xa692,0xa692,1); (0xa694,0xa694,1); (0xa696,0xa696,1); (0xa722,0xa722,1); (0xa724,0xa724,1);
    (0xa726,0xa726,1); (0xa728,0xa728,1); (0xa72a,0xa72a,1); (0xa72c,0xa72c,1); (0xa72e,0xa72e,1); (0xa732,0xa732,1);
    (0xa734,0xa734,1); (0xa736,0xa736,1); (0xa738,0xa738,1); (0xa73a,0xa73a,1); (0xa73c,0xa73c,1); (0xa73e,0xa73e,1);
    (0xa740,0xa740,1); (0xa742,0xa742,1); (0xa744,0xa744,1); (0xa746,0xa746,1); (0xa748,0xa748,1); (0xa74a,0xa74a,1);
    (0xa74c,0xa74c,1); (0xa74e,0xa74e,1); (0xa750,0xa750,1); (0xa752,0xa752,1); (0xa754,0xa754,1); (0xa756,0xa756,1);
    (0xa758,0xa758,1); (0xa75a,0xa75a,1); (0xa75c,0xa75c,1); (0xa75e,0xa75e,1); (0xa760,0xa760,1); (0xa762,0xa762,1);
    (0xa764,0xa764,1); (0xa766,0xa766,1); (0xa768,0xa768,1); (0xa76a,0xa76a,1); (0xa76c,0xa76c,1); (0xa76e,0xa76e,1);
    (0xa779,0xa779,1); (0xa77b,0xa77b,1); (0xa77d,0xa77d,-35332); (0xa77e,0xa77e,1); (0xa780,0xa780,1); (0xa782,0xa782,1);
    (0xa784,0xa784,1); (0xa786,0xa786,1); (0xa78b,0xa78b,1); (0xa78d,0xa78d,-42280); (0xa790,0xa790,1); (0xa792,0xa792,1);
    (0xa7a0,0xa7a0,1); (0xa7a2,0xa7a2,1); (0xa7a4,0xa7a4,1); (0xa7a6,0xa7a6,1); (0xa7a8,0xa7a8,1); (0xa7aa,0xa7aa,-42308);
    (0xff21,0xff3a,32); (0x10400,0x10427,40) |]
let fts_fold_rd2 =
  [|
    (0x41,0x5a,32); (0xb5,0xb5,775); (0xc0,0xc0,-95); (0xc1,0xc1,-96); (0xc2,0xc2,-97); (0xc3,0xc3,-98);
    (0xc4,0xc4,-99); (0xc5,0xc5,-100); (0xc6,0xc6,32); (0xc7,0xc7,-100); (0xc8,0xc8,-99); (0xc9,0xc9,-100);
    (0xca,0xca,-101); (0xcb,0xcb,-102); (0xcc,0xcc,-99); (0xcd,0xcd,-100); (0xce,0xce,-101); (0xcf,0xcf,-102);
    (0xd0,0xd0,32); (0xd1,0xd2,-99); (0xd3,0xd3,-100); (0xd4,0xd4,-101); (0xd5,0xd5,-102); (0xd6,0xd6,-103);
    (0xd8,0xd8,32); (0xd9,0xd9,-100); (0xda,0xda,-101); (0xdb,0xdb,-102); (0xdc,0xdc,-103); (0xdd,0xdd,-100);
    (0xde,0xde,32); (0xe0,0xe0,-127); (0xe1,0xe1,-128); (0xe2,0xe2,-129); (0xe3,0xe3,-130); (0xe4,0xe4,-131);
    (0xe5,0xe5,-132); (0xe7,0xe7,-132); (0xe8,0xe8,-131); (0xe9,0xe9,-132); (0xea,0xea,-133); (0xeb,0xeb,-134);
    (0xec,0xec,-131); (0xed,0xed,-132); (0xee,0xee,-133); (0xef,0xef,-134); (0xf1,0xf2,-131); (0xf3,0xf3,-132);
    (0xf4,0xf4,-133); (0xf5,0xf5,-134); (0xf6,0xf6,-135); (0xf9,0xf9,-132); (0xfa,0xfa,-133); (0xfb,0xfb,-134);
    (0xfc,0xfc,-135); (0xfd,0xfd,-132); (0xff,0xff,-134); (0x100,0x100,-159); (0x101,0x101,-160); (0x102,0x102,-161);
    (0x103,0x103,-162); (0x104,0x104,-163); (0x105,0x105,-164); (0x106,0x106,-163); (0x107,0x107,-164); (0x108,0x108,-165);
    (0x109,0x109,-166); (0x10a,0x10a,-167); (0x10b,0x10b,-168); (0x10c,0x10c,-169); (0x10d,0x10e,-170); (0x10f,0x10f,-171);
    (0x110,0x110,1); (0x112,0x112,-173); (0x113,0x113,-174); (0x114,0x114,-175); (0x115,0x115,-176); (0x116,0x116,-177);
    (0x117,0x117,-178); (0x118,0x118,-179); (0x119,0x119,-180); (0x11a,0x11a,-181); (0x11b,0x11b,-182); (0x11c,0x11c,-181);
    (0x11d,0x11d,-182); (0x11e,0x11e,-183); (0x11f,0x11f,-184); (0x120,0x120,-185); (0x121,0x121,-186); (0x122,0x122,-187);
    (0x123,0x124,-188); (0x125,0x125,-189); (0x126,0x126,1); (0x128,0x128,-191); (0x129,0x129,-192); (0x12a,0x12a,-193);
    (0x12b,0x12b,-194); (0x12c,0x12c,-195); (0x12d,0x12d,-196); (0x12e,0x12e,-197); (0x12f,0x12f,-198); (0x130,0x130,-199);
    (0x132,0x132,1); (0x134,0x134,-202); (0x135,0x136,-203); (0x137,0x137,-204); (0x139,0x139,-205); (0x13a,0x13a,-206);
    (0x13b,0x13b,-207); (0x13c,0x13c,-208); (0x13d,0x13d,-209); (0x13e,0x13e,-210); (0x13f,0x13f,1); (0x141,0x141,1);
    (0x143,0x143,-213); (0x144,0x144,-214); (0x145,0x145,-215); (0x146,0x146,-216); (0x147,0x147,-217); (0x148,0x148,-218);
    (0x14a,0x14a,1); (0x14c,0x14c,-221); (0x14d,0x14d,-222); (0x14e,0x14e,-223); (0x14f,0x14f,-224); (0x150,0x150,-225);
    (0x151,0x151,-226); (0x152,0x152,1); (0x154,0x154,-226); (0x155,0x155,-227); (0x156,0x156,-228); (0x157,0x157,-229);
    (0x158,0x158,-230); (0x159,0x15a,-231); (0x15b,0x15b,-232); (0x15c,0x15c,-233); (0x15d,0x15d,-234); (0x15e,0x15e,-235);
    (0x15f,0x15f,-236); (0x160,0x160,-237); (0x161,0x162,-238); (0x163,0x163,-239); (0x164,0x164,-240); (0x165,0x165,-241);
    (0x166,0x166,1); (0x168,0x168,-243); (0x169,0x169,-244); (0x16a,0x16a,-245); (0x16b,0x16b,-246); (0x16c,0x16c,-247);
    (0x16d,0x16d,-248); (0x16e,0x16e,-249); (0x16f,0x16f,-250); (0x170,0x170,-251); (0x171,0x171,-252); (0x172,0x172,-253);
    (0x173,0x173,-254); (0x174,0x174,-253); (0x175,0x175,-254); (0x176,0x176,-253); (0x177,0x177,-254); (0x178,0x179,-255);
    (0x17a,0x17a,-256); (0x17b,0x17b,-257); (0x17c,0x17c,-258); (0x17d,0x17d,-259); (0x17e,0x17e,-260); (0x17f,0x17f,-268);
    (0x181,0x181,210); (0x182,0x182,1); (0x184,0x184,1); (0x186,0x186,206); (0x187,0x187,1); (0x189,0x18a,205);
    (0x18b,0x18b,1); (0x18e,0x18e,79); (0x18f,0x18f,202); (0x190,0x190,203); (0x191,0x191,1); (0x193,0x193,205);
    (0x194,0x194,207); (0x196,0x196,211); (0x197,0x197,209); (0x198,0x198,1); (0x19c,0x19c,211); (0x19d,0x19d,213);
    (0x19f,0x19f,214); (0x1a0,0x1a0,-305); (0x1a1,0x1a1,-306); (0x1a2,0x1a2,1); (0x1a4,0x1a4,1); (0x1a6,0x1a6,218);
    (0x1a7,0x1a7,1); (0x1a9,0x1a9,218); (0x1ac,0x1ac,1); (0x1ae,0x1ae,218); (0x1af,0x1af,-314); (0x1b0,0x1b0,-315);
    (0x1b1,0x1b2,217); (0x1b3,0x1b3,1); (0x1b5,0x1b5,1); (0x1b7,0x1b7,219); (0x1b8,0x1b8,1); (0x1bc,0x1bc,1);
    (0x1c4,0x1c4,2); (0x1c5,0x1c5,1); (0x1c7,0x1c7,2); (0x1c8,0x1c8,1); (0x1ca,0x1ca,2); (0x1cb,0x1cb,1);
    (0x1cd,0x1cd,-364); (0x1ce,0x1ce,-365); (0x1cf,0x1cf,-358); (0x1d0,0x1d0,-359); (0x1d1,0x1d1,-354); (0x1d2,0x1d2,-355);
    (0x1d3,0x1d3,-350); (0x1d4,0x1d4,-351); (0x1d5,0x1d5,-352); (0x1d6,0x1d6,-353); (0x1d7,0x1d7,-354); (0x1d8,0x1d8,-355);
    (0x1d9,0x1d9,-356); (0x1da,0x1da,-357); (0x1db,0x1db,-358); (0x1dc,0x1dc,-359); (0x1de,0x1de,-381); (0x1df,0x1df,-382);
    (0x1e0,0x1e0,1); (0x1e2,0x1e2,1); (0x1e4,0x1e4,1); (0x1e6,0x1e6,-383); (0x1e7,0x1e7,-384); (0x1e8,0x1e8,-381);
    (0x1e9,0x1e9,-382); (0x1ea,0x1ea,-379); (0x1eb,0x1eb,-380); (0x1ec,0x1ec,-381); (0x1ed,0x1ed,-382); (0x1ee,0x1ee,1);
    (0x1f0,0x1f0,-390); (0x1f1,0x1f1,2); (0x1f2,0x1f2,1); (0x1f4,0x1f4,-397); (0x1f5,0x1f5,-398); (0x1f6,0x1f6,-97);
    (0x1f7,0x1f7,-56); (0x1f8,0x1f8,-394); (0x1f9,0x1f9,-395); (0x1fa,0x1fa,-409); (0x1fb,0x1fb,-410); (0x1fc,0x1fc,1);
    (0x1fe,0x1fe,1); (0x200,0x200,-415); (0x201,0x201,-416); (0x202,0x202,-417); (0x203,0x203,-418); (0x204,0x204,-415);
    (0x205,0x205,-416); (0x206,0x206,-417); (0x207,0x207,-418); (0x208,0x208,-415); (0x209,0x209,-416); (0x20a,0x20a,-417);
    (0x20b,0x20b,-418); (0x20c,0x20c,-413); (0x20d,0x20d,-414); (0x20e,0x20e,-415); (0x20f,0x20f,-416); (0x210,0x210,-414);
    (0x211,0x211,-415); (0x212,0x212,-416); (0x213,0x213,-417); (0x214,0x214,-415); (0x215,0x215,-416); (0x216,0x216,-417);
    (0x217,0x217,-418); (0x218,0x218,-421); (0x219,0x21a,-422); (0x21b,0x21b,-423); (0x21c,0x21c,1); (0x21e,0x21e,-438);
    (0x21f,0x21f,-439); (0x220,0x220,-130); (0x222,0x222,1); (0x224,0x224,1); (0x226,0x226,-453); (0x227,0x227,-454);
    (0x228,0x228,-451); (0x229,0x229,-452); (0x22a,0x22a,-443); (0x22b,0x22b,-444); (0x22c,0x22c,-445); (0x22d,0x22d,-446);
    (0x22e,0x22e,-447); (0x22f,0x22f,-448); (0x230,0x230,-449); (0x231,0x231,-450); (0x232,0x232,-441); (0x233,0x233,-442);
    (0x23a,0x23a,10795); (0x23b,0x23b,1); (0x23d,0x23d,-163); (0x23e,0x23e,10792); (0x241,0x241,1); (0x243,0x243,-195);
    (0x244,0x244,69); (0x245,0x245,71); (0x246,0x246,1); (0x248,0x248,1); (0x24a,0x24a,1); (0x24c,0x24c,1);
    (0x24e,0x24e,1); (0x370,0x370,1); (0x372,0x372,1); (0x376,0x376,1); (0x386,0x386,38); (0x388,0x38a,37);
    (0x38c,0x38c,64); (0x38e,0x38f,63); (0x391,0x3a1,32); (0x3a3,0x3ab,32); (0x3c2,0x3c2,1); (0x3cf,0x3cf,8);
    (0x3d0,0x3d0,-30); (0x3d1,0x3d1,-25); (0x3d5,0x3d5,-15); (0x3d6,0x3d6,-22); (0x3d8,0x3d8,1); (0x3da,0x3da,1);
    (0x3dc,0x3dc,1); (0x3de,0x3de,1); (0x3e0,0x3e0,1); (0x3e2,0x3e2,1); (0x3e4,0x3e4,1); (0x3e6,0x3e6,1);
    (0x3e8,0x3e8,1); (0x3ea,0x3ea,1); (0x3ec,0x3ec,1); (0x3ee,0x3ee,1); (0x3f0,0x3f0,-54); (0x3f1,0x3f1,-48);
    (0x3f4,0x3f4,-60); (0x3f5,0x3f5,-64); (0x3f7,0x3f7,1); (0x3f9,0x3f9,-7); (0x3fa,0x3fa,1); (0x3fd,0x3ff,-130);
    (0x400,0x40f,80); (0x410,0x42f,32); (0x460,0x460,1); (0x462,0x462,1); (0x464,0x464,1); (0x466,0x466,1);
    (0x468,0x468,1); (0x46a,0x46a,1); (0x46c,0x46c,1); (0x46e,0x46e,1); (0x470,0x470,1); (0x472,0x472,1);
    (0x474,0x474,1); (0x476,0x476,1); (0x478,0x478,1); (0x47a,0x47a,1); (0x47c,0x47c,1); (0x47e,0x47e,1);
    (0x480,0x480,1); (0x48a,0x48a,1); (0x48c,0x48c,1); (0x48e,0x48e,1); (0x490,0x490,1); (0x492,0x492,1);
    (0x494,0x494,1); (0x496,0x496,1); (0x498,0x498,1); (0x49a,0x49a,1); (0x49c,0x49c,1); (0x49e,0x49e,1);
    (0x4a0,0x4a0,1); (0x4a2,0x4a2,1); (0x4a4,0x4a4,1); (0x4a6,0x4a6,1); (0x4a8,0x4a8,1); (0x4aa,0x4aa,1);
    (0x4ac,0x4ac,1); (0x4ae,0x4ae,1); (0x4b0,0x4b0,1); (0x4b2,0x4b2,1); (0x4b4,0x4b4,1); (0x4b6,0x4b6,1);
    (0x4b8,0x4b8,1); (0x4ba,0x4ba,1); (0x4bc,0x4bc,1); (0x4be,0x4be,1); (0x4c0,0x4c0,15); (0x4c1,0x4c1,1);
    (0x4c3,0x4c3,1); (0x4c5,0x4c5,1); (0x4c7,0x4c7,1); (0x4c9,0x4c9,1); (0x4cb,0x4cb,1); (0x4cd,0x4cd,1);
    (0x4d0,0x4d0,1); (0x4d2,0x4d2,1); (0x4d4,0x4d4,1); (0x4d6,0x4d6,1); (0x4d8,0x4d8,1); (0x4da,0x4da,1);
    (0x4dc,0x4dc,1); (0x4de,0x4de,1); (0x4e0,0x4e0,1); (0x4e2,0x4e2,1); (0x4e4,0x4e4,1); (0x4e6,0x4e6,1);
    (0x4e8,0x4e8,1); (0x4ea,0x4ea,1); (0x4ec,0x4ec,1); (0x4ee,0x4ee,1); (0x4f0,0x4f0,1); (0x4f2,0x4f2,1);
    (0x4f4,0x4f4,1); (0x4f6,0x4f6,1); (0x4f8,0x4f8,1); (0x4fa,0x4fa,1); (0x4fc,0x4fc,1); (0x4fe,0x4fe,1);
    (0x500,0x500,1); (0x502,0x502,1); (0x504,0x504,1); (0x506,0x506,1); (0x508,0x508,1); (0x50a,0x50a,1);
    (0x50c,0x50c,1); (0x50e,0x50e,1); (0x510,0x510,1); (0x512,0x512,1); (0x514,0x514,1); (0x516,0x516,1);
    (0x518,0x518,1); (0x51a,0x51a,1); (0x51c,0x51c,1); (0x51e,0x51e,1); (0x520,0x520,1); (0x522,0x522,1);
    (0x524,0x524,1); (0x526,0x526,1); (0x531,0x556,48); (0x10a0,0x10c5,7264); (0x10c7,0x10c7,7264); (0x10cd,0x10cd,7264);
    (0x1e00,0x1e00,-7583); (0x1e01,0x1e02,-7584); (0x1e03,0x1e03,-7585); (0x1e04,0x1e04,-7586); (0x1e05,0x1e05,-7587); (0x1e06,0x1e06,-7588);
    (0x1e07,0x1e08,-7589); (0x1e09,0x1e0a,-7590); (0x1e0b,0x1e0b,-7591); (0x1e0c,0x1e0c,-7592); (0x1e0d,0x1e0d,-7593); (0x1e0e,0x1e0e,-7594);
    (0x1e0f,0x1e0f,-7595); (0x1e10,0x1e10,-7596); (0x1e11,0x1e11,-7597); (0x1e12,0x1e12,-7598); (0x1e13,0x1e14,-7599); (0x1e15,0x1e15,-7600);
    (0x1e16,0x1e16,-7601); (0x1e17,0x1e17,-7602); (0x1e18,0x1e18,-7603); (0x1e19,0x1e19,-7604); (0x1e1a,0x1e1a,-7605); (0x1e1b,0x1e1b,-7606);
    (0x1e1c,0x1e1c,-7607); (0x1e1d,0x1e1e,-7608); (0x1e1f,0x1e20,-7609); (0x1e21,0x1e22,-7610); (0x1e23,0x1e23,-7611); (0x1e24,0x1e24,-7612);
    (0x1e25,0x1e25,-7613); (0x1e26,0x1e26,-7614); (0x1e27,0x1e27,-7615); (0x1e28,0x1e28,-7616); (0x1e29,0x1e29,-7617); (0x1e2a,0x1e2a,-7618);
    (0x1e2b,0x1e2c,-7619); (0x1e2d,0x1e2d,-7620); (0x1e2e,0x1e2e,-7621); (0x1e2f,0x1e2f,-7622); (0x1e30,0x1e30,-7621); (0x1e31,0x1e31,-7622);
    (0x1e32,0x1e32,-7623); (0x1e33,0x1e33,-7624); (0x1e34,0x1e34,-7625); (0x1e35,0x1e36,-7626); (0x1e37,0x1e37,-7627); (0x1e38,0x1e38,-7628);
    (0x1e39,0x1e39,-7629); (0x1e3a,0x1e3a,-7630); (0x1e3b,0x1e3b,-7631); (0x1e3c,0x1e3c,-7632); (0x1e3d,0x1e3e,-7633); (0x1e3f,0x1e3f,-7634);
    (0x1e40,0x1e40,-7635); (0x1e41,0x1e41,-7636); (0x1e42,0x1e42,-7637); (0x1e43,0x1e44,-7638); (0x1e45,0x1e45,-7639); (0x1e46,0x1e46,-7640);
    (0x1e47,0x1e47,-7641); (0x1e48,0x1e48,-7642); (0x1e49,0x1e49,-7643); (0x1e4a,0x1e4a,-7644); (0x1e4b,0x1e4c,-7645); (0x1e4d,0x1e4d,-7646);
    (0x1e4e,0x1e4e,-7647); (0x1e4f,0x1e4f,-7648); (0x1e50,0x1e50,-7649); (0x1e51,0x1e51,-7650); (0x1e52,0x1e52,-7651); (0x1e53,0x1e54,-7652);
    (0x1e55,0x1e55,-7653); (0x1e56,0x1e56,-7654); (0x1e57,0x1e57,-7655); (0x1e58,0x1e58,-7654); (0x1e59,0x1e59,-7655); (0x1e5a,0x1e5a,-7656);
    (0x1e5b,0x1e5b,-7657); (0x1e5c,0x1e5c,-7658); (0x1e5d,0x1e5d,-7659); (0x1e5e,0x1e5e,-7660); (0x1e5f,0x1e60,-7661); (0x1e61,0x1e61,-7662);
    (0x1e62,0x1e62,-7663); (0x1e63,0x1e63,-7664); (0x1e64,0x1e64,-7665); (0x1e65,0x1e65,-7666); (0x1e66,0x1e66,-7667); (0x1e67,0x1e67,-7668);
    (0x1e68,0x1e68,-7669); (0x1e69,0x1e6a,-7670); (0x1e6b,0x1e6b,-7671); (0x1e6c,0x1e6c,-7672); (0x1e6d,0x1e6d,-7673); (0x1e6e,0x1e6e,-7674);
    (0x1e6f,0x1e6f,-7675); (0x1e70,0x1e70,-7676); (0x1e71,0x1e72,-7677); (0x1e73,0x1e73,-7678); (0x1e74,0x1e74,-7679); (0x1e75,0x1e75,-7680);
    (0x1e76,0x1e76,-7681); (0x1e77,0x1e77,-7682); (0x1e78,0x1e78,-7683); (0x1e79,0x1e79,-7684); (0x1e7a,0x1e7a,-7685); (0x1e7b,0x1e7c,-7686);
    (0x1e7d,0x1e7d,-7687); (0x1e7e,0x1e7e,-7688); (0x1e7f,0x1e80,-7689); (0x1e81,0x1e81,-7690); (0x1e82,0x1e82,-7691); (0x1e83,0x1e83,-7692);
    (0x1e84,0x1e84,-7693); (0x1e85,0x1e85,-7694); (0x1e86,0x1e86,-7695); (0x1e87,0x1e87,-7696); (0x1e88,0x1e88,-7697); (0x1e89,0x1e8a,-7698);
    (0x1e8b,0x1e8b,-7699); (0x1e8c,0x1e8c,-7700); (0x1e8d,0x1e8e,-7701); (0x1e8f,0x1e90,-7702); (0x1e91,0x1e91,-7703); (0x1e92,0x1e92,-7704);
    (0x1e93,0x1e93,-7705); (0x1e94,0x1e94,-7706); (0x1e95,0x1e95,-7707); (0x1e96,0x1e96,-7726); (0x1e97,0x1e97,-7715); (0x1e98,0x1e98,-7713);
    (0x1e99,0x1e99,-7712); (0x1e9b,0x1e9b,-7720); (0x1e9e,0x1e9e,-7615); (0x1ea0,0x1ea0,-7743); (0x1ea1,0x1ea1,-7744); (0x1ea2,0x1ea2,-7745);
    (0x1ea3,0x1ea3,-7746); (0x1ea4,0x1ea4,-7747); (0x1ea5,0x1ea5,-7748); (0x1ea6,0x1ea6,-7749); (0x1ea7,0x1ea7,-7750); (0x1ea8,0x1ea8,-7751);
    (0x1ea9,0x1ea9,-7752); (0x1eaa,0x1eaa,-7753); (0x1eab,0x1eab,-7754); (0x1eac,0x1eac,-7755); (0x1ead,0x1ead,-7756); (0x1eae,0x1eae,-7757);
    (0x1eaf,0x1eaf,-7758); (0x1eb0,0x1eb0,-7759); (0x1eb1,0x1eb1,-7760); (0x1eb2,0x1eb2,-7761); (0x1eb3,0x1eb3,-7762); (0x1eb4,0x1eb4,-7763);
    (0x1eb5,0x1eb5,-7764); (0x1eb6,0x1eb6,-7765); (0x1eb7,0x1eb7,-7766); (0x1eb8,0x1eb8,-7763); (0x1eb9,0x1eb9,-7764); (0x1eba,0x1eba,-7765);
    (0x1ebb,0x1ebb,-7766); (0x1ebc,0x1ebc,-7767); (0x1ebd,0x1ebd,-7768); (0x1ebe,0x1ebe,-7769); (0x1ebf,0x1ebf,-7770); (0x1ec0,0x1ec0,-7771);
    (0x1ec1,0x1ec1,-7772); (0x1ec2,0x1ec2,-7773); (0x1ec3,0x1ec3,-7774); (0x1ec4,0x1ec4,-7775); (0x1ec5,0x1ec5,-7776); (0x1ec6,0x1ec6,-7777);
    (0x1ec7,0x1ec7,-7778); (0x1ec8,0x1ec8,-7775); (0x1ec9,0x1ec9,-7776); (0x1eca,0x1eca,-7777); (0x1ecb,0x1ecb,-7778); (0x1ecc,0x1ecc,-7773);
    (0x1ecd,0x1ecd,-7774); (0x1ece,0x1ece,-7775); (0x1ecf,0x1ecf,-7776); (0x1ed0,0x1ed0,-7777); (0x1ed1,0x1ed1,-7778); (0x1ed2,0x1ed2,-7779);
    (0x1ed3,0x1ed3,-7780); (0x1ed4,0x1ed4,-7781); (0x1ed5,0x1ed5,-7782); (0x1ed6,0x1ed6,-7783); (0x1ed7,0x1ed7,-7784); (0x1ed8,0x1ed8,-7785);
    (0x1ed9,0x1ed9,-7786); (0x1eda,0x1eda,-7787); (0x1edb,0x1edb,-7788); (0x1edc,0x1edc,-7789); (0x1edd,0x1edd,-7790); (0x1ede,0x1ede,-7791);
    (0x1edf,0x1edf,-7792); (0x1ee0,0x1ee0,-7793); (0x1ee1,0x1ee1,-7794); (0x1ee2,0x1ee2,-7795); (0x1ee3,0x1ee3,-7796); (0x1ee4,0x1ee4,-7791);
    (0x1ee5,0x1ee5,-7792); (0x1ee6,0x1ee6,-7793); (0x1ee7,0x1ee7,-7794); (0x1ee8,0x1ee8,-7795); (0x1ee9,0x1ee9,-7796); (0x1eea,0x1eea,-7797);
    (0x1eeb,0x1eeb,-7798); (0x1eec,0x1eec,-7799); (0x1eed,0x1eed,-7800); (0x1eee,0x1eee,-7801); (0x1eef,0x1eef,-7802); (0x1ef0,0x1ef0,-7803);
    (0x1ef1,0x1ef1,-7804); (0x1ef2,0x1ef2,-7801); (0x1ef3,0x1ef3,-7802); (0x1ef4,0x1ef4,-7803); (0x1ef5,0x1ef5,-7804); (0x1ef6,0x1ef6,-7805);
    (0x1ef7,0x1ef7,-7806); (0x1ef8,0x1ef8,-7807); (0x1ef9,0x1ef9,-7808); (0x1efa,0x1efa,1); (0x1efc,0x1efc,1); (0x1efe,0x1efe,1);
    (0x1f08,0x1f0f,-8); (0x1f18,0x1f1d,-8); (0x1f28,0x1f2f,-8); (0x1f38,0x1f3f,-8); (0x1f48,0x1f4d,-8); (0x1f59,0x1f59,-8);
    (0x1f5b,0x1f5b,-8); (0x1f5d,0x1f5d,-8); (0x1f5f,0x1f5f,-8); (0x1f68,0x1f6f,-8); (0x1f88,0x1f8f,-8); (0x1f98,0x1f9f,-8);
    (0x1fa8,0x1faf,-8); (0x1fb8,0x1fb9,-8); (0x1fba,0x1fbb,-74); (0x1fbc,0x1fbc,-9); (0x1fbe,0x1fbe,-7173); (0x1fc8,0x1fcb,-86);
    (0x1fcc,0x1fcc,-9); (0x1fd8,0x1fd9,-8); (0x1fda,0x1fdb,-100); (0x1fe8,0x1fe9,-8); (0x1fea,0x1feb,-112); (0x1fec,0x1fec,-7);
    (0x1ff8,0x1ff9,-128); (0x1ffa,0x1ffb,-126); (0x1ffc,0x1ffc,-9); (0x2126,0x2126,-7517); (0x212a,0x212a,-8383); (0x212b,0x212b,-8394);
    (0x2132,0x2132,28); (0x2160,0x216f,16); (0x2183,0x2183,1); (0x2c00,0x2c2e,48); (0x2c60,0x2c60,1); (0x2c62,0x2c62,-10743);
    (0x2c63,0x2c63,-3814); (0x2c64,0x2c64,-10727); (0x2c67,0x2c67,1); (0x2c69,0x2c69,1); (0x2c6b,0x2c6b,1); (0x2c6d,0x2c6d,-10780);
    (0x2c6e,0x2c6e,-10749); (0x2c6f,0x2c6f,-10783); (0x2c70,0x2c70,-10782); (0x2c72,0x2c72,1); (0x2c75,0x2c75,1); (0x2c7e,0x2c7f,-10815);
    (0x2c80,0x2c80,1); (0x2c82,0x2c82,1); (0x2c84,0x2c84,1); (0x2c86,0x2c86,1); (0x2c88,0x2c88,1); (0x2c8a,0x2c8a,1);
    (0x2c8c,0x2c8c,1); (0x2c8e,0x2c8e,1); (0x2c90,0x2c90,1); (0x2c92,0x2c92,1); (0x2c94,0x2c94,1); (0x2c96,0x2c96,1);
    (0x2c98,0x2c98,1); (0x2c9a,0x2c9a,1); (0x2c9c,0x2c9c,1); (0x2c9e,0x2c9e,1); (0x2ca0,0x2ca0,1); (0x2ca2,0x2ca2,1);
    (0x2ca4,0x2ca4,1); (0x2ca6,0x2ca6,1); (0x2ca8,0x2ca8,1); (0x2caa,0x2caa,1); (0x2cac,0x2cac,1); (0x2cae,0x2cae,1);
    (0x2cb0,0x2cb0,1); (0x2cb2,0x2cb2,1); (0x2cb4,0x2cb4,1); (0x2cb6,0x2cb6,1); (0x2cb8,0x2cb8,1); (0x2cba,0x2cba,1);
    (0x2cbc,0x2cbc,1); (0x2cbe,0x2cbe,1); (0x2cc0,0x2cc0,1); (0x2cc2,0x2cc2,1); (0x2cc4,0x2cc4,1); (0x2cc6,0x2cc6,1);
    (0x2cc8,0x2cc8,1); (0x2cca,0x2cca,1); (0x2ccc,0x2ccc,1); (0x2cce,0x2cce,1); (0x2cd0,0x2cd0,1); (0x2cd2,0x2cd2,1);
    (0x2cd4,0x2cd4,1); (0x2cd6,0x2cd6,1); (0x2cd8,0x2cd8,1); (0x2cda,0x2cda,1); (0x2cdc,0x2cdc,1); (0x2cde,0x2cde,1);
    (0x2ce0,0x2ce0,1); (0x2ce2,0x2ce2,1); (0x2ceb,0x2ceb,1); (0x2ced,0x2ced,1); (0x2cf2,0x2cf2,1); (0xa640,0xa640,1);
    (0xa642,0xa642,1); (0xa644,0xa644,1); (0xa646,0xa646,1); (0xa648,0xa648,1); (0xa64a,0xa64a,1); (0xa64c,0xa64c,1);
    (0xa64e,0xa64e,1); (0xa650,0xa650,1); (0xa652,0xa652,1); (0xa654,0xa654,1); (0xa656,0xa656,1); (0xa658,0xa658,1);
    (0xa65a,0xa65a,1); (0xa65c,0xa65c,1); (0xa65e,0xa65e,1); (0xa660,0xa660,1); (0xa662,0xa662,1); (0xa664,0xa664,1);
    (0xa666,0xa666,1); (0xa668,0xa668,1); (0xa66a,0xa66a,1); (0xa66c,0xa66c,1); (0xa680,0xa680,1); (0xa682,0xa682,1);
    (0xa684,0xa684,1); (0xa686,0xa686,1); (0xa688,0xa688,1); (0xa68a,0xa68a,1); (0xa68c,0xa68c,1); (0xa68e,0xa68e,1);
    (0xa690,0xa690,1); (0xa692,0xa692,1); (0xa694,0xa694,1); (0xa696,0xa696,1); (0xa722,0xa722,1); (0xa724,0xa724,1);
    (0xa726,0xa726,1); (0xa728,0xa728,1); (0xa72a,0xa72a,1); (0xa72c,0xa72c,1); (0xa72e,0xa72e,1); (0xa732,0xa732,1);
    (0xa734,0xa734,1); (0xa736,0xa736,1); (0xa738,0xa738,1); (0xa73a,0xa73a,1); (0xa73c,0xa73c,1); (0xa73e,0xa73e,1);
    (0xa740,0xa740,1); (0xa742,0xa742,1); (0xa744,0xa744,1); (0xa746,0xa746,1); (0xa748,0xa748,1); (0xa74a,0xa74a,1);
    (0xa74c,0xa74c,1); (0xa74e,0xa74e,1); (0xa750,0xa750,1); (0xa752,0xa752,1); (0xa754,0xa754,1); (0xa756,0xa756,1);
    (0xa758,0xa758,1); (0xa75a,0xa75a,1); (0xa75c,0xa75c,1); (0xa75e,0xa75e,1); (0xa760,0xa760,1); (0xa762,0xa762,1);
    (0xa764,0xa764,1); (0xa766,0xa766,1); (0xa768,0xa768,1); (0xa76a,0xa76a,1); (0xa76c,0xa76c,1); (0xa76e,0xa76e,1);
    (0xa779,0xa779,1); (0xa77b,0xa77b,1); (0xa77d,0xa77d,-35332); (0xa77e,0xa77e,1); (0xa780,0xa780,1); (0xa782,0xa782,1);
    (0xa784,0xa784,1); (0xa786,0xa786,1); (0xa78b,0xa78b,1); (0xa78d,0xa78d,-42280); (0xa790,0xa790,1); (0xa792,0xa792,1);
    (0xa7a0,0xa7a0,1); (0xa7a2,0xa7a2,1); (0xa7a4,0xa7a4,1); (0xa7a6,0xa7a6,1); (0xa7a8,0xa7a8,1); (0xa7aa,0xa7aa,-42308);
    (0xff21,0xff3a,32); (0x10400,0x10427,40) |]

let fts_in_ranges ranges cp =
  let lo = ref 0 in
  let hi = ref (Array.length ranges - 1) in
  let found = ref false in
  while !lo <= !hi && not !found do
    let mid = (!lo + !hi) / 2 in
    let a, b = ranges.(mid) in
    if cp < a then hi := mid - 1
    else if cp > b then lo := mid + 1
    else found := true
  done;
  !found

let fts_is_token_cp cp =
  if cp >= 0x30000 then
    not (cp >= 0xe0000 && cp <= 0xe0fff)
  else fts_in_ranges fts_token_ranges cp

let fts_fold_cp rd cp =
  let runs =
    match rd with
    | 0 -> fts_fold_rd0
    | 1 -> fts_fold_rd1
    | _ -> fts_fold_rd2
  in
  let lo = ref 0 in
  let hi = ref (Array.length runs - 1) in
  let result = ref cp in
  while !lo <= !hi do
    let mid = (!lo + !hi) / 2 in
    let a, b, delta = runs.(mid) in
    if cp < a then hi := mid - 1
    else if cp > b then lo := mid + 1
    else begin
      result := cp + delta;
      lo := !hi + 1
    end
  done;
  !result

let fts_is_dropped_mark cp =
  Array.exists (fun m -> m = cp) fts_dropped_marks

(* UTF-8 decode at [i]: (codepoint, length), or
   (-1, 1) for an invalid byte, which the tokenizer
   treats as a separator and resynchronizes after --
   sqlite's unicode61 behavior on invalid input,
   including overlong forms and surrogates as
   separators and 4-byte forms above U+10FFFF as
   token characters. *)
let fts_utf8_decode s i =
  let n = String.length s in
  let byte j = Char.code s.[j] in
  let cont j = j < n && byte j land 0xc0 = 0x80 in
  let b0 = byte i in
  if b0 < 0x80 then (b0, 1)
  else if b0 >= 0xc0 && b0 < 0xe0 && cont (i + 1) then
    let cp = ((b0 land 0x1f) lsl 6) lor (byte (i + 1) land 0x3f) in
    if cp >= 0x80 then (cp, 2) else (-1, 1)
  else if
    b0 >= 0xe0 && b0 < 0xf0 && cont (i + 1) && cont (i + 2)
  then
    let cp =
      ((b0 land 0x0f) lsl 12)
      lor ((byte (i + 1) land 0x3f) lsl 6)
      lor (byte (i + 2) land 0x3f)
    in
    if cp >= 0x800 && not (cp >= 0xd800 && cp <= 0xdfff)
    then (cp, 3)
    else (-1, 1)
  else if
    b0 >= 0xf0 && b0 < 0xf8 && cont (i + 1) && cont (i + 2)
    && cont (i + 3)
  then
    let cp =
      ((b0 land 0x07) lsl 18)
      lor ((byte (i + 1) land 0x3f) lsl 12)
      lor ((byte (i + 2) land 0x3f) lsl 6)
      lor (byte (i + 3) land 0x3f)
    in
    if cp >= 0x10000 then (cp, 4) else (-1, 1)
  else (-1, 1)

let fts_utf8_encode buf cp =
  if cp < 0x80 then Buffer.add_char buf (Char.chr cp)
  else if cp < 0x800 then begin
    Buffer.add_char buf (Char.chr (0xc0 lor (cp lsr 6)));
    Buffer.add_char buf
      (Char.chr (0x80 lor (cp land 0x3f)))
  end
  else if cp < 0x10000 then begin
    Buffer.add_char buf (Char.chr (0xe0 lor (cp lsr 12)));
    Buffer.add_char buf
      (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buf
      (Char.chr (0x80 lor (cp land 0x3f)))
  end
  else begin
    Buffer.add_char buf (Char.chr (0xf0 lor (cp lsr 18)));
    Buffer.add_char buf
      (Char.chr (0x80 lor ((cp lsr 12) land 0x3f)));
    Buffer.add_char buf
      (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buf
      (Char.chr (0x80 lor (cp land 0x3f)))
  end

(* unicode61 categories/tokenchars/separators
   (phase 75), probed exhaustively against sqlite
   3.45.1 fts5vocab: every codepoint 0..0x10FFFF
   (surrogates excluded) was indexed alone under
   each exact category and under categories 'XX'.
   The table below is the codepoints sqlite's
   category table lists, with their category; a
   codepoint absent from it is unlisted (most of
   Cn and Co, including the private-use interiors:
   only the Co endpoints 0xE000/0xF8FF/0xF0000/
   0x10FFFD are listed).  Semantics, all probed:
   with no categories argument the token set is
   the phase-66 ranges (exactly L* N* plus listed
   Co plus every unlisted codepoint, verified set-
   equal over 0..0x2FFFF standalone documents);
   with a categories argument a listed codepoint
   is a token character iff its category matches
   an entry ('L*' matches the major class, 'Lu'
   the exact category, an entry naming no listed
   category such as 'XX' or 'LC' matches nothing),
   and an unlisted codepoint is a token character
   iff the entry list is non-empty (categories ''
   makes even unlisted codepoints separators).
   tokenchars/separators groups then override per
   exact codepoint, later groups winning, whatever
   the categories say.  The diacritic marks in
   fts_dropped_marks are exempt from overrides:
   they attach to a token in progress (and are
   dropped or kept by remove_diacritics), start a
   token of their own only when their category
   (Mn) is in the categories set, and are
   separators otherwise.  NUL is always a
   separator. *)
let fts_category_ranges =
  [|
    (0x1,0x1f,"Cc"); (0x20,0x20,"Zs"); (0x21,0x23,"Po");
    (0x24,0x24,"Sc"); (0x25,0x27,"Po"); (0x28,0x28,"Ps");
    (0x29,0x29,"Pe"); (0x2a,0x2a,"Po"); (0x2b,0x2b,"Sm");
    (0x2c,0x2c,"Po"); (0x2d,0x2d,"Pd"); (0x2e,0x2f,"Po");
    (0x30,0x39,"Nd"); (0x3a,0x3b,"Po"); (0x3c,0x3e,"Sm");
    (0x3f,0x40,"Po"); (0x41,0x5a,"Lu"); (0x5b,0x5b,"Ps");
    (0x5c,0x5c,"Po"); (0x5d,0x5d,"Pe"); (0x5e,0x5e,"Sk");
    (0x5f,0x5f,"Pc"); (0x60,0x60,"Sk"); (0x61,0x7a,"Ll");
    (0x7b,0x7b,"Ps"); (0x7c,0x7c,"Sm"); (0x7d,0x7d,"Pe");
    (0x7e,0x7e,"Sm"); (0x7f,0x9f,"Cc"); (0xa0,0xa0,"Zs");
    (0xa1,0xa1,"Po"); (0xa2,0xa5,"Sc"); (0xa6,0xa6,"So");
    (0xa7,0xa7,"Po"); (0xa8,0xa8,"Sk"); (0xa9,0xa9,"So");
    (0xaa,0xaa,"Lo"); (0xab,0xab,"Pi"); (0xac,0xac,"Sm");
    (0xad,0xad,"Cf"); (0xae,0xae,"So"); (0xaf,0xaf,"Sk");
    (0xb0,0xb0,"So"); (0xb1,0xb1,"Sm"); (0xb2,0xb3,"No");
    (0xb4,0xb4,"Sk"); (0xb5,0xb5,"Ll"); (0xb6,0xb7,"Po");
    (0xb8,0xb8,"Sk"); (0xb9,0xb9,"No"); (0xba,0xba,"Lo");
    (0xbb,0xbb,"Pf"); (0xbc,0xbe,"No"); (0xbf,0xbf,"Po");
    (0xc0,0xd6,"Lu"); (0xd7,0xd7,"Sm"); (0xd8,0xde,"Lu");
    (0xdf,0xf6,"Ll"); (0xf7,0xf7,"Sm"); (0xf8,0xff,"Ll");
    (0x100,0x100,"Lu"); (0x101,0x101,"Ll"); (0x102,0x102,"Lu");
    (0x103,0x103,"Ll"); (0x104,0x104,"Lu"); (0x105,0x105,"Ll");
    (0x106,0x106,"Lu"); (0x107,0x107,"Ll"); (0x108,0x108,"Lu");
    (0x109,0x109,"Ll"); (0x10a,0x10a,"Lu"); (0x10b,0x10b,"Ll");
    (0x10c,0x10c,"Lu"); (0x10d,0x10d,"Ll"); (0x10e,0x10e,"Lu");
    (0x10f,0x10f,"Ll"); (0x110,0x110,"Lu"); (0x111,0x111,"Ll");
    (0x112,0x112,"Lu"); (0x113,0x113,"Ll"); (0x114,0x114,"Lu");
    (0x115,0x115,"Ll"); (0x116,0x116,"Lu"); (0x117,0x117,"Ll");
    (0x118,0x118,"Lu"); (0x119,0x119,"Ll"); (0x11a,0x11a,"Lu");
    (0x11b,0x11b,"Ll"); (0x11c,0x11c,"Lu"); (0x11d,0x11d,"Ll");
    (0x11e,0x11e,"Lu"); (0x11f,0x11f,"Ll"); (0x120,0x120,"Lu");
    (0x121,0x121,"Ll"); (0x122,0x122,"Lu"); (0x123,0x123,"Ll");
    (0x124,0x124,"Lu"); (0x125,0x125,"Ll"); (0x126,0x126,"Lu");
    (0x127,0x127,"Ll"); (0x128,0x128,"Lu"); (0x129,0x129,"Ll");
    (0x12a,0x12a,"Lu"); (0x12b,0x12b,"Ll"); (0x12c,0x12c,"Lu");
    (0x12d,0x12d,"Ll"); (0x12e,0x12e,"Lu"); (0x12f,0x12f,"Ll");
    (0x130,0x130,"Lu"); (0x131,0x131,"Ll"); (0x132,0x132,"Lu");
    (0x133,0x133,"Ll"); (0x134,0x134,"Lu"); (0x135,0x135,"Ll");
    (0x136,0x136,"Lu"); (0x137,0x138,"Ll"); (0x139,0x139,"Lu");
    (0x13a,0x13a,"Ll"); (0x13b,0x13b,"Lu"); (0x13c,0x13c,"Ll");
    (0x13d,0x13d,"Lu"); (0x13e,0x13e,"Ll"); (0x13f,0x13f,"Lu");
    (0x140,0x140,"Ll"); (0x141,0x141,"Lu"); (0x142,0x142,"Ll");
    (0x143,0x143,"Lu"); (0x144,0x144,"Ll"); (0x145,0x145,"Lu");
    (0x146,0x146,"Ll"); (0x147,0x147,"Lu"); (0x148,0x149,"Ll");
    (0x14a,0x14a,"Lu"); (0x14b,0x14b,"Ll"); (0x14c,0x14c,"Lu");
    (0x14d,0x14d,"Ll"); (0x14e,0x14e,"Lu"); (0x14f,0x14f,"Ll");
    (0x150,0x150,"Lu"); (0x151,0x151,"Ll"); (0x152,0x152,"Lu");
    (0x153,0x153,"Ll"); (0x154,0x154,"Lu"); (0x155,0x155,"Ll");
    (0x156,0x156,"Lu"); (0x157,0x157,"Ll"); (0x158,0x158,"Lu");
    (0x159,0x159,"Ll"); (0x15a,0x15a,"Lu"); (0x15b,0x15b,"Ll");
    (0x15c,0x15c,"Lu"); (0x15d,0x15d,"Ll"); (0x15e,0x15e,"Lu");
    (0x15f,0x15f,"Ll"); (0x160,0x160,"Lu"); (0x161,0x161,"Ll");
    (0x162,0x162,"Lu"); (0x163,0x163,"Ll"); (0x164,0x164,"Lu");
    (0x165,0x165,"Ll"); (0x166,0x166,"Lu"); (0x167,0x167,"Ll");
    (0x168,0x168,"Lu"); (0x169,0x169,"Ll"); (0x16a,0x16a,"Lu");
    (0x16b,0x16b,"Ll"); (0x16c,0x16c,"Lu"); (0x16d,0x16d,"Ll");
    (0x16e,0x16e,"Lu"); (0x16f,0x16f,"Ll"); (0x170,0x170,"Lu");
    (0x171,0x171,"Ll"); (0x172,0x172,"Lu"); (0x173,0x173,"Ll");
    (0x174,0x174,"Lu"); (0x175,0x175,"Ll"); (0x176,0x176,"Lu");
    (0x177,0x177,"Ll"); (0x178,0x179,"Lu"); (0x17a,0x17a,"Ll");
    (0x17b,0x17b,"Lu"); (0x17c,0x17c,"Ll"); (0x17d,0x17d,"Lu");
    (0x17e,0x180,"Ll"); (0x181,0x182,"Lu"); (0x183,0x183,"Ll");
    (0x184,0x184,"Lu"); (0x185,0x185,"Ll"); (0x186,0x187,"Lu");
    (0x188,0x188,"Ll"); (0x189,0x18b,"Lu"); (0x18c,0x18d,"Ll");
    (0x18e,0x191,"Lu"); (0x192,0x192,"Ll"); (0x193,0x194,"Lu");
    (0x195,0x195,"Ll"); (0x196,0x198,"Lu"); (0x199,0x19b,"Ll");
    (0x19c,0x19d,"Lu"); (0x19e,0x19e,"Ll"); (0x19f,0x1a0,"Lu");
    (0x1a1,0x1a1,"Ll"); (0x1a2,0x1a2,"Lu"); (0x1a3,0x1a3,"Ll");
    (0x1a4,0x1a4,"Lu"); (0x1a5,0x1a5,"Ll"); (0x1a6,0x1a7,"Lu");
    (0x1a8,0x1a8,"Ll"); (0x1a9,0x1a9,"Lu"); (0x1aa,0x1ab,"Ll");
    (0x1ac,0x1ac,"Lu"); (0x1ad,0x1ad,"Ll"); (0x1ae,0x1af,"Lu");
    (0x1b0,0x1b0,"Ll"); (0x1b1,0x1b3,"Lu"); (0x1b4,0x1b4,"Ll");
    (0x1b5,0x1b5,"Lu"); (0x1b6,0x1b6,"Ll"); (0x1b7,0x1b8,"Lu");
    (0x1b9,0x1ba,"Ll"); (0x1bb,0x1bb,"Lo"); (0x1bc,0x1bc,"Lu");
    (0x1bd,0x1bf,"Ll"); (0x1c0,0x1c3,"Lo"); (0x1c4,0x1c4,"Lu");
    (0x1c5,0x1c5,"Lt"); (0x1c6,0x1c6,"Ll"); (0x1c7,0x1c7,"Lu");
    (0x1c8,0x1c8,"Lt"); (0x1c9,0x1c9,"Ll"); (0x1ca,0x1ca,"Lu");
    (0x1cb,0x1cb,"Lt"); (0x1cc,0x1cc,"Ll"); (0x1cd,0x1cd,"Lu");
    (0x1ce,0x1ce,"Ll"); (0x1cf,0x1cf,"Lu"); (0x1d0,0x1d0,"Ll");
    (0x1d1,0x1d1,"Lu"); (0x1d2,0x1d2,"Ll"); (0x1d3,0x1d3,"Lu");
    (0x1d4,0x1d4,"Ll"); (0x1d5,0x1d5,"Lu"); (0x1d6,0x1d6,"Ll");
    (0x1d7,0x1d7,"Lu"); (0x1d8,0x1d8,"Ll"); (0x1d9,0x1d9,"Lu");
    (0x1da,0x1da,"Ll"); (0x1db,0x1db,"Lu"); (0x1dc,0x1dd,"Ll");
    (0x1de,0x1de,"Lu"); (0x1df,0x1df,"Ll"); (0x1e0,0x1e0,"Lu");
    (0x1e1,0x1e1,"Ll"); (0x1e2,0x1e2,"Lu"); (0x1e3,0x1e3,"Ll");
    (0x1e4,0x1e4,"Lu"); (0x1e5,0x1e5,"Ll"); (0x1e6,0x1e6,"Lu");
    (0x1e7,0x1e7,"Ll"); (0x1e8,0x1e8,"Lu"); (0x1e9,0x1e9,"Ll");
    (0x1ea,0x1ea,"Lu"); (0x1eb,0x1eb,"Ll"); (0x1ec,0x1ec,"Lu");
    (0x1ed,0x1ed,"Ll"); (0x1ee,0x1ee,"Lu"); (0x1ef,0x1f0,"Ll");
    (0x1f1,0x1f1,"Lu"); (0x1f2,0x1f2,"Lt"); (0x1f3,0x1f3,"Ll");
    (0x1f4,0x1f4,"Lu"); (0x1f5,0x1f5,"Ll"); (0x1f6,0x1f8,"Lu");
    (0x1f9,0x1f9,"Ll"); (0x1fa,0x1fa,"Lu"); (0x1fb,0x1fb,"Ll");
    (0x1fc,0x1fc,"Lu"); (0x1fd,0x1fd,"Ll"); (0x1fe,0x1fe,"Lu");
    (0x1ff,0x1ff,"Ll"); (0x200,0x200,"Lu"); (0x201,0x201,"Ll");
    (0x202,0x202,"Lu"); (0x203,0x203,"Ll"); (0x204,0x204,"Lu");
    (0x205,0x205,"Ll"); (0x206,0x206,"Lu"); (0x207,0x207,"Ll");
    (0x208,0x208,"Lu"); (0x209,0x209,"Ll"); (0x20a,0x20a,"Lu");
    (0x20b,0x20b,"Ll"); (0x20c,0x20c,"Lu"); (0x20d,0x20d,"Ll");
    (0x20e,0x20e,"Lu"); (0x20f,0x20f,"Ll"); (0x210,0x210,"Lu");
    (0x211,0x211,"Ll"); (0x212,0x212,"Lu"); (0x213,0x213,"Ll");
    (0x214,0x214,"Lu"); (0x215,0x215,"Ll"); (0x216,0x216,"Lu");
    (0x217,0x217,"Ll"); (0x218,0x218,"Lu"); (0x219,0x219,"Ll");
    (0x21a,0x21a,"Lu"); (0x21b,0x21b,"Ll"); (0x21c,0x21c,"Lu");
    (0x21d,0x21d,"Ll"); (0x21e,0x21e,"Lu"); (0x21f,0x21f,"Ll");
    (0x220,0x220,"Lu"); (0x221,0x221,"Ll"); (0x222,0x222,"Lu");
    (0x223,0x223,"Ll"); (0x224,0x224,"Lu"); (0x225,0x225,"Ll");
    (0x226,0x226,"Lu"); (0x227,0x227,"Ll"); (0x228,0x228,"Lu");
    (0x229,0x229,"Ll"); (0x22a,0x22a,"Lu"); (0x22b,0x22b,"Ll");
    (0x22c,0x22c,"Lu"); (0x22d,0x22d,"Ll"); (0x22e,0x22e,"Lu");
    (0x22f,0x22f,"Ll"); (0x230,0x230,"Lu"); (0x231,0x231,"Ll");
    (0x232,0x232,"Lu"); (0x233,0x239,"Ll"); (0x23a,0x23b,"Lu");
    (0x23c,0x23c,"Ll"); (0x23d,0x23e,"Lu"); (0x23f,0x240,"Ll");
    (0x241,0x241,"Lu"); (0x242,0x242,"Ll"); (0x243,0x246,"Lu");
    (0x247,0x247,"Ll"); (0x248,0x248,"Lu"); (0x249,0x249,"Ll");
    (0x24a,0x24a,"Lu"); (0x24b,0x24b,"Ll"); (0x24c,0x24c,"Lu");
    (0x24d,0x24d,"Ll"); (0x24e,0x24e,"Lu"); (0x24f,0x293,"Ll");
    (0x294,0x294,"Lo"); (0x295,0x2af,"Ll"); (0x2b0,0x2c1,"Lm");
    (0x2c2,0x2c5,"Sk"); (0x2c6,0x2d1,"Lm"); (0x2d2,0x2df,"Sk");
    (0x2e0,0x2e4,"Lm"); (0x2e5,0x2eb,"Sk"); (0x2ec,0x2ec,"Lm");
    (0x2ed,0x2ed,"Sk"); (0x2ee,0x2ee,"Lm"); (0x2ef,0x2ff,"Sk");
    (0x300,0x36f,"Mn"); (0x370,0x370,"Lu"); (0x371,0x371,"Ll");
    (0x372,0x372,"Lu"); (0x373,0x373,"Ll"); (0x374,0x374,"Lm");
    (0x375,0x375,"Sk"); (0x376,0x376,"Lu"); (0x377,0x377,"Ll");
    (0x37a,0x37a,"Lm"); (0x37b,0x37d,"Ll"); (0x37e,0x37e,"Po");
    (0x384,0x385,"Sk"); (0x386,0x386,"Lu"); (0x387,0x387,"Po");
    (0x388,0x38a,"Lu"); (0x38c,0x38c,"Lu"); (0x38e,0x38f,"Lu");
    (0x390,0x390,"Ll"); (0x391,0x3a1,"Lu"); (0x3a3,0x3ab,"Lu");
    (0x3ac,0x3ce,"Ll"); (0x3cf,0x3cf,"Lu"); (0x3d0,0x3d1,"Ll");
    (0x3d2,0x3d4,"Lu"); (0x3d5,0x3d7,"Ll"); (0x3d8,0x3d8,"Lu");
    (0x3d9,0x3d9,"Ll"); (0x3da,0x3da,"Lu"); (0x3db,0x3db,"Ll");
    (0x3dc,0x3dc,"Lu"); (0x3dd,0x3dd,"Ll"); (0x3de,0x3de,"Lu");
    (0x3df,0x3df,"Ll"); (0x3e0,0x3e0,"Lu"); (0x3e1,0x3e1,"Ll");
    (0x3e2,0x3e2,"Lu"); (0x3e3,0x3e3,"Ll"); (0x3e4,0x3e4,"Lu");
    (0x3e5,0x3e5,"Ll"); (0x3e6,0x3e6,"Lu"); (0x3e7,0x3e7,"Ll");
    (0x3e8,0x3e8,"Lu"); (0x3e9,0x3e9,"Ll"); (0x3ea,0x3ea,"Lu");
    (0x3eb,0x3eb,"Ll"); (0x3ec,0x3ec,"Lu"); (0x3ed,0x3ed,"Ll");
    (0x3ee,0x3ee,"Lu"); (0x3ef,0x3f3,"Ll"); (0x3f4,0x3f4,"Lu");
    (0x3f5,0x3f5,"Ll"); (0x3f6,0x3f6,"Sm"); (0x3f7,0x3f7,"Lu");
    (0x3f8,0x3f8,"Ll"); (0x3f9,0x3fa,"Lu"); (0x3fb,0x3fc,"Ll");
    (0x3fd,0x42f,"Lu"); (0x430,0x45f,"Ll"); (0x460,0x460,"Lu");
    (0x461,0x461,"Ll"); (0x462,0x462,"Lu"); (0x463,0x463,"Ll");
    (0x464,0x464,"Lu"); (0x465,0x465,"Ll"); (0x466,0x466,"Lu");
    (0x467,0x467,"Ll"); (0x468,0x468,"Lu"); (0x469,0x469,"Ll");
    (0x46a,0x46a,"Lu"); (0x46b,0x46b,"Ll"); (0x46c,0x46c,"Lu");
    (0x46d,0x46d,"Ll"); (0x46e,0x46e,"Lu"); (0x46f,0x46f,"Ll");
    (0x470,0x470,"Lu"); (0x471,0x471,"Ll"); (0x472,0x472,"Lu");
    (0x473,0x473,"Ll"); (0x474,0x474,"Lu"); (0x475,0x475,"Ll");
    (0x476,0x476,"Lu"); (0x477,0x477,"Ll"); (0x478,0x478,"Lu");
    (0x479,0x479,"Ll"); (0x47a,0x47a,"Lu"); (0x47b,0x47b,"Ll");
    (0x47c,0x47c,"Lu"); (0x47d,0x47d,"Ll"); (0x47e,0x47e,"Lu");
    (0x47f,0x47f,"Ll"); (0x480,0x480,"Lu"); (0x481,0x481,"Ll");
    (0x482,0x482,"So"); (0x483,0x487,"Mn"); (0x488,0x489,"Me");
    (0x48a,0x48a,"Lu"); (0x48b,0x48b,"Ll"); (0x48c,0x48c,"Lu");
    (0x48d,0x48d,"Ll"); (0x48e,0x48e,"Lu"); (0x48f,0x48f,"Ll");
    (0x490,0x490,"Lu"); (0x491,0x491,"Ll"); (0x492,0x492,"Lu");
    (0x493,0x493,"Ll"); (0x494,0x494,"Lu"); (0x495,0x495,"Ll");
    (0x496,0x496,"Lu"); (0x497,0x497,"Ll"); (0x498,0x498,"Lu");
    (0x499,0x499,"Ll"); (0x49a,0x49a,"Lu"); (0x49b,0x49b,"Ll");
    (0x49c,0x49c,"Lu"); (0x49d,0x49d,"Ll"); (0x49e,0x49e,"Lu");
    (0x49f,0x49f,"Ll"); (0x4a0,0x4a0,"Lu"); (0x4a1,0x4a1,"Ll");
    (0x4a2,0x4a2,"Lu"); (0x4a3,0x4a3,"Ll"); (0x4a4,0x4a4,"Lu");
    (0x4a5,0x4a5,"Ll"); (0x4a6,0x4a6,"Lu"); (0x4a7,0x4a7,"Ll");
    (0x4a8,0x4a8,"Lu"); (0x4a9,0x4a9,"Ll"); (0x4aa,0x4aa,"Lu");
    (0x4ab,0x4ab,"Ll"); (0x4ac,0x4ac,"Lu"); (0x4ad,0x4ad,"Ll");
    (0x4ae,0x4ae,"Lu"); (0x4af,0x4af,"Ll"); (0x4b0,0x4b0,"Lu");
    (0x4b1,0x4b1,"Ll"); (0x4b2,0x4b2,"Lu"); (0x4b3,0x4b3,"Ll");
    (0x4b4,0x4b4,"Lu"); (0x4b5,0x4b5,"Ll"); (0x4b6,0x4b6,"Lu");
    (0x4b7,0x4b7,"Ll"); (0x4b8,0x4b8,"Lu"); (0x4b9,0x4b9,"Ll");
    (0x4ba,0x4ba,"Lu"); (0x4bb,0x4bb,"Ll"); (0x4bc,0x4bc,"Lu");
    (0x4bd,0x4bd,"Ll"); (0x4be,0x4be,"Lu"); (0x4bf,0x4bf,"Ll");
    (0x4c0,0x4c1,"Lu"); (0x4c2,0x4c2,"Ll"); (0x4c3,0x4c3,"Lu");
    (0x4c4,0x4c4,"Ll"); (0x4c5,0x4c5,"Lu"); (0x4c6,0x4c6,"Ll");
    (0x4c7,0x4c7,"Lu"); (0x4c8,0x4c8,"Ll"); (0x4c9,0x4c9,"Lu");
    (0x4ca,0x4ca,"Ll"); (0x4cb,0x4cb,"Lu"); (0x4cc,0x4cc,"Ll");
    (0x4cd,0x4cd,"Lu"); (0x4ce,0x4cf,"Ll"); (0x4d0,0x4d0,"Lu");
    (0x4d1,0x4d1,"Ll"); (0x4d2,0x4d2,"Lu"); (0x4d3,0x4d3,"Ll");
    (0x4d4,0x4d4,"Lu"); (0x4d5,0x4d5,"Ll"); (0x4d6,0x4d6,"Lu");
    (0x4d7,0x4d7,"Ll"); (0x4d8,0x4d8,"Lu"); (0x4d9,0x4d9,"Ll");
    (0x4da,0x4da,"Lu"); (0x4db,0x4db,"Ll"); (0x4dc,0x4dc,"Lu");
    (0x4dd,0x4dd,"Ll"); (0x4de,0x4de,"Lu"); (0x4df,0x4df,"Ll");
    (0x4e0,0x4e0,"Lu"); (0x4e1,0x4e1,"Ll"); (0x4e2,0x4e2,"Lu");
    (0x4e3,0x4e3,"Ll"); (0x4e4,0x4e4,"Lu"); (0x4e5,0x4e5,"Ll");
    (0x4e6,0x4e6,"Lu"); (0x4e7,0x4e7,"Ll"); (0x4e8,0x4e8,"Lu");
    (0x4e9,0x4e9,"Ll"); (0x4ea,0x4ea,"Lu"); (0x4eb,0x4eb,"Ll");
    (0x4ec,0x4ec,"Lu"); (0x4ed,0x4ed,"Ll"); (0x4ee,0x4ee,"Lu");
    (0x4ef,0x4ef,"Ll"); (0x4f0,0x4f0,"Lu"); (0x4f1,0x4f1,"Ll");
    (0x4f2,0x4f2,"Lu"); (0x4f3,0x4f3,"Ll"); (0x4f4,0x4f4,"Lu");
    (0x4f5,0x4f5,"Ll"); (0x4f6,0x4f6,"Lu"); (0x4f7,0x4f7,"Ll");
    (0x4f8,0x4f8,"Lu"); (0x4f9,0x4f9,"Ll"); (0x4fa,0x4fa,"Lu");
    (0x4fb,0x4fb,"Ll"); (0x4fc,0x4fc,"Lu"); (0x4fd,0x4fd,"Ll");
    (0x4fe,0x4fe,"Lu"); (0x4ff,0x4ff,"Ll"); (0x500,0x500,"Lu");
    (0x501,0x501,"Ll"); (0x502,0x502,"Lu"); (0x503,0x503,"Ll");
    (0x504,0x504,"Lu"); (0x505,0x505,"Ll"); (0x506,0x506,"Lu");
    (0x507,0x507,"Ll"); (0x508,0x508,"Lu"); (0x509,0x509,"Ll");
    (0x50a,0x50a,"Lu"); (0x50b,0x50b,"Ll"); (0x50c,0x50c,"Lu");
    (0x50d,0x50d,"Ll"); (0x50e,0x50e,"Lu"); (0x50f,0x50f,"Ll");
    (0x510,0x510,"Lu"); (0x511,0x511,"Ll"); (0x512,0x512,"Lu");
    (0x513,0x513,"Ll"); (0x514,0x514,"Lu"); (0x515,0x515,"Ll");
    (0x516,0x516,"Lu"); (0x517,0x517,"Ll"); (0x518,0x518,"Lu");
    (0x519,0x519,"Ll"); (0x51a,0x51a,"Lu"); (0x51b,0x51b,"Ll");
    (0x51c,0x51c,"Lu"); (0x51d,0x51d,"Ll"); (0x51e,0x51e,"Lu");
    (0x51f,0x51f,"Ll"); (0x520,0x520,"Lu"); (0x521,0x521,"Ll");
    (0x522,0x522,"Lu"); (0x523,0x523,"Ll"); (0x524,0x524,"Lu");
    (0x525,0x525,"Ll"); (0x526,0x526,"Lu"); (0x527,0x527,"Ll");
    (0x531,0x556,"Lu"); (0x559,0x559,"Lm"); (0x55a,0x55f,"Po");
    (0x561,0x587,"Ll"); (0x589,0x589,"Po"); (0x58a,0x58a,"Pd");
    (0x58f,0x58f,"Sc"); (0x591,0x5bd,"Mn"); (0x5be,0x5be,"Pd");
    (0x5bf,0x5bf,"Mn"); (0x5c0,0x5c0,"Po"); (0x5c1,0x5c2,"Mn");
    (0x5c3,0x5c3,"Po"); (0x5c4,0x5c5,"Mn"); (0x5c6,0x5c6,"Po");
    (0x5c7,0x5c7,"Mn"); (0x5d0,0x5ea,"Lo"); (0x5f0,0x5f2,"Lo");
    (0x5f3,0x5f4,"Po"); (0x600,0x604,"Cf"); (0x606,0x608,"Sm");
    (0x609,0x60a,"Po"); (0x60b,0x60b,"Sc"); (0x60c,0x60d,"Po");
    (0x60e,0x60f,"So"); (0x610,0x61a,"Mn"); (0x61b,0x61b,"Po");
    (0x61e,0x61f,"Po"); (0x620,0x63f,"Lo"); (0x640,0x640,"Lm");
    (0x641,0x64a,"Lo"); (0x64b,0x65f,"Mn"); (0x660,0x669,"Nd");
    (0x66a,0x66d,"Po"); (0x66e,0x66f,"Lo"); (0x670,0x670,"Mn");
    (0x671,0x6d3,"Lo"); (0x6d4,0x6d4,"Po"); (0x6d5,0x6d5,"Lo");
    (0x6d6,0x6dc,"Mn"); (0x6dd,0x6dd,"Cf"); (0x6de,0x6de,"So");
    (0x6df,0x6e4,"Mn"); (0x6e5,0x6e6,"Lm"); (0x6e7,0x6e8,"Mn");
    (0x6e9,0x6e9,"So"); (0x6ea,0x6ed,"Mn"); (0x6ee,0x6ef,"Lo");
    (0x6f0,0x6f9,"Nd"); (0x6fa,0x6fc,"Lo"); (0x6fd,0x6fe,"So");
    (0x6ff,0x6ff,"Lo"); (0x700,0x70d,"Po"); (0x70f,0x70f,"Cf");
    (0x710,0x710,"Lo"); (0x711,0x711,"Mn"); (0x712,0x72f,"Lo");
    (0x730,0x74a,"Mn"); (0x74d,0x7a5,"Lo"); (0x7a6,0x7b0,"Mn");
    (0x7b1,0x7b1,"Lo"); (0x7c0,0x7c9,"Nd"); (0x7ca,0x7ea,"Lo");
    (0x7eb,0x7f3,"Mn"); (0x7f4,0x7f5,"Lm"); (0x7f6,0x7f6,"So");
    (0x7f7,0x7f9,"Po"); (0x7fa,0x7fa,"Lm"); (0x800,0x815,"Lo");
    (0x816,0x819,"Mn"); (0x81a,0x81a,"Lm"); (0x81b,0x823,"Mn");
    (0x824,0x824,"Lm"); (0x825,0x827,"Mn"); (0x828,0x828,"Lm");
    (0x829,0x82d,"Mn"); (0x830,0x83e,"Po"); (0x840,0x858,"Lo");
    (0x859,0x85b,"Mn"); (0x85e,0x85e,"Po"); (0x8a0,0x8a0,"Lo");
    (0x8a2,0x8ac,"Lo"); (0x8e4,0x8fe,"Mn"); (0x900,0x902,"Mn");
    (0x903,0x903,"Mc"); (0x904,0x939,"Lo"); (0x93a,0x93a,"Mn");
    (0x93b,0x93b,"Mc"); (0x93c,0x93c,"Mn"); (0x93d,0x93d,"Lo");
    (0x93e,0x940,"Mc"); (0x941,0x948,"Mn"); (0x949,0x94c,"Mc");
    (0x94d,0x94d,"Mn"); (0x94e,0x94f,"Mc"); (0x950,0x950,"Lo");
    (0x951,0x957,"Mn"); (0x958,0x961,"Lo"); (0x962,0x963,"Mn");
    (0x964,0x965,"Po"); (0x966,0x96f,"Nd"); (0x970,0x970,"Po");
    (0x971,0x971,"Lm"); (0x972,0x977,"Lo"); (0x979,0x97f,"Lo");
    (0x981,0x981,"Mn"); (0x982,0x983,"Mc"); (0x985,0x98c,"Lo");
    (0x98f,0x990,"Lo"); (0x993,0x9a8,"Lo"); (0x9aa,0x9b0,"Lo");
    (0x9b2,0x9b2,"Lo"); (0x9b6,0x9b9,"Lo"); (0x9bc,0x9bc,"Mn");
    (0x9bd,0x9bd,"Lo"); (0x9be,0x9c0,"Mc"); (0x9c1,0x9c4,"Mn");
    (0x9c7,0x9c8,"Mc"); (0x9cb,0x9cc,"Mc"); (0x9cd,0x9cd,"Mn");
    (0x9ce,0x9ce,"Lo"); (0x9d7,0x9d7,"Mc"); (0x9dc,0x9dd,"Lo");
    (0x9df,0x9e1,"Lo"); (0x9e2,0x9e3,"Mn"); (0x9e6,0x9ef,"Nd");
    (0x9f0,0x9f1,"Lo"); (0x9f2,0x9f3,"Sc"); (0x9f4,0x9f9,"No");
    (0x9fa,0x9fa,"So"); (0x9fb,0x9fb,"Sc"); (0xa01,0xa02,"Mn");
    (0xa03,0xa03,"Mc"); (0xa05,0xa0a,"Lo"); (0xa0f,0xa10,"Lo");
    (0xa13,0xa28,"Lo"); (0xa2a,0xa30,"Lo"); (0xa32,0xa33,"Lo");
    (0xa35,0xa36,"Lo"); (0xa38,0xa39,"Lo"); (0xa3c,0xa3c,"Mn");
    (0xa3e,0xa40,"Mc"); (0xa41,0xa42,"Mn"); (0xa47,0xa48,"Mn");
    (0xa4b,0xa4d,"Mn"); (0xa51,0xa51,"Mn"); (0xa59,0xa5c,"Lo");
    (0xa5e,0xa5e,"Lo"); (0xa66,0xa6f,"Nd"); (0xa70,0xa71,"Mn");
    (0xa72,0xa74,"Lo"); (0xa75,0xa75,"Mn"); (0xa81,0xa82,"Mn");
    (0xa83,0xa83,"Mc"); (0xa85,0xa8d,"Lo"); (0xa8f,0xa91,"Lo");
    (0xa93,0xaa8,"Lo"); (0xaaa,0xab0,"Lo"); (0xab2,0xab3,"Lo");
    (0xab5,0xab9,"Lo"); (0xabc,0xabc,"Mn"); (0xabd,0xabd,"Lo");
    (0xabe,0xac0,"Mc"); (0xac1,0xac5,"Mn"); (0xac7,0xac8,"Mn");
    (0xac9,0xac9,"Mc"); (0xacb,0xacc,"Mc"); (0xacd,0xacd,"Mn");
    (0xad0,0xad0,"Lo"); (0xae0,0xae1,"Lo"); (0xae2,0xae3,"Mn");
    (0xae6,0xaef,"Nd"); (0xaf0,0xaf0,"Po"); (0xaf1,0xaf1,"Sc");
    (0xb01,0xb01,"Mn"); (0xb02,0xb03,"Mc"); (0xb05,0xb0c,"Lo");
    (0xb0f,0xb10,"Lo"); (0xb13,0xb28,"Lo"); (0xb2a,0xb30,"Lo");
    (0xb32,0xb33,"Lo"); (0xb35,0xb39,"Lo"); (0xb3c,0xb3c,"Mn");
    (0xb3d,0xb3d,"Lo"); (0xb3e,0xb3e,"Mc"); (0xb3f,0xb3f,"Mn");
    (0xb40,0xb40,"Mc"); (0xb41,0xb44,"Mn"); (0xb47,0xb48,"Mc");
    (0xb4b,0xb4c,"Mc"); (0xb4d,0xb4d,"Mn"); (0xb56,0xb56,"Mn");
    (0xb57,0xb57,"Mc"); (0xb5c,0xb5d,"Lo"); (0xb5f,0xb61,"Lo");
    (0xb62,0xb63,"Mn"); (0xb66,0xb6f,"Nd"); (0xb70,0xb70,"So");
    (0xb71,0xb71,"Lo"); (0xb72,0xb77,"No"); (0xb82,0xb82,"Mn");
    (0xb83,0xb83,"Lo"); (0xb85,0xb8a,"Lo"); (0xb8e,0xb90,"Lo");
    (0xb92,0xb95,"Lo"); (0xb99,0xb9a,"Lo"); (0xb9c,0xb9c,"Lo");
    (0xb9e,0xb9f,"Lo"); (0xba3,0xba4,"Lo"); (0xba8,0xbaa,"Lo");
    (0xbae,0xbb9,"Lo"); (0xbbe,0xbbf,"Mc"); (0xbc0,0xbc0,"Mn");
    (0xbc1,0xbc2,"Mc"); (0xbc6,0xbc8,"Mc"); (0xbca,0xbcc,"Mc");
    (0xbcd,0xbcd,"Mn"); (0xbd0,0xbd0,"Lo"); (0xbd7,0xbd7,"Mc");
    (0xbe6,0xbef,"Nd"); (0xbf0,0xbf2,"No"); (0xbf3,0xbf8,"So");
    (0xbf9,0xbf9,"Sc"); (0xbfa,0xbfa,"So"); (0xc01,0xc03,"Mc");
    (0xc05,0xc0c,"Lo"); (0xc0e,0xc10,"Lo"); (0xc12,0xc28,"Lo");
    (0xc2a,0xc33,"Lo"); (0xc35,0xc39,"Lo"); (0xc3d,0xc3d,"Lo");
    (0xc3e,0xc40,"Mn"); (0xc41,0xc44,"Mc"); (0xc46,0xc48,"Mn");
    (0xc4a,0xc4d,"Mn"); (0xc55,0xc56,"Mn"); (0xc58,0xc59,"Lo");
    (0xc60,0xc61,"Lo"); (0xc62,0xc63,"Mn"); (0xc66,0xc6f,"Nd");
    (0xc78,0xc7e,"No"); (0xc7f,0xc7f,"So"); (0xc82,0xc83,"Mc");
    (0xc85,0xc8c,"Lo"); (0xc8e,0xc90,"Lo"); (0xc92,0xca8,"Lo");
    (0xcaa,0xcb3,"Lo"); (0xcb5,0xcb9,"Lo"); (0xcbc,0xcbc,"Mn");
    (0xcbd,0xcbd,"Lo"); (0xcbe,0xcbe,"Mc"); (0xcbf,0xcbf,"Mn");
    (0xcc0,0xcc4,"Mc"); (0xcc6,0xcc6,"Mn"); (0xcc7,0xcc8,"Mc");
    (0xcca,0xccb,"Mc"); (0xccc,0xccd,"Mn"); (0xcd5,0xcd6,"Mc");
    (0xcde,0xcde,"Lo"); (0xce0,0xce1,"Lo"); (0xce2,0xce3,"Mn");
    (0xce6,0xcef,"Nd"); (0xcf1,0xcf2,"Lo"); (0xd02,0xd03,"Mc");
    (0xd05,0xd0c,"Lo"); (0xd0e,0xd10,"Lo"); (0xd12,0xd3a,"Lo");
    (0xd3d,0xd3d,"Lo"); (0xd3e,0xd40,"Mc"); (0xd41,0xd44,"Mn");
    (0xd46,0xd48,"Mc"); (0xd4a,0xd4c,"Mc"); (0xd4d,0xd4d,"Mn");
    (0xd4e,0xd4e,"Lo"); (0xd57,0xd57,"Mc"); (0xd60,0xd61,"Lo");
    (0xd62,0xd63,"Mn"); (0xd66,0xd6f,"Nd"); (0xd70,0xd75,"No");
    (0xd79,0xd79,"So"); (0xd7a,0xd7f,"Lo"); (0xd82,0xd83,"Mc");
    (0xd85,0xd96,"Lo"); (0xd9a,0xdb1,"Lo"); (0xdb3,0xdbb,"Lo");
    (0xdbd,0xdbd,"Lo"); (0xdc0,0xdc6,"Lo"); (0xdca,0xdca,"Mn");
    (0xdcf,0xdd1,"Mc"); (0xdd2,0xdd4,"Mn"); (0xdd6,0xdd6,"Mn");
    (0xdd8,0xddf,"Mc"); (0xdf2,0xdf3,"Mc"); (0xdf4,0xdf4,"Po");
    (0xe01,0xe30,"Lo"); (0xe31,0xe31,"Mn"); (0xe32,0xe33,"Lo");
    (0xe34,0xe3a,"Mn"); (0xe3f,0xe3f,"Sc"); (0xe40,0xe45,"Lo");
    (0xe46,0xe46,"Lm"); (0xe47,0xe4e,"Mn"); (0xe4f,0xe4f,"Po");
    (0xe50,0xe59,"Nd"); (0xe5a,0xe5b,"Po"); (0xe81,0xe82,"Lo");
    (0xe84,0xe84,"Lo"); (0xe87,0xe88,"Lo"); (0xe8a,0xe8a,"Lo");
    (0xe8d,0xe8d,"Lo"); (0xe94,0xe97,"Lo"); (0xe99,0xe9f,"Lo");
    (0xea1,0xea3,"Lo"); (0xea5,0xea5,"Lo"); (0xea7,0xea7,"Lo");
    (0xeaa,0xeab,"Lo"); (0xead,0xeb0,"Lo"); (0xeb1,0xeb1,"Mn");
    (0xeb2,0xeb3,"Lo"); (0xeb4,0xeb9,"Mn"); (0xebb,0xebc,"Mn");
    (0xebd,0xebd,"Lo"); (0xec0,0xec4,"Lo"); (0xec6,0xec6,"Lm");
    (0xec8,0xecd,"Mn"); (0xed0,0xed9,"Nd"); (0xedc,0xedf,"Lo");
    (0xf00,0xf00,"Lo"); (0xf01,0xf03,"So"); (0xf04,0xf12,"Po");
    (0xf13,0xf13,"So"); (0xf14,0xf14,"Po"); (0xf15,0xf17,"So");
    (0xf18,0xf19,"Mn"); (0xf1a,0xf1f,"So"); (0xf20,0xf29,"Nd");
    (0xf2a,0xf33,"No"); (0xf34,0xf34,"So"); (0xf35,0xf35,"Mn");
    (0xf36,0xf36,"So"); (0xf37,0xf37,"Mn"); (0xf38,0xf38,"So");
    (0xf39,0xf39,"Mn"); (0xf3a,0xf3a,"Ps"); (0xf3b,0xf3b,"Pe");
    (0xf3c,0xf3c,"Ps"); (0xf3d,0xf3d,"Pe"); (0xf3e,0xf3f,"Mc");
    (0xf40,0xf47,"Lo"); (0xf49,0xf6c,"Lo"); (0xf71,0xf7e,"Mn");
    (0xf7f,0xf7f,"Mc"); (0xf80,0xf84,"Mn"); (0xf85,0xf85,"Po");
    (0xf86,0xf87,"Mn"); (0xf88,0xf8c,"Lo"); (0xf8d,0xf97,"Mn");
    (0xf99,0xfbc,"Mn"); (0xfbe,0xfc5,"So"); (0xfc6,0xfc6,"Mn");
    (0xfc7,0xfcc,"So"); (0xfce,0xfcf,"So"); (0xfd0,0xfd4,"Po");
    (0xfd5,0xfd8,"So"); (0xfd9,0xfda,"Po"); (0x1000,0x102a,"Lo");
    (0x102b,0x102c,"Mc"); (0x102d,0x1030,"Mn"); (0x1031,0x1031,"Mc");
    (0x1032,0x1037,"Mn"); (0x1038,0x1038,"Mc"); (0x1039,0x103a,"Mn");
    (0x103b,0x103c,"Mc"); (0x103d,0x103e,"Mn"); (0x103f,0x103f,"Lo");
    (0x1040,0x1049,"Nd"); (0x104a,0x104f,"Po"); (0x1050,0x1055,"Lo");
    (0x1056,0x1057,"Mc"); (0x1058,0x1059,"Mn"); (0x105a,0x105d,"Lo");
    (0x105e,0x1060,"Mn"); (0x1061,0x1061,"Lo"); (0x1062,0x1064,"Mc");
    (0x1065,0x1066,"Lo"); (0x1067,0x106d,"Mc"); (0x106e,0x1070,"Lo");
    (0x1071,0x1074,"Mn"); (0x1075,0x1081,"Lo"); (0x1082,0x1082,"Mn");
    (0x1083,0x1084,"Mc"); (0x1085,0x1086,"Mn"); (0x1087,0x108c,"Mc");
    (0x108d,0x108d,"Mn"); (0x108e,0x108e,"Lo"); (0x108f,0x108f,"Mc");
    (0x1090,0x1099,"Nd"); (0x109a,0x109c,"Mc"); (0x109d,0x109d,"Mn");
    (0x109e,0x109f,"So"); (0x10a0,0x10c5,"Lu"); (0x10c7,0x10c7,"Lu");
    (0x10cd,0x10cd,"Lu"); (0x10d0,0x10fa,"Lo"); (0x10fb,0x10fb,"Po");
    (0x10fc,0x10fc,"Lm"); (0x10fd,0x1248,"Lo"); (0x124a,0x124d,"Lo");
    (0x1250,0x1256,"Lo"); (0x1258,0x1258,"Lo"); (0x125a,0x125d,"Lo");
    (0x1260,0x1288,"Lo"); (0x128a,0x128d,"Lo"); (0x1290,0x12b0,"Lo");
    (0x12b2,0x12b5,"Lo"); (0x12b8,0x12be,"Lo"); (0x12c0,0x12c0,"Lo");
    (0x12c2,0x12c5,"Lo"); (0x12c8,0x12d6,"Lo"); (0x12d8,0x1310,"Lo");
    (0x1312,0x1315,"Lo"); (0x1318,0x135a,"Lo"); (0x135d,0x135f,"Mn");
    (0x1360,0x1368,"Po"); (0x1369,0x137c,"No"); (0x1380,0x138f,"Lo");
    (0x1390,0x1399,"So"); (0x13a0,0x13f4,"Lo"); (0x1400,0x1400,"Pd");
    (0x1401,0x166c,"Lo"); (0x166d,0x166e,"Po"); (0x166f,0x167f,"Lo");
    (0x1680,0x1680,"Zs"); (0x1681,0x169a,"Lo"); (0x169b,0x169b,"Ps");
    (0x169c,0x169c,"Pe"); (0x16a0,0x16ea,"Lo"); (0x16eb,0x16ed,"Po");
    (0x16ee,0x16f0,"Nl"); (0x1700,0x170c,"Lo"); (0x170e,0x1711,"Lo");
    (0x1712,0x1714,"Mn"); (0x1720,0x1731,"Lo"); (0x1732,0x1734,"Mn");
    (0x1735,0x1736,"Po"); (0x1740,0x1751,"Lo"); (0x1752,0x1753,"Mn");
    (0x1760,0x176c,"Lo"); (0x176e,0x1770,"Lo"); (0x1772,0x1773,"Mn");
    (0x1780,0x17b3,"Lo"); (0x17b4,0x17b5,"Mn"); (0x17b6,0x17b6,"Mc");
    (0x17b7,0x17bd,"Mn"); (0x17be,0x17c5,"Mc"); (0x17c6,0x17c6,"Mn");
    (0x17c7,0x17c8,"Mc"); (0x17c9,0x17d3,"Mn"); (0x17d4,0x17d6,"Po");
    (0x17d7,0x17d7,"Lm"); (0x17d8,0x17da,"Po"); (0x17db,0x17db,"Sc");
    (0x17dc,0x17dc,"Lo"); (0x17dd,0x17dd,"Mn"); (0x17e0,0x17e9,"Nd");
    (0x17f0,0x17f9,"No"); (0x1800,0x1805,"Po"); (0x1806,0x1806,"Pd");
    (0x1807,0x180a,"Po"); (0x180b,0x180d,"Mn"); (0x180e,0x180e,"Zs");
    (0x1810,0x1819,"Nd"); (0x1820,0x1842,"Lo"); (0x1843,0x1843,"Lm");
    (0x1844,0x1877,"Lo"); (0x1880,0x18a8,"Lo"); (0x18a9,0x18a9,"Mn");
    (0x18aa,0x18aa,"Lo"); (0x18b0,0x18f5,"Lo"); (0x1900,0x191c,"Lo");
    (0x1920,0x1922,"Mn"); (0x1923,0x1926,"Mc"); (0x1927,0x1928,"Mn");
    (0x1929,0x192b,"Mc"); (0x1930,0x1931,"Mc"); (0x1932,0x1932,"Mn");
    (0x1933,0x1938,"Mc"); (0x1939,0x193b,"Mn"); (0x1940,0x1940,"So");
    (0x1944,0x1945,"Po"); (0x1946,0x194f,"Nd"); (0x1950,0x196d,"Lo");
    (0x1970,0x1974,"Lo"); (0x1980,0x19ab,"Lo"); (0x19b0,0x19c0,"Mc");
    (0x19c1,0x19c7,"Lo"); (0x19c8,0x19c9,"Mc"); (0x19d0,0x19d9,"Nd");
    (0x19da,0x19da,"No"); (0x19de,0x19ff,"So"); (0x1a00,0x1a16,"Lo");
    (0x1a17,0x1a18,"Mn"); (0x1a19,0x1a1b,"Mc"); (0x1a1e,0x1a1f,"Po");
    (0x1a20,0x1a54,"Lo"); (0x1a55,0x1a55,"Mc"); (0x1a56,0x1a56,"Mn");
    (0x1a57,0x1a57,"Mc"); (0x1a58,0x1a5e,"Mn"); (0x1a60,0x1a60,"Mn");
    (0x1a61,0x1a61,"Mc"); (0x1a62,0x1a62,"Mn"); (0x1a63,0x1a64,"Mc");
    (0x1a65,0x1a6c,"Mn"); (0x1a6d,0x1a72,"Mc"); (0x1a73,0x1a7c,"Mn");
    (0x1a7f,0x1a7f,"Mn"); (0x1a80,0x1a89,"Nd"); (0x1a90,0x1a99,"Nd");
    (0x1aa0,0x1aa6,"Po"); (0x1aa7,0x1aa7,"Lm"); (0x1aa8,0x1aad,"Po");
    (0x1b00,0x1b03,"Mn"); (0x1b04,0x1b04,"Mc"); (0x1b05,0x1b33,"Lo");
    (0x1b34,0x1b34,"Mn"); (0x1b35,0x1b35,"Mc"); (0x1b36,0x1b3a,"Mn");
    (0x1b3b,0x1b3b,"Mc"); (0x1b3c,0x1b3c,"Mn"); (0x1b3d,0x1b41,"Mc");
    (0x1b42,0x1b42,"Mn"); (0x1b43,0x1b44,"Mc"); (0x1b45,0x1b4b,"Lo");
    (0x1b50,0x1b59,"Nd"); (0x1b5a,0x1b60,"Po"); (0x1b61,0x1b6a,"So");
    (0x1b6b,0x1b73,"Mn"); (0x1b74,0x1b7c,"So"); (0x1b80,0x1b81,"Mn");
    (0x1b82,0x1b82,"Mc"); (0x1b83,0x1ba0,"Lo"); (0x1ba1,0x1ba1,"Mc");
    (0x1ba2,0x1ba5,"Mn"); (0x1ba6,0x1ba7,"Mc"); (0x1ba8,0x1ba9,"Mn");
    (0x1baa,0x1baa,"Mc"); (0x1bab,0x1bab,"Mn"); (0x1bac,0x1bad,"Mc");
    (0x1bae,0x1baf,"Lo"); (0x1bb0,0x1bb9,"Nd"); (0x1bba,0x1be5,"Lo");
    (0x1be6,0x1be6,"Mn"); (0x1be7,0x1be7,"Mc"); (0x1be8,0x1be9,"Mn");
    (0x1bea,0x1bec,"Mc"); (0x1bed,0x1bed,"Mn"); (0x1bee,0x1bee,"Mc");
    (0x1bef,0x1bf1,"Mn"); (0x1bf2,0x1bf3,"Mc"); (0x1bfc,0x1bff,"Po");
    (0x1c00,0x1c23,"Lo"); (0x1c24,0x1c2b,"Mc"); (0x1c2c,0x1c33,"Mn");
    (0x1c34,0x1c35,"Mc"); (0x1c36,0x1c37,"Mn"); (0x1c3b,0x1c3f,"Po");
    (0x1c40,0x1c49,"Nd"); (0x1c4d,0x1c4f,"Lo"); (0x1c50,0x1c59,"Nd");
    (0x1c5a,0x1c77,"Lo"); (0x1c78,0x1c7d,"Lm"); (0x1c7e,0x1c7f,"Po");
    (0x1cc0,0x1cc7,"Po"); (0x1cd0,0x1cd2,"Mn"); (0x1cd3,0x1cd3,"Po");
    (0x1cd4,0x1ce0,"Mn"); (0x1ce1,0x1ce1,"Mc"); (0x1ce2,0x1ce8,"Mn");
    (0x1ce9,0x1cec,"Lo"); (0x1ced,0x1ced,"Mn"); (0x1cee,0x1cf1,"Lo");
    (0x1cf2,0x1cf3,"Mc"); (0x1cf4,0x1cf4,"Mn"); (0x1cf5,0x1cf6,"Lo");
    (0x1d00,0x1d2b,"Ll"); (0x1d2c,0x1d6a,"Lm"); (0x1d6b,0x1d77,"Ll");
    (0x1d78,0x1d78,"Lm"); (0x1d79,0x1d9a,"Ll"); (0x1d9b,0x1dbf,"Lm");
    (0x1dc0,0x1de6,"Mn"); (0x1dfc,0x1dff,"Mn"); (0x1e00,0x1e00,"Lu");
    (0x1e01,0x1e01,"Ll"); (0x1e02,0x1e02,"Lu"); (0x1e03,0x1e03,"Ll");
    (0x1e04,0x1e04,"Lu"); (0x1e05,0x1e05,"Ll"); (0x1e06,0x1e06,"Lu");
    (0x1e07,0x1e07,"Ll"); (0x1e08,0x1e08,"Lu"); (0x1e09,0x1e09,"Ll");
    (0x1e0a,0x1e0a,"Lu"); (0x1e0b,0x1e0b,"Ll"); (0x1e0c,0x1e0c,"Lu");
    (0x1e0d,0x1e0d,"Ll"); (0x1e0e,0x1e0e,"Lu"); (0x1e0f,0x1e0f,"Ll");
    (0x1e10,0x1e10,"Lu"); (0x1e11,0x1e11,"Ll"); (0x1e12,0x1e12,"Lu");
    (0x1e13,0x1e13,"Ll"); (0x1e14,0x1e14,"Lu"); (0x1e15,0x1e15,"Ll");
    (0x1e16,0x1e16,"Lu"); (0x1e17,0x1e17,"Ll"); (0x1e18,0x1e18,"Lu");
    (0x1e19,0x1e19,"Ll"); (0x1e1a,0x1e1a,"Lu"); (0x1e1b,0x1e1b,"Ll");
    (0x1e1c,0x1e1c,"Lu"); (0x1e1d,0x1e1d,"Ll"); (0x1e1e,0x1e1e,"Lu");
    (0x1e1f,0x1e1f,"Ll"); (0x1e20,0x1e20,"Lu"); (0x1e21,0x1e21,"Ll");
    (0x1e22,0x1e22,"Lu"); (0x1e23,0x1e23,"Ll"); (0x1e24,0x1e24,"Lu");
    (0x1e25,0x1e25,"Ll"); (0x1e26,0x1e26,"Lu"); (0x1e27,0x1e27,"Ll");
    (0x1e28,0x1e28,"Lu"); (0x1e29,0x1e29,"Ll"); (0x1e2a,0x1e2a,"Lu");
    (0x1e2b,0x1e2b,"Ll"); (0x1e2c,0x1e2c,"Lu"); (0x1e2d,0x1e2d,"Ll");
    (0x1e2e,0x1e2e,"Lu"); (0x1e2f,0x1e2f,"Ll"); (0x1e30,0x1e30,"Lu");
    (0x1e31,0x1e31,"Ll"); (0x1e32,0x1e32,"Lu"); (0x1e33,0x1e33,"Ll");
    (0x1e34,0x1e34,"Lu"); (0x1e35,0x1e35,"Ll"); (0x1e36,0x1e36,"Lu");
    (0x1e37,0x1e37,"Ll"); (0x1e38,0x1e38,"Lu"); (0x1e39,0x1e39,"Ll");
    (0x1e3a,0x1e3a,"Lu"); (0x1e3b,0x1e3b,"Ll"); (0x1e3c,0x1e3c,"Lu");
    (0x1e3d,0x1e3d,"Ll"); (0x1e3e,0x1e3e,"Lu"); (0x1e3f,0x1e3f,"Ll");
    (0x1e40,0x1e40,"Lu"); (0x1e41,0x1e41,"Ll"); (0x1e42,0x1e42,"Lu");
    (0x1e43,0x1e43,"Ll"); (0x1e44,0x1e44,"Lu"); (0x1e45,0x1e45,"Ll");
    (0x1e46,0x1e46,"Lu"); (0x1e47,0x1e47,"Ll"); (0x1e48,0x1e48,"Lu");
    (0x1e49,0x1e49,"Ll"); (0x1e4a,0x1e4a,"Lu"); (0x1e4b,0x1e4b,"Ll");
    (0x1e4c,0x1e4c,"Lu"); (0x1e4d,0x1e4d,"Ll"); (0x1e4e,0x1e4e,"Lu");
    (0x1e4f,0x1e4f,"Ll"); (0x1e50,0x1e50,"Lu"); (0x1e51,0x1e51,"Ll");
    (0x1e52,0x1e52,"Lu"); (0x1e53,0x1e53,"Ll"); (0x1e54,0x1e54,"Lu");
    (0x1e55,0x1e55,"Ll"); (0x1e56,0x1e56,"Lu"); (0x1e57,0x1e57,"Ll");
    (0x1e58,0x1e58,"Lu"); (0x1e59,0x1e59,"Ll"); (0x1e5a,0x1e5a,"Lu");
    (0x1e5b,0x1e5b,"Ll"); (0x1e5c,0x1e5c,"Lu"); (0x1e5d,0x1e5d,"Ll");
    (0x1e5e,0x1e5e,"Lu"); (0x1e5f,0x1e5f,"Ll"); (0x1e60,0x1e60,"Lu");
    (0x1e61,0x1e61,"Ll"); (0x1e62,0x1e62,"Lu"); (0x1e63,0x1e63,"Ll");
    (0x1e64,0x1e64,"Lu"); (0x1e65,0x1e65,"Ll"); (0x1e66,0x1e66,"Lu");
    (0x1e67,0x1e67,"Ll"); (0x1e68,0x1e68,"Lu"); (0x1e69,0x1e69,"Ll");
    (0x1e6a,0x1e6a,"Lu"); (0x1e6b,0x1e6b,"Ll"); (0x1e6c,0x1e6c,"Lu");
    (0x1e6d,0x1e6d,"Ll"); (0x1e6e,0x1e6e,"Lu"); (0x1e6f,0x1e6f,"Ll");
    (0x1e70,0x1e70,"Lu"); (0x1e71,0x1e71,"Ll"); (0x1e72,0x1e72,"Lu");
    (0x1e73,0x1e73,"Ll"); (0x1e74,0x1e74,"Lu"); (0x1e75,0x1e75,"Ll");
    (0x1e76,0x1e76,"Lu"); (0x1e77,0x1e77,"Ll"); (0x1e78,0x1e78,"Lu");
    (0x1e79,0x1e79,"Ll"); (0x1e7a,0x1e7a,"Lu"); (0x1e7b,0x1e7b,"Ll");
    (0x1e7c,0x1e7c,"Lu"); (0x1e7d,0x1e7d,"Ll"); (0x1e7e,0x1e7e,"Lu");
    (0x1e7f,0x1e7f,"Ll"); (0x1e80,0x1e80,"Lu"); (0x1e81,0x1e81,"Ll");
    (0x1e82,0x1e82,"Lu"); (0x1e83,0x1e83,"Ll"); (0x1e84,0x1e84,"Lu");
    (0x1e85,0x1e85,"Ll"); (0x1e86,0x1e86,"Lu"); (0x1e87,0x1e87,"Ll");
    (0x1e88,0x1e88,"Lu"); (0x1e89,0x1e89,"Ll"); (0x1e8a,0x1e8a,"Lu");
    (0x1e8b,0x1e8b,"Ll"); (0x1e8c,0x1e8c,"Lu"); (0x1e8d,0x1e8d,"Ll");
    (0x1e8e,0x1e8e,"Lu"); (0x1e8f,0x1e8f,"Ll"); (0x1e90,0x1e90,"Lu");
    (0x1e91,0x1e91,"Ll"); (0x1e92,0x1e92,"Lu"); (0x1e93,0x1e93,"Ll");
    (0x1e94,0x1e94,"Lu"); (0x1e95,0x1e9d,"Ll"); (0x1e9e,0x1e9e,"Lu");
    (0x1e9f,0x1e9f,"Ll"); (0x1ea0,0x1ea0,"Lu"); (0x1ea1,0x1ea1,"Ll");
    (0x1ea2,0x1ea2,"Lu"); (0x1ea3,0x1ea3,"Ll"); (0x1ea4,0x1ea4,"Lu");
    (0x1ea5,0x1ea5,"Ll"); (0x1ea6,0x1ea6,"Lu"); (0x1ea7,0x1ea7,"Ll");
    (0x1ea8,0x1ea8,"Lu"); (0x1ea9,0x1ea9,"Ll"); (0x1eaa,0x1eaa,"Lu");
    (0x1eab,0x1eab,"Ll"); (0x1eac,0x1eac,"Lu"); (0x1ead,0x1ead,"Ll");
    (0x1eae,0x1eae,"Lu"); (0x1eaf,0x1eaf,"Ll"); (0x1eb0,0x1eb0,"Lu");
    (0x1eb1,0x1eb1,"Ll"); (0x1eb2,0x1eb2,"Lu"); (0x1eb3,0x1eb3,"Ll");
    (0x1eb4,0x1eb4,"Lu"); (0x1eb5,0x1eb5,"Ll"); (0x1eb6,0x1eb6,"Lu");
    (0x1eb7,0x1eb7,"Ll"); (0x1eb8,0x1eb8,"Lu"); (0x1eb9,0x1eb9,"Ll");
    (0x1eba,0x1eba,"Lu"); (0x1ebb,0x1ebb,"Ll"); (0x1ebc,0x1ebc,"Lu");
    (0x1ebd,0x1ebd,"Ll"); (0x1ebe,0x1ebe,"Lu"); (0x1ebf,0x1ebf,"Ll");
    (0x1ec0,0x1ec0,"Lu"); (0x1ec1,0x1ec1,"Ll"); (0x1ec2,0x1ec2,"Lu");
    (0x1ec3,0x1ec3,"Ll"); (0x1ec4,0x1ec4,"Lu"); (0x1ec5,0x1ec5,"Ll");
    (0x1ec6,0x1ec6,"Lu"); (0x1ec7,0x1ec7,"Ll"); (0x1ec8,0x1ec8,"Lu");
    (0x1ec9,0x1ec9,"Ll"); (0x1eca,0x1eca,"Lu"); (0x1ecb,0x1ecb,"Ll");
    (0x1ecc,0x1ecc,"Lu"); (0x1ecd,0x1ecd,"Ll"); (0x1ece,0x1ece,"Lu");
    (0x1ecf,0x1ecf,"Ll"); (0x1ed0,0x1ed0,"Lu"); (0x1ed1,0x1ed1,"Ll");
    (0x1ed2,0x1ed2,"Lu"); (0x1ed3,0x1ed3,"Ll"); (0x1ed4,0x1ed4,"Lu");
    (0x1ed5,0x1ed5,"Ll"); (0x1ed6,0x1ed6,"Lu"); (0x1ed7,0x1ed7,"Ll");
    (0x1ed8,0x1ed8,"Lu"); (0x1ed9,0x1ed9,"Ll"); (0x1eda,0x1eda,"Lu");
    (0x1edb,0x1edb,"Ll"); (0x1edc,0x1edc,"Lu"); (0x1edd,0x1edd,"Ll");
    (0x1ede,0x1ede,"Lu"); (0x1edf,0x1edf,"Ll"); (0x1ee0,0x1ee0,"Lu");
    (0x1ee1,0x1ee1,"Ll"); (0x1ee2,0x1ee2,"Lu"); (0x1ee3,0x1ee3,"Ll");
    (0x1ee4,0x1ee4,"Lu"); (0x1ee5,0x1ee5,"Ll"); (0x1ee6,0x1ee6,"Lu");
    (0x1ee7,0x1ee7,"Ll"); (0x1ee8,0x1ee8,"Lu"); (0x1ee9,0x1ee9,"Ll");
    (0x1eea,0x1eea,"Lu"); (0x1eeb,0x1eeb,"Ll"); (0x1eec,0x1eec,"Lu");
    (0x1eed,0x1eed,"Ll"); (0x1eee,0x1eee,"Lu"); (0x1eef,0x1eef,"Ll");
    (0x1ef0,0x1ef0,"Lu"); (0x1ef1,0x1ef1,"Ll"); (0x1ef2,0x1ef2,"Lu");
    (0x1ef3,0x1ef3,"Ll"); (0x1ef4,0x1ef4,"Lu"); (0x1ef5,0x1ef5,"Ll");
    (0x1ef6,0x1ef6,"Lu"); (0x1ef7,0x1ef7,"Ll"); (0x1ef8,0x1ef8,"Lu");
    (0x1ef9,0x1ef9,"Ll"); (0x1efa,0x1efa,"Lu"); (0x1efb,0x1efb,"Ll");
    (0x1efc,0x1efc,"Lu"); (0x1efd,0x1efd,"Ll"); (0x1efe,0x1efe,"Lu");
    (0x1eff,0x1f07,"Ll"); (0x1f08,0x1f0f,"Lu"); (0x1f10,0x1f15,"Ll");
    (0x1f18,0x1f1d,"Lu"); (0x1f20,0x1f27,"Ll"); (0x1f28,0x1f2f,"Lu");
    (0x1f30,0x1f37,"Ll"); (0x1f38,0x1f3f,"Lu"); (0x1f40,0x1f45,"Ll");
    (0x1f48,0x1f4d,"Lu"); (0x1f50,0x1f57,"Ll"); (0x1f59,0x1f59,"Lu");
    (0x1f5b,0x1f5b,"Lu"); (0x1f5d,0x1f5d,"Lu"); (0x1f5f,0x1f5f,"Lu");
    (0x1f60,0x1f67,"Ll"); (0x1f68,0x1f6f,"Lu"); (0x1f70,0x1f7d,"Ll");
    (0x1f80,0x1f87,"Ll"); (0x1f88,0x1f8f,"Lt"); (0x1f90,0x1f97,"Ll");
    (0x1f98,0x1f9f,"Lt"); (0x1fa0,0x1fa7,"Ll"); (0x1fa8,0x1faf,"Lt");
    (0x1fb0,0x1fb4,"Ll"); (0x1fb6,0x1fb7,"Ll"); (0x1fb8,0x1fbb,"Lu");
    (0x1fbc,0x1fbc,"Lt"); (0x1fbd,0x1fbd,"Sk"); (0x1fbe,0x1fbe,"Ll");
    (0x1fbf,0x1fc1,"Sk"); (0x1fc2,0x1fc4,"Ll"); (0x1fc6,0x1fc7,"Ll");
    (0x1fc8,0x1fcb,"Lu"); (0x1fcc,0x1fcc,"Lt"); (0x1fcd,0x1fcf,"Sk");
    (0x1fd0,0x1fd3,"Ll"); (0x1fd6,0x1fd7,"Ll"); (0x1fd8,0x1fdb,"Lu");
    (0x1fdd,0x1fdf,"Sk"); (0x1fe0,0x1fe7,"Ll"); (0x1fe8,0x1fec,"Lu");
    (0x1fed,0x1fef,"Sk"); (0x1ff2,0x1ff4,"Ll"); (0x1ff6,0x1ff7,"Ll");
    (0x1ff8,0x1ffb,"Lu"); (0x1ffc,0x1ffc,"Lt"); (0x1ffd,0x1ffe,"Sk");
    (0x2000,0x200a,"Zs"); (0x200b,0x200f,"Cf"); (0x2010,0x2015,"Pd");
    (0x2016,0x2017,"Po"); (0x2018,0x2018,"Pi"); (0x2019,0x2019,"Pf");
    (0x201a,0x201a,"Ps"); (0x201b,0x201c,"Pi"); (0x201d,0x201d,"Pf");
    (0x201e,0x201e,"Ps"); (0x201f,0x201f,"Pi"); (0x2020,0x2027,"Po");
    (0x2028,0x2028,"Zl"); (0x2029,0x2029,"Zp"); (0x202a,0x202e,"Cf");
    (0x202f,0x202f,"Zs"); (0x2030,0x2038,"Po"); (0x2039,0x2039,"Pi");
    (0x203a,0x203a,"Pf"); (0x203b,0x203e,"Po"); (0x203f,0x2040,"Pc");
    (0x2041,0x2043,"Po"); (0x2044,0x2044,"Sm"); (0x2045,0x2045,"Ps");
    (0x2046,0x2046,"Pe"); (0x2047,0x2051,"Po"); (0x2052,0x2052,"Sm");
    (0x2053,0x2053,"Po"); (0x2054,0x2054,"Pc"); (0x2055,0x205e,"Po");
    (0x205f,0x205f,"Zs"); (0x2060,0x2064,"Cf"); (0x206a,0x206f,"Cf");
    (0x2070,0x2070,"No"); (0x2071,0x2071,"Lm"); (0x2074,0x2079,"No");
    (0x207a,0x207c,"Sm"); (0x207d,0x207d,"Ps"); (0x207e,0x207e,"Pe");
    (0x207f,0x207f,"Lm"); (0x2080,0x2089,"No"); (0x208a,0x208c,"Sm");
    (0x208d,0x208d,"Ps"); (0x208e,0x208e,"Pe"); (0x2090,0x209c,"Lm");
    (0x20a0,0x20b9,"Sc"); (0x20d0,0x20dc,"Mn"); (0x20dd,0x20e0,"Me");
    (0x20e1,0x20e1,"Mn"); (0x20e2,0x20e4,"Me"); (0x20e5,0x20f0,"Mn");
    (0x2100,0x2101,"So"); (0x2102,0x2102,"Lu"); (0x2103,0x2106,"So");
    (0x2107,0x2107,"Lu"); (0x2108,0x2109,"So"); (0x210a,0x210a,"Ll");
    (0x210b,0x210d,"Lu"); (0x210e,0x210f,"Ll"); (0x2110,0x2112,"Lu");
    (0x2113,0x2113,"Ll"); (0x2114,0x2114,"So"); (0x2115,0x2115,"Lu");
    (0x2116,0x2117,"So"); (0x2118,0x2118,"Sm"); (0x2119,0x211d,"Lu");
    (0x211e,0x2123,"So"); (0x2124,0x2124,"Lu"); (0x2125,0x2125,"So");
    (0x2126,0x2126,"Lu"); (0x2127,0x2127,"So"); (0x2128,0x2128,"Lu");
    (0x2129,0x2129,"So"); (0x212a,0x212d,"Lu"); (0x212e,0x212e,"So");
    (0x212f,0x212f,"Ll"); (0x2130,0x2133,"Lu"); (0x2134,0x2134,"Ll");
    (0x2135,0x2138,"Lo"); (0x2139,0x2139,"Ll"); (0x213a,0x213b,"So");
    (0x213c,0x213d,"Ll"); (0x213e,0x213f,"Lu"); (0x2140,0x2144,"Sm");
    (0x2145,0x2145,"Lu"); (0x2146,0x2149,"Ll"); (0x214a,0x214a,"So");
    (0x214b,0x214b,"Sm"); (0x214c,0x214d,"So"); (0x214e,0x214e,"Ll");
    (0x214f,0x214f,"So"); (0x2150,0x215f,"No"); (0x2160,0x2182,"Nl");
    (0x2183,0x2183,"Lu"); (0x2184,0x2184,"Ll"); (0x2185,0x2188,"Nl");
    (0x2189,0x2189,"No"); (0x2190,0x2194,"Sm"); (0x2195,0x2199,"So");
    (0x219a,0x219b,"Sm"); (0x219c,0x219f,"So"); (0x21a0,0x21a0,"Sm");
    (0x21a1,0x21a2,"So"); (0x21a3,0x21a3,"Sm"); (0x21a4,0x21a5,"So");
    (0x21a6,0x21a6,"Sm"); (0x21a7,0x21ad,"So"); (0x21ae,0x21ae,"Sm");
    (0x21af,0x21cd,"So"); (0x21ce,0x21cf,"Sm"); (0x21d0,0x21d1,"So");
    (0x21d2,0x21d2,"Sm"); (0x21d3,0x21d3,"So"); (0x21d4,0x21d4,"Sm");
    (0x21d5,0x21f3,"So"); (0x21f4,0x22ff,"Sm"); (0x2300,0x2307,"So");
    (0x2308,0x230b,"Sm"); (0x230c,0x231f,"So"); (0x2320,0x2321,"Sm");
    (0x2322,0x2328,"So"); (0x2329,0x2329,"Ps"); (0x232a,0x232a,"Pe");
    (0x232b,0x237b,"So"); (0x237c,0x237c,"Sm"); (0x237d,0x239a,"So");
    (0x239b,0x23b3,"Sm"); (0x23b4,0x23db,"So"); (0x23dc,0x23e1,"Sm");
    (0x23e2,0x23f3,"So"); (0x2400,0x2426,"So"); (0x2440,0x244a,"So");
    (0x2460,0x249b,"No"); (0x249c,0x24e9,"So"); (0x24ea,0x24ff,"No");
    (0x2500,0x25b6,"So"); (0x25b7,0x25b7,"Sm"); (0x25b8,0x25c0,"So");
    (0x25c1,0x25c1,"Sm"); (0x25c2,0x25f7,"So"); (0x25f8,0x25ff,"Sm");
    (0x2600,0x266e,"So"); (0x266f,0x266f,"Sm"); (0x2670,0x26ff,"So");
    (0x2701,0x2767,"So"); (0x2768,0x2768,"Ps"); (0x2769,0x2769,"Pe");
    (0x276a,0x276a,"Ps"); (0x276b,0x276b,"Pe"); (0x276c,0x276c,"Ps");
    (0x276d,0x276d,"Pe"); (0x276e,0x276e,"Ps"); (0x276f,0x276f,"Pe");
    (0x2770,0x2770,"Ps"); (0x2771,0x2771,"Pe"); (0x2772,0x2772,"Ps");
    (0x2773,0x2773,"Pe"); (0x2774,0x2774,"Ps"); (0x2775,0x2775,"Pe");
    (0x2776,0x2793,"No"); (0x2794,0x27bf,"So"); (0x27c0,0x27c4,"Sm");
    (0x27c5,0x27c5,"Ps"); (0x27c6,0x27c6,"Pe"); (0x27c7,0x27e5,"Sm");
    (0x27e6,0x27e6,"Ps"); (0x27e7,0x27e7,"Pe"); (0x27e8,0x27e8,"Ps");
    (0x27e9,0x27e9,"Pe"); (0x27ea,0x27ea,"Ps"); (0x27eb,0x27eb,"Pe");
    (0x27ec,0x27ec,"Ps"); (0x27ed,0x27ed,"Pe"); (0x27ee,0x27ee,"Ps");
    (0x27ef,0x27ef,"Pe"); (0x27f0,0x27ff,"Sm"); (0x2800,0x28ff,"So");
    (0x2900,0x2982,"Sm"); (0x2983,0x2983,"Ps"); (0x2984,0x2984,"Pe");
    (0x2985,0x2985,"Ps"); (0x2986,0x2986,"Pe"); (0x2987,0x2987,"Ps");
    (0x2988,0x2988,"Pe"); (0x2989,0x2989,"Ps"); (0x298a,0x298a,"Pe");
    (0x298b,0x298b,"Ps"); (0x298c,0x298c,"Pe"); (0x298d,0x298d,"Ps");
    (0x298e,0x298e,"Pe"); (0x298f,0x298f,"Ps"); (0x2990,0x2990,"Pe");
    (0x2991,0x2991,"Ps"); (0x2992,0x2992,"Pe"); (0x2993,0x2993,"Ps");
    (0x2994,0x2994,"Pe"); (0x2995,0x2995,"Ps"); (0x2996,0x2996,"Pe");
    (0x2997,0x2997,"Ps"); (0x2998,0x2998,"Pe"); (0x2999,0x29d7,"Sm");
    (0x29d8,0x29d8,"Ps"); (0x29d9,0x29d9,"Pe"); (0x29da,0x29da,"Ps");
    (0x29db,0x29db,"Pe"); (0x29dc,0x29fb,"Sm"); (0x29fc,0x29fc,"Ps");
    (0x29fd,0x29fd,"Pe"); (0x29fe,0x2aff,"Sm"); (0x2b00,0x2b2f,"So");
    (0x2b30,0x2b44,"Sm"); (0x2b45,0x2b46,"So"); (0x2b47,0x2b4c,"Sm");
    (0x2b50,0x2b59,"So"); (0x2c00,0x2c2e,"Lu"); (0x2c30,0x2c5e,"Ll");
    (0x2c60,0x2c60,"Lu"); (0x2c61,0x2c61,"Ll"); (0x2c62,0x2c64,"Lu");
    (0x2c65,0x2c66,"Ll"); (0x2c67,0x2c67,"Lu"); (0x2c68,0x2c68,"Ll");
    (0x2c69,0x2c69,"Lu"); (0x2c6a,0x2c6a,"Ll"); (0x2c6b,0x2c6b,"Lu");
    (0x2c6c,0x2c6c,"Ll"); (0x2c6d,0x2c70,"Lu"); (0x2c71,0x2c71,"Ll");
    (0x2c72,0x2c72,"Lu"); (0x2c73,0x2c74,"Ll"); (0x2c75,0x2c75,"Lu");
    (0x2c76,0x2c7b,"Ll"); (0x2c7c,0x2c7d,"Lm"); (0x2c7e,0x2c80,"Lu");
    (0x2c81,0x2c81,"Ll"); (0x2c82,0x2c82,"Lu"); (0x2c83,0x2c83,"Ll");
    (0x2c84,0x2c84,"Lu"); (0x2c85,0x2c85,"Ll"); (0x2c86,0x2c86,"Lu");
    (0x2c87,0x2c87,"Ll"); (0x2c88,0x2c88,"Lu"); (0x2c89,0x2c89,"Ll");
    (0x2c8a,0x2c8a,"Lu"); (0x2c8b,0x2c8b,"Ll"); (0x2c8c,0x2c8c,"Lu");
    (0x2c8d,0x2c8d,"Ll"); (0x2c8e,0x2c8e,"Lu"); (0x2c8f,0x2c8f,"Ll");
    (0x2c90,0x2c90,"Lu"); (0x2c91,0x2c91,"Ll"); (0x2c92,0x2c92,"Lu");
    (0x2c93,0x2c93,"Ll"); (0x2c94,0x2c94,"Lu"); (0x2c95,0x2c95,"Ll");
    (0x2c96,0x2c96,"Lu"); (0x2c97,0x2c97,"Ll"); (0x2c98,0x2c98,"Lu");
    (0x2c99,0x2c99,"Ll"); (0x2c9a,0x2c9a,"Lu"); (0x2c9b,0x2c9b,"Ll");
    (0x2c9c,0x2c9c,"Lu"); (0x2c9d,0x2c9d,"Ll"); (0x2c9e,0x2c9e,"Lu");
    (0x2c9f,0x2c9f,"Ll"); (0x2ca0,0x2ca0,"Lu"); (0x2ca1,0x2ca1,"Ll");
    (0x2ca2,0x2ca2,"Lu"); (0x2ca3,0x2ca3,"Ll"); (0x2ca4,0x2ca4,"Lu");
    (0x2ca5,0x2ca5,"Ll"); (0x2ca6,0x2ca6,"Lu"); (0x2ca7,0x2ca7,"Ll");
    (0x2ca8,0x2ca8,"Lu"); (0x2ca9,0x2ca9,"Ll"); (0x2caa,0x2caa,"Lu");
    (0x2cab,0x2cab,"Ll"); (0x2cac,0x2cac,"Lu"); (0x2cad,0x2cad,"Ll");
    (0x2cae,0x2cae,"Lu"); (0x2caf,0x2caf,"Ll"); (0x2cb0,0x2cb0,"Lu");
    (0x2cb1,0x2cb1,"Ll"); (0x2cb2,0x2cb2,"Lu"); (0x2cb3,0x2cb3,"Ll");
    (0x2cb4,0x2cb4,"Lu"); (0x2cb5,0x2cb5,"Ll"); (0x2cb6,0x2cb6,"Lu");
    (0x2cb7,0x2cb7,"Ll"); (0x2cb8,0x2cb8,"Lu"); (0x2cb9,0x2cb9,"Ll");
    (0x2cba,0x2cba,"Lu"); (0x2cbb,0x2cbb,"Ll"); (0x2cbc,0x2cbc,"Lu");
    (0x2cbd,0x2cbd,"Ll"); (0x2cbe,0x2cbe,"Lu"); (0x2cbf,0x2cbf,"Ll");
    (0x2cc0,0x2cc0,"Lu"); (0x2cc1,0x2cc1,"Ll"); (0x2cc2,0x2cc2,"Lu");
    (0x2cc3,0x2cc3,"Ll"); (0x2cc4,0x2cc4,"Lu"); (0x2cc5,0x2cc5,"Ll");
    (0x2cc6,0x2cc6,"Lu"); (0x2cc7,0x2cc7,"Ll"); (0x2cc8,0x2cc8,"Lu");
    (0x2cc9,0x2cc9,"Ll"); (0x2cca,0x2cca,"Lu"); (0x2ccb,0x2ccb,"Ll");
    (0x2ccc,0x2ccc,"Lu"); (0x2ccd,0x2ccd,"Ll"); (0x2cce,0x2cce,"Lu");
    (0x2ccf,0x2ccf,"Ll"); (0x2cd0,0x2cd0,"Lu"); (0x2cd1,0x2cd1,"Ll");
    (0x2cd2,0x2cd2,"Lu"); (0x2cd3,0x2cd3,"Ll"); (0x2cd4,0x2cd4,"Lu");
    (0x2cd5,0x2cd5,"Ll"); (0x2cd6,0x2cd6,"Lu"); (0x2cd7,0x2cd7,"Ll");
    (0x2cd8,0x2cd8,"Lu"); (0x2cd9,0x2cd9,"Ll"); (0x2cda,0x2cda,"Lu");
    (0x2cdb,0x2cdb,"Ll"); (0x2cdc,0x2cdc,"Lu"); (0x2cdd,0x2cdd,"Ll");
    (0x2cde,0x2cde,"Lu"); (0x2cdf,0x2cdf,"Ll"); (0x2ce0,0x2ce0,"Lu");
    (0x2ce1,0x2ce1,"Ll"); (0x2ce2,0x2ce2,"Lu"); (0x2ce3,0x2ce4,"Ll");
    (0x2ce5,0x2cea,"So"); (0x2ceb,0x2ceb,"Lu"); (0x2cec,0x2cec,"Ll");
    (0x2ced,0x2ced,"Lu"); (0x2cee,0x2cee,"Ll"); (0x2cef,0x2cf1,"Mn");
    (0x2cf2,0x2cf2,"Lu"); (0x2cf3,0x2cf3,"Ll"); (0x2cf9,0x2cfc,"Po");
    (0x2cfd,0x2cfd,"No"); (0x2cfe,0x2cff,"Po"); (0x2d00,0x2d25,"Ll");
    (0x2d27,0x2d27,"Ll"); (0x2d2d,0x2d2d,"Ll"); (0x2d30,0x2d67,"Lo");
    (0x2d6f,0x2d6f,"Lm"); (0x2d70,0x2d70,"Po"); (0x2d7f,0x2d7f,"Mn");
    (0x2d80,0x2d96,"Lo"); (0x2da0,0x2da6,"Lo"); (0x2da8,0x2dae,"Lo");
    (0x2db0,0x2db6,"Lo"); (0x2db8,0x2dbe,"Lo"); (0x2dc0,0x2dc6,"Lo");
    (0x2dc8,0x2dce,"Lo"); (0x2dd0,0x2dd6,"Lo"); (0x2dd8,0x2dde,"Lo");
    (0x2de0,0x2dff,"Mn"); (0x2e00,0x2e01,"Po"); (0x2e02,0x2e02,"Pi");
    (0x2e03,0x2e03,"Pf"); (0x2e04,0x2e04,"Pi"); (0x2e05,0x2e05,"Pf");
    (0x2e06,0x2e08,"Po"); (0x2e09,0x2e09,"Pi"); (0x2e0a,0x2e0a,"Pf");
    (0x2e0b,0x2e0b,"Po"); (0x2e0c,0x2e0c,"Pi"); (0x2e0d,0x2e0d,"Pf");
    (0x2e0e,0x2e16,"Po"); (0x2e17,0x2e17,"Pd"); (0x2e18,0x2e19,"Po");
    (0x2e1a,0x2e1a,"Pd"); (0x2e1b,0x2e1b,"Po"); (0x2e1c,0x2e1c,"Pi");
    (0x2e1d,0x2e1d,"Pf"); (0x2e1e,0x2e1f,"Po"); (0x2e20,0x2e20,"Pi");
    (0x2e21,0x2e21,"Pf"); (0x2e22,0x2e22,"Ps"); (0x2e23,0x2e23,"Pe");
    (0x2e24,0x2e24,"Ps"); (0x2e25,0x2e25,"Pe"); (0x2e26,0x2e26,"Ps");
    (0x2e27,0x2e27,"Pe"); (0x2e28,0x2e28,"Ps"); (0x2e29,0x2e29,"Pe");
    (0x2e2a,0x2e2e,"Po"); (0x2e2f,0x2e2f,"Lm"); (0x2e30,0x2e39,"Po");
    (0x2e3a,0x2e3b,"Pd"); (0x2e80,0x2e99,"So"); (0x2e9b,0x2ef3,"So");
    (0x2f00,0x2fd5,"So"); (0x2ff0,0x2ffb,"So"); (0x3000,0x3000,"Zs");
    (0x3001,0x3003,"Po"); (0x3004,0x3004,"So"); (0x3005,0x3005,"Lm");
    (0x3006,0x3006,"Lo"); (0x3007,0x3007,"Nl"); (0x3008,0x3008,"Ps");
    (0x3009,0x3009,"Pe"); (0x300a,0x300a,"Ps"); (0x300b,0x300b,"Pe");
    (0x300c,0x300c,"Ps"); (0x300d,0x300d,"Pe"); (0x300e,0x300e,"Ps");
    (0x300f,0x300f,"Pe"); (0x3010,0x3010,"Ps"); (0x3011,0x3011,"Pe");
    (0x3012,0x3013,"So"); (0x3014,0x3014,"Ps"); (0x3015,0x3015,"Pe");
    (0x3016,0x3016,"Ps"); (0x3017,0x3017,"Pe"); (0x3018,0x3018,"Ps");
    (0x3019,0x3019,"Pe"); (0x301a,0x301a,"Ps"); (0x301b,0x301b,"Pe");
    (0x301c,0x301c,"Pd"); (0x301d,0x301d,"Ps"); (0x301e,0x301f,"Pe");
    (0x3020,0x3020,"So"); (0x3021,0x3029,"Nl"); (0x302a,0x302d,"Mn");
    (0x302e,0x302f,"Mc"); (0x3030,0x3030,"Pd"); (0x3031,0x3035,"Lm");
    (0x3036,0x3037,"So"); (0x3038,0x303a,"Nl"); (0x303b,0x303b,"Lm");
    (0x303c,0x303c,"Lo"); (0x303d,0x303d,"Po"); (0x303e,0x303f,"So");
    (0x3041,0x3096,"Lo"); (0x3099,0x309a,"Mn"); (0x309b,0x309c,"Sk");
    (0x309d,0x309e,"Lm"); (0x309f,0x309f,"Lo"); (0x30a0,0x30a0,"Pd");
    (0x30a1,0x30fa,"Lo"); (0x30fb,0x30fb,"Po"); (0x30fc,0x30fe,"Lm");
    (0x30ff,0x30ff,"Lo"); (0x3105,0x312d,"Lo"); (0x3131,0x318e,"Lo");
    (0x3190,0x3191,"So"); (0x3192,0x3195,"No"); (0x3196,0x319f,"So");
    (0x31a0,0x31ba,"Lo"); (0x31c0,0x31e3,"So"); (0x31f0,0x31ff,"Lo");
    (0x3200,0x321e,"So"); (0x3220,0x3229,"No"); (0x322a,0x3247,"So");
    (0x3248,0x324f,"No"); (0x3250,0x3250,"So"); (0x3251,0x325f,"No");
    (0x3260,0x327f,"So"); (0x3280,0x3289,"No"); (0x328a,0x32b0,"So");
    (0x32b1,0x32bf,"No"); (0x32c0,0x32fe,"So"); (0x3300,0x33ff,"So");
    (0x3400,0x3400,"Lo"); (0x4db5,0x4db5,"Lo"); (0x4dc0,0x4dff,"So");
    (0x4e00,0x4e00,"Lo"); (0x9fcc,0x9fcc,"Lo"); (0xa000,0xa014,"Lo");
    (0xa015,0xa015,"Lm"); (0xa016,0xa48c,"Lo"); (0xa490,0xa4c6,"So");
    (0xa4d0,0xa4f7,"Lo"); (0xa4f8,0xa4fd,"Lm"); (0xa4fe,0xa4ff,"Po");
    (0xa500,0xa60b,"Lo"); (0xa60c,0xa60c,"Lm"); (0xa60d,0xa60f,"Po");
    (0xa610,0xa61f,"Lo"); (0xa620,0xa629,"Nd"); (0xa62a,0xa62b,"Lo");
    (0xa640,0xa640,"Lu"); (0xa641,0xa641,"Ll"); (0xa642,0xa642,"Lu");
    (0xa643,0xa643,"Ll"); (0xa644,0xa644,"Lu"); (0xa645,0xa645,"Ll");
    (0xa646,0xa646,"Lu"); (0xa647,0xa647,"Ll"); (0xa648,0xa648,"Lu");
    (0xa649,0xa649,"Ll"); (0xa64a,0xa64a,"Lu"); (0xa64b,0xa64b,"Ll");
    (0xa64c,0xa64c,"Lu"); (0xa64d,0xa64d,"Ll"); (0xa64e,0xa64e,"Lu");
    (0xa64f,0xa64f,"Ll"); (0xa650,0xa650,"Lu"); (0xa651,0xa651,"Ll");
    (0xa652,0xa652,"Lu"); (0xa653,0xa653,"Ll"); (0xa654,0xa654,"Lu");
    (0xa655,0xa655,"Ll"); (0xa656,0xa656,"Lu"); (0xa657,0xa657,"Ll");
    (0xa658,0xa658,"Lu"); (0xa659,0xa659,"Ll"); (0xa65a,0xa65a,"Lu");
    (0xa65b,0xa65b,"Ll"); (0xa65c,0xa65c,"Lu"); (0xa65d,0xa65d,"Ll");
    (0xa65e,0xa65e,"Lu"); (0xa65f,0xa65f,"Ll"); (0xa660,0xa660,"Lu");
    (0xa661,0xa661,"Ll"); (0xa662,0xa662,"Lu"); (0xa663,0xa663,"Ll");
    (0xa664,0xa664,"Lu"); (0xa665,0xa665,"Ll"); (0xa666,0xa666,"Lu");
    (0xa667,0xa667,"Ll"); (0xa668,0xa668,"Lu"); (0xa669,0xa669,"Ll");
    (0xa66a,0xa66a,"Lu"); (0xa66b,0xa66b,"Ll"); (0xa66c,0xa66c,"Lu");
    (0xa66d,0xa66d,"Ll"); (0xa66e,0xa66e,"Lo"); (0xa66f,0xa66f,"Mn");
    (0xa670,0xa672,"Me"); (0xa673,0xa673,"Po"); (0xa674,0xa67d,"Mn");
    (0xa67e,0xa67e,"Po"); (0xa67f,0xa67f,"Lm"); (0xa680,0xa680,"Lu");
    (0xa681,0xa681,"Ll"); (0xa682,0xa682,"Lu"); (0xa683,0xa683,"Ll");
    (0xa684,0xa684,"Lu"); (0xa685,0xa685,"Ll"); (0xa686,0xa686,"Lu");
    (0xa687,0xa687,"Ll"); (0xa688,0xa688,"Lu"); (0xa689,0xa689,"Ll");
    (0xa68a,0xa68a,"Lu"); (0xa68b,0xa68b,"Ll"); (0xa68c,0xa68c,"Lu");
    (0xa68d,0xa68d,"Ll"); (0xa68e,0xa68e,"Lu"); (0xa68f,0xa68f,"Ll");
    (0xa690,0xa690,"Lu"); (0xa691,0xa691,"Ll"); (0xa692,0xa692,"Lu");
    (0xa693,0xa693,"Ll"); (0xa694,0xa694,"Lu"); (0xa695,0xa695,"Ll");
    (0xa696,0xa696,"Lu"); (0xa697,0xa697,"Ll"); (0xa69f,0xa69f,"Mn");
    (0xa6a0,0xa6e5,"Lo"); (0xa6e6,0xa6ef,"Nl"); (0xa6f0,0xa6f1,"Mn");
    (0xa6f2,0xa6f7,"Po"); (0xa700,0xa716,"Sk"); (0xa717,0xa71f,"Lm");
    (0xa720,0xa721,"Sk"); (0xa722,0xa722,"Lu"); (0xa723,0xa723,"Ll");
    (0xa724,0xa724,"Lu"); (0xa725,0xa725,"Ll"); (0xa726,0xa726,"Lu");
    (0xa727,0xa727,"Ll"); (0xa728,0xa728,"Lu"); (0xa729,0xa729,"Ll");
    (0xa72a,0xa72a,"Lu"); (0xa72b,0xa72b,"Ll"); (0xa72c,0xa72c,"Lu");
    (0xa72d,0xa72d,"Ll"); (0xa72e,0xa72e,"Lu"); (0xa72f,0xa731,"Ll");
    (0xa732,0xa732,"Lu"); (0xa733,0xa733,"Ll"); (0xa734,0xa734,"Lu");
    (0xa735,0xa735,"Ll"); (0xa736,0xa736,"Lu"); (0xa737,0xa737,"Ll");
    (0xa738,0xa738,"Lu"); (0xa739,0xa739,"Ll"); (0xa73a,0xa73a,"Lu");
    (0xa73b,0xa73b,"Ll"); (0xa73c,0xa73c,"Lu"); (0xa73d,0xa73d,"Ll");
    (0xa73e,0xa73e,"Lu"); (0xa73f,0xa73f,"Ll"); (0xa740,0xa740,"Lu");
    (0xa741,0xa741,"Ll"); (0xa742,0xa742,"Lu"); (0xa743,0xa743,"Ll");
    (0xa744,0xa744,"Lu"); (0xa745,0xa745,"Ll"); (0xa746,0xa746,"Lu");
    (0xa747,0xa747,"Ll"); (0xa748,0xa748,"Lu"); (0xa749,0xa749,"Ll");
    (0xa74a,0xa74a,"Lu"); (0xa74b,0xa74b,"Ll"); (0xa74c,0xa74c,"Lu");
    (0xa74d,0xa74d,"Ll"); (0xa74e,0xa74e,"Lu"); (0xa74f,0xa74f,"Ll");
    (0xa750,0xa750,"Lu"); (0xa751,0xa751,"Ll"); (0xa752,0xa752,"Lu");
    (0xa753,0xa753,"Ll"); (0xa754,0xa754,"Lu"); (0xa755,0xa755,"Ll");
    (0xa756,0xa756,"Lu"); (0xa757,0xa757,"Ll"); (0xa758,0xa758,"Lu");
    (0xa759,0xa759,"Ll"); (0xa75a,0xa75a,"Lu"); (0xa75b,0xa75b,"Ll");
    (0xa75c,0xa75c,"Lu"); (0xa75d,0xa75d,"Ll"); (0xa75e,0xa75e,"Lu");
    (0xa75f,0xa75f,"Ll"); (0xa760,0xa760,"Lu"); (0xa761,0xa761,"Ll");
    (0xa762,0xa762,"Lu"); (0xa763,0xa763,"Ll"); (0xa764,0xa764,"Lu");
    (0xa765,0xa765,"Ll"); (0xa766,0xa766,"Lu"); (0xa767,0xa767,"Ll");
    (0xa768,0xa768,"Lu"); (0xa769,0xa769,"Ll"); (0xa76a,0xa76a,"Lu");
    (0xa76b,0xa76b,"Ll"); (0xa76c,0xa76c,"Lu"); (0xa76d,0xa76d,"Ll");
    (0xa76e,0xa76e,"Lu"); (0xa76f,0xa76f,"Ll"); (0xa770,0xa770,"Lm");
    (0xa771,0xa778,"Ll"); (0xa779,0xa779,"Lu"); (0xa77a,0xa77a,"Ll");
    (0xa77b,0xa77b,"Lu"); (0xa77c,0xa77c,"Ll"); (0xa77d,0xa77e,"Lu");
    (0xa77f,0xa77f,"Ll"); (0xa780,0xa780,"Lu"); (0xa781,0xa781,"Ll");
    (0xa782,0xa782,"Lu"); (0xa783,0xa783,"Ll"); (0xa784,0xa784,"Lu");
    (0xa785,0xa785,"Ll"); (0xa786,0xa786,"Lu"); (0xa787,0xa787,"Ll");
    (0xa788,0xa788,"Lm"); (0xa789,0xa78a,"Sk"); (0xa78b,0xa78b,"Lu");
    (0xa78c,0xa78c,"Ll"); (0xa78d,0xa78d,"Lu"); (0xa78e,0xa78e,"Ll");
    (0xa790,0xa790,"Lu"); (0xa791,0xa791,"Ll"); (0xa792,0xa792,"Lu");
    (0xa793,0xa793,"Ll"); (0xa7a0,0xa7a0,"Lu"); (0xa7a1,0xa7a1,"Ll");
    (0xa7a2,0xa7a2,"Lu"); (0xa7a3,0xa7a3,"Ll"); (0xa7a4,0xa7a4,"Lu");
    (0xa7a5,0xa7a5,"Ll"); (0xa7a6,0xa7a6,"Lu"); (0xa7a7,0xa7a7,"Ll");
    (0xa7a8,0xa7a8,"Lu"); (0xa7a9,0xa7a9,"Ll"); (0xa7aa,0xa7aa,"Lu");
    (0xa7f8,0xa7f9,"Lm"); (0xa7fa,0xa7fa,"Ll"); (0xa7fb,0xa801,"Lo");
    (0xa802,0xa802,"Mn"); (0xa803,0xa805,"Lo"); (0xa806,0xa806,"Mn");
    (0xa807,0xa80a,"Lo"); (0xa80b,0xa80b,"Mn"); (0xa80c,0xa822,"Lo");
    (0xa823,0xa824,"Mc"); (0xa825,0xa826,"Mn"); (0xa827,0xa827,"Mc");
    (0xa828,0xa82b,"So"); (0xa830,0xa835,"No"); (0xa836,0xa837,"So");
    (0xa838,0xa838,"Sc"); (0xa839,0xa839,"So"); (0xa840,0xa873,"Lo");
    (0xa874,0xa877,"Po"); (0xa880,0xa881,"Mc"); (0xa882,0xa8b3,"Lo");
    (0xa8b4,0xa8c3,"Mc"); (0xa8c4,0xa8c4,"Mn"); (0xa8ce,0xa8cf,"Po");
    (0xa8d0,0xa8d9,"Nd"); (0xa8e0,0xa8f1,"Mn"); (0xa8f2,0xa8f7,"Lo");
    (0xa8f8,0xa8fa,"Po"); (0xa8fb,0xa8fb,"Lo"); (0xa900,0xa909,"Nd");
    (0xa90a,0xa925,"Lo"); (0xa926,0xa92d,"Mn"); (0xa92e,0xa92f,"Po");
    (0xa930,0xa946,"Lo"); (0xa947,0xa951,"Mn"); (0xa952,0xa953,"Mc");
    (0xa95f,0xa95f,"Po"); (0xa960,0xa97c,"Lo"); (0xa980,0xa982,"Mn");
    (0xa983,0xa983,"Mc"); (0xa984,0xa9b2,"Lo"); (0xa9b3,0xa9b3,"Mn");
    (0xa9b4,0xa9b5,"Mc"); (0xa9b6,0xa9b9,"Mn"); (0xa9ba,0xa9bb,"Mc");
    (0xa9bc,0xa9bc,"Mn"); (0xa9bd,0xa9c0,"Mc"); (0xa9c1,0xa9cd,"Po");
    (0xa9cf,0xa9cf,"Lm"); (0xa9d0,0xa9d9,"Nd"); (0xa9de,0xa9df,"Po");
    (0xaa00,0xaa28,"Lo"); (0xaa29,0xaa2e,"Mn"); (0xaa2f,0xaa30,"Mc");
    (0xaa31,0xaa32,"Mn"); (0xaa33,0xaa34,"Mc"); (0xaa35,0xaa36,"Mn");
    (0xaa40,0xaa42,"Lo"); (0xaa43,0xaa43,"Mn"); (0xaa44,0xaa4b,"Lo");
    (0xaa4c,0xaa4c,"Mn"); (0xaa4d,0xaa4d,"Mc"); (0xaa50,0xaa59,"Nd");
    (0xaa5c,0xaa5f,"Po"); (0xaa60,0xaa6f,"Lo"); (0xaa70,0xaa70,"Lm");
    (0xaa71,0xaa76,"Lo"); (0xaa77,0xaa79,"So"); (0xaa7a,0xaa7a,"Lo");
    (0xaa7b,0xaa7b,"Mc"); (0xaa80,0xaaaf,"Lo"); (0xaab0,0xaab0,"Mn");
    (0xaab1,0xaab1,"Lo"); (0xaab2,0xaab4,"Mn"); (0xaab5,0xaab6,"Lo");
    (0xaab7,0xaab8,"Mn"); (0xaab9,0xaabd,"Lo"); (0xaabe,0xaabf,"Mn");
    (0xaac0,0xaac0,"Lo"); (0xaac1,0xaac1,"Mn"); (0xaac2,0xaac2,"Lo");
    (0xaadb,0xaadc,"Lo"); (0xaadd,0xaadd,"Lm"); (0xaade,0xaadf,"Po");
    (0xaae0,0xaaea,"Lo"); (0xaaeb,0xaaeb,"Mc"); (0xaaec,0xaaed,"Mn");
    (0xaaee,0xaaef,"Mc"); (0xaaf0,0xaaf1,"Po"); (0xaaf2,0xaaf2,"Lo");
    (0xaaf3,0xaaf4,"Lm"); (0xaaf5,0xaaf5,"Mc"); (0xaaf6,0xaaf6,"Mn");
    (0xab01,0xab06,"Lo"); (0xab09,0xab0e,"Lo"); (0xab11,0xab16,"Lo");
    (0xab20,0xab26,"Lo"); (0xab28,0xab2e,"Lo"); (0xabc0,0xabe2,"Lo");
    (0xabe3,0xabe4,"Mc"); (0xabe5,0xabe5,"Mn"); (0xabe6,0xabe7,"Mc");
    (0xabe8,0xabe8,"Mn"); (0xabe9,0xabea,"Mc"); (0xabeb,0xabeb,"Po");
    (0xabec,0xabec,"Mc"); (0xabed,0xabed,"Mn"); (0xabf0,0xabf9,"Nd");
    (0xac00,0xac00,"Lo"); (0xd7a3,0xd7a3,"Lo"); (0xd7b0,0xd7c6,"Lo");
    (0xd7cb,0xd7fb,"Lo"); (0xe000,0xe000,"Co"); (0xf8ff,0xf8ff,"Co");
    (0xf900,0xfa6d,"Lo"); (0xfa70,0xfad9,"Lo"); (0xfb00,0xfb06,"Ll");
    (0xfb13,0xfb17,"Ll"); (0xfb1d,0xfb1d,"Lo"); (0xfb1e,0xfb1e,"Mn");
    (0xfb1f,0xfb28,"Lo"); (0xfb29,0xfb29,"Sm"); (0xfb2a,0xfb36,"Lo");
    (0xfb38,0xfb3c,"Lo"); (0xfb3e,0xfb3e,"Lo"); (0xfb40,0xfb41,"Lo");
    (0xfb43,0xfb44,"Lo"); (0xfb46,0xfbb1,"Lo"); (0xfbb2,0xfbc1,"Sk");
    (0xfbd3,0xfd3d,"Lo"); (0xfd3e,0xfd3e,"Ps"); (0xfd3f,0xfd3f,"Pe");
    (0xfd50,0xfd8f,"Lo"); (0xfd92,0xfdc7,"Lo"); (0xfdf0,0xfdfb,"Lo");
    (0xfdfc,0xfdfc,"Sc"); (0xfdfd,0xfdfd,"So"); (0xfe00,0xfe0f,"Mn");
    (0xfe10,0xfe16,"Po"); (0xfe17,0xfe17,"Ps"); (0xfe18,0xfe18,"Pe");
    (0xfe19,0xfe19,"Po"); (0xfe20,0xfe26,"Mn"); (0xfe30,0xfe30,"Po");
    (0xfe31,0xfe32,"Pd"); (0xfe33,0xfe34,"Pc"); (0xfe35,0xfe35,"Ps");
    (0xfe36,0xfe36,"Pe"); (0xfe37,0xfe37,"Ps"); (0xfe38,0xfe38,"Pe");
    (0xfe39,0xfe39,"Ps"); (0xfe3a,0xfe3a,"Pe"); (0xfe3b,0xfe3b,"Ps");
    (0xfe3c,0xfe3c,"Pe"); (0xfe3d,0xfe3d,"Ps"); (0xfe3e,0xfe3e,"Pe");
    (0xfe3f,0xfe3f,"Ps"); (0xfe40,0xfe40,"Pe"); (0xfe41,0xfe41,"Ps");
    (0xfe42,0xfe42,"Pe"); (0xfe43,0xfe43,"Ps"); (0xfe44,0xfe44,"Pe");
    (0xfe45,0xfe46,"Po"); (0xfe47,0xfe47,"Ps"); (0xfe48,0xfe48,"Pe");
    (0xfe49,0xfe4c,"Po"); (0xfe4d,0xfe4f,"Pc"); (0xfe50,0xfe52,"Po");
    (0xfe54,0xfe57,"Po"); (0xfe58,0xfe58,"Pd"); (0xfe59,0xfe59,"Ps");
    (0xfe5a,0xfe5a,"Pe"); (0xfe5b,0xfe5b,"Ps"); (0xfe5c,0xfe5c,"Pe");
    (0xfe5d,0xfe5d,"Ps"); (0xfe5e,0xfe5e,"Pe"); (0xfe5f,0xfe61,"Po");
    (0xfe62,0xfe62,"Sm"); (0xfe63,0xfe63,"Pd"); (0xfe64,0xfe66,"Sm");
    (0xfe68,0xfe68,"Po"); (0xfe69,0xfe69,"Sc"); (0xfe6a,0xfe6b,"Po");
    (0xfe70,0xfe74,"Lo"); (0xfe76,0xfefc,"Lo"); (0xfeff,0xfeff,"Cf");
    (0xff01,0xff03,"Po"); (0xff04,0xff04,"Sc"); (0xff05,0xff07,"Po");
    (0xff08,0xff08,"Ps"); (0xff09,0xff09,"Pe"); (0xff0a,0xff0a,"Po");
    (0xff0b,0xff0b,"Sm"); (0xff0c,0xff0c,"Po"); (0xff0d,0xff0d,"Pd");
    (0xff0e,0xff0f,"Po"); (0xff10,0xff19,"Nd"); (0xff1a,0xff1b,"Po");
    (0xff1c,0xff1e,"Sm"); (0xff1f,0xff20,"Po"); (0xff21,0xff3a,"Lu");
    (0xff3b,0xff3b,"Ps"); (0xff3c,0xff3c,"Po"); (0xff3d,0xff3d,"Pe");
    (0xff3e,0xff3e,"Sk"); (0xff3f,0xff3f,"Pc"); (0xff40,0xff40,"Sk");
    (0xff41,0xff5a,"Ll"); (0xff5b,0xff5b,"Ps"); (0xff5c,0xff5c,"Sm");
    (0xff5d,0xff5d,"Pe"); (0xff5e,0xff5e,"Sm"); (0xff5f,0xff5f,"Ps");
    (0xff60,0xff60,"Pe"); (0xff61,0xff61,"Po"); (0xff62,0xff62,"Ps");
    (0xff63,0xff63,"Pe"); (0xff64,0xff65,"Po"); (0xff66,0xff6f,"Lo");
    (0xff70,0xff70,"Lm"); (0xff71,0xff9d,"Lo"); (0xff9e,0xff9f,"Lm");
    (0xffa0,0xffbe,"Lo"); (0xffc2,0xffc7,"Lo"); (0xffca,0xffcf,"Lo");
    (0xffd2,0xffd7,"Lo"); (0xffda,0xffdc,"Lo"); (0xffe0,0xffe1,"Sc");
    (0xffe2,0xffe2,"Sm"); (0xffe3,0xffe3,"Sk"); (0xffe4,0xffe4,"So");
    (0xffe5,0xffe6,"Sc"); (0xffe8,0xffe8,"So"); (0xffe9,0xffec,"Sm");
    (0xffed,0xffee,"So"); (0xfff9,0xfffb,"Cf"); (0xfffc,0xffff,"So");
    (0x10000,0x1000b,"Lo"); (0x1000d,0x10026,"Lo");
    (0x10028,0x1003a,"Lo"); (0x1003c,0x1003d,"Lo");
    (0x1003f,0x1004d,"Lo"); (0x10050,0x1005d,"Lo");
    (0x10080,0x100fa,"Lo"); (0x10100,0x10102,"Po");
    (0x10107,0x10133,"No"); (0x10137,0x1013f,"So");
    (0x10140,0x10174,"Nl"); (0x10175,0x10178,"No");
    (0x10179,0x10189,"So"); (0x1018a,0x1018a,"No");
    (0x10190,0x1019b,"So"); (0x101d0,0x101fc,"So");
    (0x101fd,0x101fd,"Mn"); (0x10280,0x1029c,"Lo");
    (0x102a0,0x102d0,"Lo"); (0x10300,0x1031e,"Lo");
    (0x10320,0x10323,"No"); (0x10330,0x10340,"Lo");
    (0x10341,0x10341,"Nl"); (0x10342,0x10349,"Lo");
    (0x1034a,0x1034a,"Nl"); (0x10380,0x1039d,"Lo");
    (0x1039f,0x1039f,"Po"); (0x103a0,0x103c3,"Lo");
    (0x103c8,0x103cf,"Lo"); (0x103d0,0x103d0,"Po");
    (0x103d1,0x103d5,"Nl"); (0x10400,0x10427,"Lu");
    (0x10428,0x1044f,"Ll"); (0x10450,0x1049d,"Lo");
    (0x104a0,0x104a9,"Nd"); (0x10800,0x10805,"Lo");
    (0x10808,0x10808,"Lo"); (0x1080a,0x10835,"Lo");
    (0x10837,0x10838,"Lo"); (0x1083c,0x1083c,"Lo");
    (0x1083f,0x10855,"Lo"); (0x10857,0x10857,"Po");
    (0x10858,0x1085f,"No"); (0x10900,0x10915,"Lo");
    (0x10916,0x1091b,"No"); (0x1091f,0x1091f,"Po");
    (0x10920,0x10939,"Lo"); (0x1093f,0x1093f,"Po");
    (0x10980,0x109b7,"Lo"); (0x109be,0x109bf,"Lo");
    (0x10a00,0x10a00,"Lo"); (0x10a01,0x10a03,"Mn");
    (0x10a05,0x10a06,"Mn"); (0x10a0c,0x10a0f,"Mn");
    (0x10a10,0x10a13,"Lo"); (0x10a15,0x10a17,"Lo");
    (0x10a19,0x10a33,"Lo"); (0x10a38,0x10a3a,"Mn");
    (0x10a3f,0x10a3f,"Mn"); (0x10a40,0x10a47,"No");
    (0x10a50,0x10a58,"Po"); (0x10a60,0x10a7c,"Lo");
    (0x10a7d,0x10a7e,"No"); (0x10a7f,0x10a7f,"Po");
    (0x10b00,0x10b35,"Lo"); (0x10b39,0x10b3f,"Po");
    (0x10b40,0x10b55,"Lo"); (0x10b58,0x10b5f,"No");
    (0x10b60,0x10b72,"Lo"); (0x10b78,0x10b7f,"No");
    (0x10c00,0x10c48,"Lo"); (0x10e60,0x10e7e,"No");
    (0x11000,0x11000,"Mc"); (0x11001,0x11001,"Mn");
    (0x11002,0x11002,"Mc"); (0x11003,0x11037,"Lo");
    (0x11038,0x11046,"Mn"); (0x11047,0x1104d,"Po");
    (0x11052,0x11065,"No"); (0x11066,0x1106f,"Nd");
    (0x11080,0x11081,"Mn"); (0x11082,0x11082,"Mc");
    (0x11083,0x110af,"Lo"); (0x110b0,0x110b2,"Mc");
    (0x110b3,0x110b6,"Mn"); (0x110b7,0x110b8,"Mc");
    (0x110b9,0x110ba,"Mn"); (0x110bb,0x110bc,"Po");
    (0x110bd,0x110bd,"Cf"); (0x110be,0x110c1,"Po");
    (0x110d0,0x110e8,"Lo"); (0x110f0,0x110f9,"Nd");
    (0x11100,0x11102,"Mn"); (0x11103,0x11126,"Lo");
    (0x11127,0x1112b,"Mn"); (0x1112c,0x1112c,"Mc");
    (0x1112d,0x11134,"Mn"); (0x11136,0x1113f,"Nd");
    (0x11140,0x11143,"Po"); (0x11180,0x11181,"Mn");
    (0x11182,0x11182,"Mc"); (0x11183,0x111b2,"Lo");
    (0x111b3,0x111b5,"Mc"); (0x111b6,0x111be,"Mn");
    (0x111bf,0x111c0,"Mc"); (0x111c1,0x111c4,"Lo");
    (0x111c5,0x111c8,"Po"); (0x111d0,0x111d9,"Nd");
    (0x11680,0x116aa,"Lo"); (0x116ab,0x116ab,"Mn");
    (0x116ac,0x116ac,"Mc"); (0x116ad,0x116ad,"Mn");
    (0x116ae,0x116af,"Mc"); (0x116b0,0x116b5,"Mn");
    (0x116b6,0x116b6,"Mc"); (0x116b7,0x116b7,"Mn");
    (0x116c0,0x116c9,"Nd"); (0x12000,0x1236e,"Lo");
    (0x12400,0x12462,"Nl"); (0x12470,0x12473,"Po");
    (0x13000,0x1342e,"Lo"); (0x16800,0x16a38,"Lo");
    (0x16f00,0x16f44,"Lo"); (0x16f50,0x16f50,"Lo");
    (0x16f51,0x16f7e,"Mc"); (0x16f8f,0x16f92,"Mn");
    (0x16f93,0x16f9f,"Lm"); (0x1b000,0x1b001,"Lo");
    (0x1d000,0x1d0f5,"So"); (0x1d100,0x1d126,"So");
    (0x1d129,0x1d164,"So"); (0x1d165,0x1d166,"Mc");
    (0x1d167,0x1d169,"Mn"); (0x1d16a,0x1d16c,"So");
    (0x1d16d,0x1d172,"Mc"); (0x1d173,0x1d17a,"Cf");
    (0x1d17b,0x1d182,"Mn"); (0x1d183,0x1d184,"So");
    (0x1d185,0x1d18b,"Mn"); (0x1d18c,0x1d1a9,"So");
    (0x1d1aa,0x1d1ad,"Mn"); (0x1d1ae,0x1d1dd,"So");
    (0x1d200,0x1d241,"So"); (0x1d242,0x1d244,"Mn");
    (0x1d245,0x1d245,"So"); (0x1d300,0x1d356,"So");
    (0x1d360,0x1d371,"No"); (0x1d400,0x1d419,"Lu");
    (0x1d41a,0x1d433,"Ll"); (0x1d434,0x1d44d,"Lu");
    (0x1d44e,0x1d454,"Ll"); (0x1d456,0x1d467,"Ll");
    (0x1d468,0x1d481,"Lu"); (0x1d482,0x1d49b,"Ll");
    (0x1d49c,0x1d49c,"Lu"); (0x1d49e,0x1d49f,"Lu");
    (0x1d4a2,0x1d4a2,"Lu"); (0x1d4a5,0x1d4a6,"Lu");
    (0x1d4a9,0x1d4ac,"Lu"); (0x1d4ae,0x1d4b5,"Lu");
    (0x1d4b6,0x1d4b9,"Ll"); (0x1d4bb,0x1d4bb,"Ll");
    (0x1d4bd,0x1d4c3,"Ll"); (0x1d4c5,0x1d4cf,"Ll");
    (0x1d4d0,0x1d4e9,"Lu"); (0x1d4ea,0x1d503,"Ll");
    (0x1d504,0x1d505,"Lu"); (0x1d507,0x1d50a,"Lu");
    (0x1d50d,0x1d514,"Lu"); (0x1d516,0x1d51c,"Lu");
    (0x1d51e,0x1d537,"Ll"); (0x1d538,0x1d539,"Lu");
    (0x1d53b,0x1d53e,"Lu"); (0x1d540,0x1d544,"Lu");
    (0x1d546,0x1d546,"Lu"); (0x1d54a,0x1d550,"Lu");
    (0x1d552,0x1d56b,"Ll"); (0x1d56c,0x1d585,"Lu");
    (0x1d586,0x1d59f,"Ll"); (0x1d5a0,0x1d5b9,"Lu");
    (0x1d5ba,0x1d5d3,"Ll"); (0x1d5d4,0x1d5ed,"Lu");
    (0x1d5ee,0x1d607,"Ll"); (0x1d608,0x1d621,"Lu");
    (0x1d622,0x1d63b,"Ll"); (0x1d63c,0x1d655,"Lu");
    (0x1d656,0x1d66f,"Ll"); (0x1d670,0x1d689,"Lu");
    (0x1d68a,0x1d6a5,"Ll"); (0x1d6a8,0x1d6c0,"Lu");
    (0x1d6c1,0x1d6c1,"Sm"); (0x1d6c2,0x1d6da,"Ll");
    (0x1d6db,0x1d6db,"Sm"); (0x1d6dc,0x1d6e1,"Ll");
    (0x1d6e2,0x1d6fa,"Lu"); (0x1d6fb,0x1d6fb,"Sm");
    (0x1d6fc,0x1d714,"Ll"); (0x1d715,0x1d715,"Sm");
    (0x1d716,0x1d71b,"Ll"); (0x1d71c,0x1d734,"Lu");
    (0x1d735,0x1d735,"Sm"); (0x1d736,0x1d74e,"Ll");
    (0x1d74f,0x1d74f,"Sm"); (0x1d750,0x1d755,"Ll");
    (0x1d756,0x1d76e,"Lu"); (0x1d76f,0x1d76f,"Sm");
    (0x1d770,0x1d788,"Ll"); (0x1d789,0x1d789,"Sm");
    (0x1d78a,0x1d78f,"Ll"); (0x1d790,0x1d7a8,"Lu");
    (0x1d7a9,0x1d7a9,"Sm"); (0x1d7aa,0x1d7c2,"Ll");
    (0x1d7c3,0x1d7c3,"Sm"); (0x1d7c4,0x1d7c9,"Ll");
    (0x1d7ca,0x1d7ca,"Lu"); (0x1d7cb,0x1d7cb,"Ll");
    (0x1d7ce,0x1d7ff,"Nd"); (0x1ee00,0x1ee03,"Lo");
    (0x1ee05,0x1ee1f,"Lo"); (0x1ee21,0x1ee22,"Lo");
    (0x1ee24,0x1ee24,"Lo"); (0x1ee27,0x1ee27,"Lo");
    (0x1ee29,0x1ee32,"Lo"); (0x1ee34,0x1ee37,"Lo");
    (0x1ee39,0x1ee39,"Lo"); (0x1ee3b,0x1ee3b,"Lo");
    (0x1ee42,0x1ee42,"Lo"); (0x1ee47,0x1ee47,"Lo");
    (0x1ee49,0x1ee49,"Lo"); (0x1ee4b,0x1ee4b,"Lo");
    (0x1ee4d,0x1ee4f,"Lo"); (0x1ee51,0x1ee52,"Lo");
    (0x1ee54,0x1ee54,"Lo"); (0x1ee57,0x1ee57,"Lo");
    (0x1ee59,0x1ee59,"Lo"); (0x1ee5b,0x1ee5b,"Lo");
    (0x1ee5d,0x1ee5d,"Lo"); (0x1ee5f,0x1ee5f,"Lo");
    (0x1ee61,0x1ee62,"Lo"); (0x1ee64,0x1ee64,"Lo");
    (0x1ee67,0x1ee6a,"Lo"); (0x1ee6c,0x1ee72,"Lo");
    (0x1ee74,0x1ee77,"Lo"); (0x1ee79,0x1ee7c,"Lo");
    (0x1ee7e,0x1ee7e,"Lo"); (0x1ee80,0x1ee89,"Lo");
    (0x1ee8b,0x1ee9b,"Lo"); (0x1eea1,0x1eea3,"Lo");
    (0x1eea5,0x1eea9,"Lo"); (0x1eeab,0x1eebb,"Lo");
    (0x1eef0,0x1eef1,"Sm"); (0x1f000,0x1f02b,"So");
    (0x1f030,0x1f093,"So"); (0x1f0a0,0x1f0ae,"So");
    (0x1f0b1,0x1f0be,"So"); (0x1f0c1,0x1f0cf,"So");
    (0x1f0d1,0x1f0df,"So"); (0x1f100,0x1f10a,"No");
    (0x1f110,0x1f12e,"So"); (0x1f130,0x1f16b,"So");
    (0x1f170,0x1f19a,"So"); (0x1f1e6,0x1f202,"So");
    (0x1f210,0x1f23a,"So"); (0x1f240,0x1f248,"So");
    (0x1f250,0x1f251,"So"); (0x1f300,0x1f320,"So");
    (0x1f330,0x1f335,"So"); (0x1f337,0x1f37c,"So");
    (0x1f380,0x1f393,"So"); (0x1f3a0,0x1f3c4,"So");
    (0x1f3c6,0x1f3ca,"So"); (0x1f3e0,0x1f3f0,"So");
    (0x1f400,0x1f43e,"So"); (0x1f440,0x1f440,"So");
    (0x1f442,0x1f4f7,"So"); (0x1f4f9,0x1f4fc,"So");
    (0x1f500,0x1f53d,"So"); (0x1f540,0x1f543,"So");
    (0x1f550,0x1f567,"So"); (0x1f5fb,0x1f640,"So");
    (0x1f645,0x1f64f,"So"); (0x1f680,0x1f6c5,"So");
    (0x1f700,0x1f773,"So"); (0x20000,0x20000,"Lo");
    (0x2a6d6,0x2a6d6,"Lo"); (0x2a700,0x2a700,"Lo");
    (0x2b734,0x2b734,"Lo"); (0x2b740,0x2b740,"Lo");
    (0x2b81d,0x2b81d,"Lo"); (0x2f800,0x2fa1d,"Lo");
    (0xe0001,0xe0001,"Cf"); (0xe0020,0xe007f,"Cf");
    (0xe0100,0xe01ef,"Mn"); (0xf0000,0xf0000,"Co");
    (0xffffd,0xffffd,"Co");
  |]

(* Listed category of [cp], or None when sqlite's
   table does not list it *)
let fts_category_of_cp cp =
  let lo = ref 0 in
  let hi = ref (Array.length fts_category_ranges - 1) in
  let result = ref None in
  while !lo <= !hi && !result = None do
    let mid = (!lo + !hi) / 2 in
    let a, b, cat = fts_category_ranges.(mid) in
    if cp < a then hi := mid - 1
    else if cp > b then lo := mid + 1
    else result := Some cat
  done;
  !result

(* A categories entry sqlite's constructor accepts:
   exactly two characters, and when the first is a
   real major class (C L M N P S Z) the second must
   be '*' or a subcategory sqlite knows for it
   ('LC' included); any other pair ('XX', 'l*',
   ',L') is accepted and matches nothing.  Probed
   over all letter/digit pairs. *)
let fts_categories_entry_ok entry =
  String.length entry = 2
  &&
  let subcats =
    match entry.[0] with
    | 'C' -> Some "cfnos"
    | 'L' -> Some "lmotuC"
    | 'M' -> Some "cen"
    | 'N' -> Some "dlo"
    | 'P' -> Some "cdefios"
    | 'S' -> Some "ckmo"
    | 'Z' -> Some "lps"
    | _ -> None
  in
  match subcats with
  | None -> true
  | Some subs ->
      entry.[1] = '*' || String.contains subs entry.[1]

(* Override characters sqlite's tokenize directive
   can carry: a single or double quote ends the
   quoted argument there (constructor parse error,
   probed), and NUL cannot appear in the
   declaration text *)
let fts_override_chars_ok s =
  String.for_all
    (fun c -> c <> '\'' && c <> '"' && c <> '\000')
    s

(* Codepoints named by an override group string;
   invalid UTF-8 bytes name nothing *)
let fts_override_cps s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then List.rev acc
    else
      let cp, len = fts_utf8_decode s i in
      go (i + len) (if cp < 0 then acc else cp :: acc)
  in
  go 0 []

(* Is [cp] a token character under [opts]?  The
   diacritic marks are the caller's business (see
   fts_tokenize); this answers for every other
   codepoint, and for a mark it answers whether
   its category is in the set, which is exactly
   when a mark may start a token. *)
let fts_unicode61_is_token opts cp =
  if cp <= 0 then false
  else
    let override =
      List.fold_left
        (fun acc (is_tokenchars, chars) ->
          if List.mem cp (fts_override_cps chars) then
            Some is_tokenchars
          else acc)
        None opts.u61_overrides
    in
    match override with
    | Some is_token -> is_token
    | None -> (
        match opts.u61_categories with
        | None -> fts_is_token_cp cp
        | Some entries -> (
            match fts_category_of_cp cp with
            | None -> entries <> []
            | Some cat ->
                List.exists
                  (fun entry ->
                    String.length entry = 2
                    && entry.[0] = cat.[0]
                    && (entry.[1] = '*' || entry.[1] = cat.[1]))
                  entries))

let unicode61_options_of_tokenizer = function
  | Wfts_unicode61 rd ->
      { u61_remove_diacritics = rd;
        u61_categories = None;
        u61_overrides = [] }
  | Wfts_unicode61_opts opts -> opts
  | Wfts_ascii | Wfts_trigram _ -> assert false

(* Porter stemmer, byte-wise as sqlite's fts5 porter
   tokenizer applies it to the folded token: classic
   Porter with the logi rule and sqlite's edge
   behavior (sses/ies need a non-empty stem, bare
   eed stems to e, yy counts as a double consonant).
   Differentially exact against sqlite 3.45.1 on
   1.14M generated words (phase 66).  Tokens of
   length <= 2 are unchanged. *)
let fts_porter_stem word =
  let n = String.length word in
  if n <= 2 then word
  else begin
    let s = Bytes.of_string word in
    let k = ref (n - 1) in
    let j = ref !k in
    let rec cons i =
      match Bytes.get s i with
      | 'a' | 'e' | 'i' | 'o' | 'u' -> false
      | 'y' -> i = 0 || not (cons (i - 1))
      | _ -> true
    in
    let m_upto upto =
      let count = ref 0 in
      let i = ref 0 in
      let rec skip_cons () =
        if !i <= upto && cons !i then begin
          incr i;
          skip_cons ()
        end
      in
      let rec skip_vowel () =
        if !i <= upto && not (cons !i) then begin
          incr i;
          skip_vowel ()
        end
      in
      skip_cons ();
      let rec loop () =
        if !i <= upto then begin
          skip_vowel ();
          if !i <= upto then begin
            incr count;
            skip_cons ();
            loop ()
          end
        end
      in
      loop ();
      !count
    in
    let vowel_in upto =
      let rec go i =
        i <= upto && ((not (cons i)) || go (i + 1))
      in
      go 0
    in
    let doublec upto =
      upto >= 1
      && Bytes.get s upto = Bytes.get s (upto - 1)
      && (cons upto || Bytes.get s upto = 'y')
    in
    let cvc upto =
      upto >= 2 && cons (upto - 2)
      && not (cons (upto - 1))
      && cons upto
      &&
      match Bytes.get s upto with
      | 'w' | 'x' | 'y' -> false
      | _ -> true
    in
    let ends suffix =
      let l = String.length suffix in
      if l > !k + 1 then false
      else if
        Bytes.sub_string s (!k - l + 1) l <> suffix
      then false
      else begin
        j := !k - l;
        true
      end
    in
    let setto replacement =
      let l = String.length replacement in
      Bytes.blit_string replacement 0 s (!j + 1) l;
      k := !j + l
    in
    (* step 1a *)
    if Bytes.get s !k = 's' then begin
      if ends "sses" && !j >= 0 then k := !k - 2
      else if ends "ies" && !j >= 0 then setto "i"
      else if Bytes.get s (!k - 1) <> 's' then decr k
    end;
    (* step 1b *)
    if ends "eed" then begin
      if !j < 0 then k := !k - 2
      else if m_upto !j > 0 then decr k
    end
    else if (ends "ed" || ends "ing") && vowel_in !j then begin
      k := !j;
      if ends "at" then setto "ate"
      else if ends "bl" then setto "ble"
      else if ends "iz" then setto "ize"
      else if doublec !k then begin
        match Bytes.get s !k with
        | 'l' | 's' | 'z' -> ()
        | _ -> decr k
      end
      else if m_upto !k = 1 && cvc !k then begin
        incr k;
        Bytes.set s !k 'e'
      end
    end;
    (* step 1c *)
    if ends "y" && vowel_in !j then Bytes.set s !k 'i';
    (* step 2 *)
    (if !k >= 1 then
       let r suffix replacement =
         if ends suffix && m_upto !j > 0 then
           setto replacement
       in
       match Bytes.get s (!k - 1) with
       | 'a' ->
           if ends "ational" then begin
             if m_upto !j > 0 then setto "ate"
           end
           else r "tional" "tion"
       | 'c' ->
           if ends "enci" then begin
             if m_upto !j > 0 then setto "ence"
           end
           else r "anci" "ance"
       | 'e' -> r "izer" "ize"
       | 'l' ->
           if ends "bli" then begin
             if m_upto !j > 0 then setto "ble"
           end
           else if ends "alli" then begin
             if m_upto !j > 0 then setto "al"
           end
           else if ends "entli" then begin
             if m_upto !j > 0 then setto "ent"
           end
           else if ends "eli" then begin
             if m_upto !j > 0 then setto "e"
           end
           else r "ousli" "ous"
       | 'o' ->
           if ends "ization" then begin
             if m_upto !j > 0 then setto "ize"
           end
           else if ends "ation" then begin
             if m_upto !j > 0 then setto "ate"
           end
           else r "ator" "ate"
       | 's' ->
           if ends "alism" then begin
             if m_upto !j > 0 then setto "al"
           end
           else if ends "iveness" then begin
             if m_upto !j > 0 then setto "ive"
           end
           else if ends "fulness" then begin
             if m_upto !j > 0 then setto "ful"
           end
           else r "ousness" "ous"
       | 't' ->
           if ends "aliti" then begin
             if m_upto !j > 0 then setto "al"
           end
           else if ends "iviti" then begin
             if m_upto !j > 0 then setto "ive"
           end
           else r "biliti" "ble"
       | 'g' -> r "logi" "log"
       | _ -> ());
    (* step 3 *)
    (let r suffix replacement =
       if ends suffix && m_upto !j > 0 then
         setto replacement
     in
     match Bytes.get s !k with
     | 'e' ->
         if ends "icate" then begin
           if m_upto !j > 0 then setto "ic"
         end
         else if ends "ative" then begin
           if m_upto !j > 0 then k := !j
         end
         else r "alize" "al"
     | 'i' -> r "iciti" "ic"
     | 'l' ->
         if ends "ical" then begin
           if m_upto !j > 0 then setto "ic"
         end
         else if ends "ful" && m_upto !j > 0 then
           k := !j
     | 's' ->
         if ends "ness" && m_upto !j > 0 then k := !j
     | _ -> ());
    (* step 4 *)
    (if !k >= 1 then
       let r suffix =
         if ends suffix && m_upto !j > 1 then k := !j
       in
       match Bytes.get s (!k - 1) with
       | 'a' -> r "al"
       | 'c' ->
           if ends "ance" then begin
             if m_upto !j > 1 then k := !j
           end
           else r "ence"
       | 'e' -> r "er"
       | 'i' -> r "ic"
       | 'l' ->
           if ends "able" then begin
             if m_upto !j > 1 then k := !j
           end
           else r "ible"
       | 'n' ->
           if ends "ant" then begin
             if m_upto !j > 1 then k := !j
           end
           else if ends "ement" then begin
             if m_upto !j > 1 then k := !j
           end
           else if ends "ment" then begin
             if m_upto !j > 1 then k := !j
           end
           else r "ent"
       | 'o' ->
           if
             ends "ion" && !j >= 0
             &&
             (match Bytes.get s !j with
              | 's' | 't' -> true
              | _ -> false)
           then begin
             if m_upto !j > 1 then k := !j
           end
           else r "ou"
       | 's' -> r "ism"
       | 't' ->
           if ends "ate" then begin
             if m_upto !j > 1 then k := !j
           end
           else r "iti"
       | 'u' -> r "ous"
       | 'v' -> r "ive"
       | 'z' -> r "ize"
       | _ -> ());
    (* step 5 *)
    j := !k;
    if Bytes.get s !k = 'e' then begin
      let a = m_upto !k in
      if a > 1 || (a = 1 && not (cvc (!k - 1))) then
        decr k
    end;
    if
      Bytes.get s !k = 'l' && doublec !k && m_upto !k > 1
    then decr k;
    Bytes.sub_string s 0 (!k + 1)
  end

(* Trigram character decode (phase 68): sqlite's
   sqlite3Utf8Read model, which the trigram tokenizer
   uses -- a stray continuation byte is its own
   character (its byte value), a lead byte consumes
   every following continuation byte however many,
   and a result below 0x80, a surrogate or
   0xFFFE/0xFFFF becomes U+FFFD.  Encoding is
   sqlite3Utf8Write, whose 4-byte form masks the
   codepoint, so overlong and over-range sequences
   re-encode lossily exactly as sqlite indexes them. *)
let fts_trigram_decode s i =
  let n = String.length s in
  let b0 = Char.code s.[i] in
  if b0 < 0xc0 then (b0, 1)
  else begin
    let init =
      if b0 < 0xe0 then b0 - 0xc0
      else if b0 < 0xf0 then b0 - 0xe0
      else if b0 < 0xf8 then b0 - 0xf0
      else 0
    in
    let cp = ref init in
    let j = ref (i + 1) in
    while
      !j < n && Char.code s.[!j] land 0xc0 = 0x80
    do
      cp :=
        ((!cp lsl 6) + (Char.code s.[!j] land 0x3f))
        land 0xffffffff;
      incr j
    done;
    let cp =
      if
        !cp < 0x80
        || !cp land 0xfffff800 = 0xd800
        || !cp land 0xfffffffe = 0xfffe
      then 0xfffd
      else !cp
    in
    (cp, !j - i)
  end

let fts_trigram_encode buf cp =
  if cp < 0x80 then Buffer.add_char buf (Char.chr cp)
  else if cp < 0x800 then begin
    Buffer.add_char buf (Char.chr (0xc0 lor (cp lsr 6)));
    Buffer.add_char buf
      (Char.chr (0x80 lor (cp land 0x3f)))
  end
  else if cp < 0x10000 then begin
    Buffer.add_char buf
      (Char.chr (0xe0 lor (cp lsr 12)));
    Buffer.add_char buf
      (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buf
      (Char.chr (0x80 lor (cp land 0x3f)))
  end
  else begin
    Buffer.add_char buf
      (Char.chr (0xf0 lor ((cp lsr 18) land 0x07)));
    Buffer.add_char buf
      (Char.chr (0x80 lor ((cp lsr 12) land 0x3f)));
    Buffer.add_char buf
      (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buf
      (Char.chr (0x80 lor (cp land 0x3f)))
  end

(* Tokenize one indexed value's text form.  Returns
   tokens in order; positions are list indices. *)
let fts_tokenize spec text =
  let tokens = ref [] in
  let buf = Buffer.create 32 in
  (* a token started by a codepoint that emits
     nothing (a diacritic mark whose category is in
     the categories set, dropped by
     remove_diacritics >= 1) is still a token: sqlite
     indexes it as the empty term (phase 75 probe) *)
  let started = ref false in
  let flush () =
    if Buffer.length buf > 0 || !started then begin
      let token = Buffer.contents buf in
      Buffer.clear buf;
      started := false;
      tokens :=
        (if spec.wf_porter then fts_porter_stem token
         else token)
        :: !tokens
    end
  in
  (match spec.wf_tokenizer with
   | Wfts_ascii ->
       String.iter
         (fun c ->
           let code = Char.code c in
           if
             (code >= 0x30 && code <= 0x39)
             || (code >= 0x41 && code <= 0x5a)
             || (code >= 0x61 && code <= 0x7a)
             || code >= 0x80
           then
             Buffer.add_char buf
               (if code >= 0x41 && code <= 0x5a then
                  Char.chr (code + 32)
                else c)
           else flush ())
         text
   | Wfts_unicode61 _ | Wfts_unicode61_opts _ ->
       let opts =
         unicode61_options_of_tokenizer spec.wf_tokenizer
       in
       let rd = opts.u61_remove_diacritics in
       let n = String.length text in
       let i = ref 0 in
       while !i < n do
         let cp, len = fts_utf8_decode text !i in
         i := !i + len;
         if cp < 0 then flush ()
         else if fts_is_dropped_mark cp then
           (* A diacritic mark attaches to a token in
              progress whatever the categories and
              overrides say; standing alone it starts
              a token only when its category (Mn) is
              in the categories set, and is a
              separator otherwise (phase 75 probes).
              remove_diacritics >= 1 drops it from
              the emitted term either way. *)
           if !started || Buffer.length buf > 0 then begin
             if rd = 0 then fts_utf8_encode buf cp
           end
           else if
             (match opts.u61_categories with
              | None -> false
              | Some _ ->
                  fts_unicode61_is_token
                    { opts with u61_overrides = [] }
                    cp)
           then begin
             started := true;
             if rd = 0 then fts_utf8_encode buf cp
           end
           else flush ()
         else if fts_unicode61_is_token opts cp then begin
           started := true;
           fts_utf8_encode buf (fts_fold_cp rd cp)
         end
         else flush ()
       done
   | Wfts_trigram (case_sensitive, rd) ->
       (* every character counts, separators included:
          tokens are the overlapping 3-character
          windows of the folded character stream.
          Case folding is the unicode61 rd0 fold;
          remove_diacritics >= 1 drops combining marks
          from the stream and folds with the rd2 table
          (both probed against sqlite 3.45.1).  Porter,
          when set, stems each trigram token. *)
       let n = String.length text in
       let chars = ref [] in
       let i = ref 0 in
       while !i < n do
         let cp, len = fts_trigram_decode text !i in
         i := !i + len;
         if rd >= 1 && fts_is_dropped_mark cp then ()
         else begin
           let cp =
             if case_sensitive then cp
             else if rd >= 1 then fts_fold_cp 2 cp
             else fts_fold_cp 0 cp
           in
           let one = Buffer.create 4 in
           fts_trigram_encode one cp;
           chars := Buffer.contents one :: !chars
         end
       done;
       let rec windows = function
         | a :: (b :: c :: _ as rest) ->
             let token = a ^ b ^ c in
             tokens :=
               (if spec.wf_porter then
                  fts_porter_stem token
                else token)
               :: !tokens;
             windows rest
         | _ -> ()
       in
       windows (List.rev !chars));
  flush ();
  List.rev !tokens

(* Duck-side MATCH (phase 78): query a duck table
   under an FTS5 spec (typically the spec
   [write_options_of_sqlite_file] derived for an
   imported table) with sqlite FTS5 semantics.
   Documents and query leaves are tokenized by the
   same [fts_tokenize] the export writer uses, so a
   unicode61 categories/tokenchars/separators spec
   (phase 75) classifies, folds
   (remove_diacritics), case-folds and porter-stems
   in duck exactly as sqlite does in the exported
   file; before this phase the only duck FTS was
   session_search's fixed porter unicode61
   remove_diacritics 2 scan, which ordered 31 of
   89 synthetic categories/tokenchars/separators
   queries differently from sqlite.  Query syntax
   is the FTS5 standard-syntax subset session_search
   parses (term/prefix/phrase with last-token
   prefix, AND/OR/binary NOT, implicit AND, NEAR,
   [^] anchor, column filters/sets/groups),
   generalized to the spec's columns: a bareword or
   quoted phrase is tokenized by the spec, zero
   tokens is a leaf matching nothing (sqlite:
   MATCH '123' under categories 'L*' is empty, not
   an error), several tokens a phrase.  Scoring is
   FTS5 bm25: per-leaf df/idf (floored at 1e-6),
   column weights inside tf saturation
   (k1 = 1.2, b = 0.75), document length over all
   indexed columns, corpus N/average length from
   the carried averages blob when the spec has one
   (contentless dead versions keep counting, as in
   sqlite) and from the live documents otherwise.
   detail=column/none refuse phrase/NEAR (and
   detail=none column filters) with sqlite's error
   wording.  Phase 81: bm25 mirrors sqlite's
   contentless quirks -- a contentless detail!=full
   table scores identically 0 (no positions to count
   tf from; contentful/external read their content
   and score normally), and a contentless
   columnsize=0 detail=full table scores with
   document length -<indexed columns> (sqlite's
   absent _docsize reads back as -1 per indexed
   column, 0 per UNINDEXED one, probed).  Rowids mirror the export writer:
   contentful/contentless rows are 1..N in duck row
   order (an imported table's original rowid gaps
   are not retained in duck), external rows take
   the content_rowid column (or 1..N).  External
   documents tokenize the post-affinity stored
   values when the caller passes [?column_types]
   (the derived [wo_column_types] shape, phase
   79), mirroring the export writer and sqlite's
   rebuild: a duck cell holding a pre-affinity
   value (Text '00123' in an INTEGER column, Int
   7 or imported Text '2' in a REAL column)
   matches as the stored value (123, 7.0, 2.0)
   does.  Table and column lookup in
   [column_types] is case-insensitive, as an FTS5
   declaration may spell TITLE over a content
   column Title.  Without [column_types] external
   documents tokenize the duck cells as stored.
   The content_rowid cell coerces to the index rowid
   as sqlite's rebuild coerces the stored value
   (phase 80): the column's declared affinity first
   (when [column_types] names it), then
   sqlite3_value_int64 semantics -- NULL 0, REAL
   truncated and clamped, TEXT/BLOB integer-prefix
   parse ('1e2' is 1 under BLOB affinity, 100 under
   INTEGER/REAL affinity where storage already
   converted it).  Without [column_types] no affinity
   is known and the cell coerces as stored.  Two
   documents coercing to one rowid both stay in
   the index (phase 135, probed 3.45.1): per term
   the last document containing it wins its
   position list whole, terms only in earlier
   documents stay, averages count every document,
   _docsize and bm25 length are last-document,
   df counts the rowid once.  A prefix leaf unions
   its terms' positions unless a configured prefix
   index at least as long as the query prefix
   applies, whose own last-wins postings union.
   When bm25 needs the content row (detail=column
   or none tf, columnsize=0 length) sqlite looks
   it up by content_rowid equality under the column
   affinity -- first match supplies tf/length, no
   match is "database disk image is malformed",
   for a lone coerced key too. *)
type fts_match_hit = { fm_rowid : int64; fm_bm25 : float }

type fts_match_leaf_kind =
  | Fm_term of string
  | Fm_prefix of string
  | Fm_phrase of string list * bool (* last token is a prefix *)
  | Fm_empty

type fts_match_leaf = {
  fm_id : int;
  fm_columns : int list option;
  fm_anchor : bool;
  fm_kind : fts_match_leaf_kind;
}

type fts_match_expr =
  | Fm_leaf of fts_match_leaf
  | Fm_and of fts_match_expr * fts_match_expr
  | Fm_or of fts_match_expr * fts_match_expr
  | Fm_not of fts_match_expr * fts_match_expr
  | Fm_near of int * fts_match_leaf list

exception Fts_match_error of Duck_db.classified_error

let fts_match_query_classified db name spec ?weights
    ?(column_types = []) query =
  Duck_db.with_lock db (fun () ->
  let error fmt =
    Printf.ksprintf
      (fun message ->
        raise
          (Fts_match_error
             (Duck_db.classified Duck_db.Other_error
                message)))
      fmt
  in
  try
    let n_columns = List.length spec.wf_columns in
    let weights =
      match weights with
      | None -> Array.make n_columns 1.0
      | Some ws ->
          if List.length ws <> n_columns then
            error
              "fts5: bm25 weights for %s: %d weights for \
               %d columns"
              name (List.length ws) n_columns;
          Array.of_list ws
    in
    (* ---- documents, mirroring emit_fts_table ---- *)
    let rows_of tname =
      match Duck_db.select_all_classified db tname with
      | Ok rows -> rows
      | Error e -> raise (Fts_match_error e)
    in
    let tokenize_value unindexed value =
      if unindexed then []
      else if spec.wf_pretokenized then
        match value with
        | WNull -> []
        | WInt i -> [ Int64.to_string i ]
        | WFloat f -> [ sqlite_float_text f ]
        | WText s | WBlob s ->
            List.filter
              (fun token -> token <> "")
              (String.split_on_char ' ' s)
      else
        match value with
        | WNull -> []
        | WInt i -> fts_tokenize spec (Int64.to_string i)
        | WFloat f -> fts_tokenize spec (sqlite_float_text f)
        | WText s | WBlob s -> fts_tokenize spec s
    in
    let docs =
      match spec.wf_content with
      | Wfts_contentful | Wfts_contentless _ ->
          List.mapi
            (fun i cells ->
              if List.length cells <> n_columns then
                error
                  "fts5: duck table %s row %d has %d cells \
                   for %d spec columns"
                  name (i + 1) (List.length cells) n_columns;
              ( Int64.of_int (i + 1),
                List.map2
                  (fun (_, unindexed) cell ->
                    tokenize_value unindexed
                      (value_of_cell (ref 0) cell))
                  spec.wf_columns cells,
                None ))
            (rows_of name)
      | Wfts_external (content_table, rowid_column) ->
          let content_columns =
            match Duck_db.table_columns db content_table with
            | Some columns -> columns
            | None -> error "no such table: %s" content_table
          in
          let col_index cname =
            let rec go i = function
              | [] ->
                  error
                    "fts5: column %s not in content table %s"
                    cname content_table
              | c :: _
                when lowercase c = lowercase cname ->
                  i
              | _ :: rest -> go (i + 1) rest
            in
            go 0 content_columns
          in
          (* declared types of the content table, for
             the affinity mirror (phase 79); lookup is
             case-insensitive on table and column, as
             the FTS declaration may spell them in a
             different case than the content table *)
          let decls =
            Option.value
              (assoc_ci content_table column_types)
              ~default:[]
          in
          let docs =
            List.mapi
              (fun i cells ->
                let rowid, key =
                  match rowid_column with
                  | None ->
                      let rowid = Int64.of_int (i + 1) in
                      (rowid, Some (WInt rowid, Aff_blob))
                  | Some cname ->
                      (* affinity first, then the
                         rebuild coercion (phase 80);
                         the stored value and affinity
                         also key the bm25 content
                         lookup (phase 135) *)
                      let affinity =
                        affinity_of_decl
                          (assoc_ci cname decls)
                      in
                      let stored, _converted =
                        apply_affinity affinity
                          (value_of_cell (ref 0)
                             (List.nth cells
                                (col_index cname)))
                      in
                      ( fts_rowid_of_write_value stored,
                        Some (stored, affinity) )
                in
                ( rowid,
                  List.map
                    (fun (cname, unindexed) ->
                      let cell =
                        List.nth cells (col_index cname)
                      in
                      (* tokenize the stored value, as
                         sqlite's rebuild and the export
                         writer do: column affinity
                         first *)
                      let stored, _converted =
                        apply_affinity
                          (affinity_of_decl
                             (assoc_ci cname decls))
                          (value_of_cell (ref 0) cell)
                      in
                      tokenize_value unindexed stored)
                    spec.wf_columns,
                  key ))
              (rows_of content_table)
          in
          (* stable: documents sharing a coerced rowid
             keep content scan order, which decides
             per-term last-wins (phase 135) *)
          List.sort
            (fun (a, _, _) (b, _, _) ->
              Int64.compare a b)
            docs
    in
    (* ---- query parsing ---- *)
    let n = String.length query in
    let pos = ref 0 in
    let leaf_count = ref 0 in
    let peek () = if !pos < n then Some query.[!pos] else None in
    let skip_ws () =
      while
        !pos < n
        && (query.[!pos] = ' ' || query.[!pos] = '\t'
           || query.[!pos] = '\n' || query.[!pos] = '\r')
      do
        incr pos
      done
    in
    let is_term_char c =
      (c >= 'a' && c <= 'z')
      || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9')
      || c = '_' || Char.code c >= 128
    in
    let read_word () =
      let start = !pos in
      while !pos < n && is_term_char query.[!pos] do
        incr pos
      done;
      String.sub query start (!pos - start)
    in
    let peek_word () =
      skip_ws ();
      if !pos < n && is_term_char query.[!pos] then
        let j = ref !pos in
        while !j < n && is_term_char query.[!j] do
          incr j
        done;
        Some (String.sub query !pos (!j - !pos))
      else None
    in
    let peek_after_ws from =
      let j = ref from in
      while
        !j < n
        && (query.[!j] = ' ' || query.[!j] = '\t'
           || query.[!j] = '\n' || query.[!j] = '\r')
      do
        incr j
      done;
      if !j < n then Some query.[!j] else None
    in
    let check_detail_phrase () =
      if spec.wf_detail <> Wfts_detail_full then
        error "fts5: phrase queries are not supported \
               (detail!=full)"
    in
    let make_leaf columns anchor text prefix =
      incr leaf_count;
      if !leaf_count > 128 then
        error "fts5: too many terms in MATCH query (limit 128)";
      let kind =
        match fts_tokenize spec text with
        | [] -> Fm_empty
        | [ token ] ->
            if prefix then Fm_prefix token else Fm_term token
        | tokens ->
            check_detail_phrase ();
            Fm_phrase (tokens, prefix)
      in
      if anchor then check_detail_phrase ();
      { fm_id = !leaf_count; fm_columns = columns;
        fm_anchor = anchor; fm_kind = kind }
    in
    let read_prefix () =
      match peek () with
      | Some '*' ->
          incr pos;
          (match peek () with
           | Some c when is_term_char c ->
               error "fts5: syntax error near \"*\""
           | _ -> ());
          true
      | _ -> false
    in
    let leaf_of_bare columns anchor word =
      if word = "AND" || word = "OR" then
        error "fts5: syntax error near \"%s\"" word
      else if word = "NOT" then
        error "fts5: syntax error near \"NOT\""
      else if
        lowercase word = "near"
        && peek_after_ws !pos = Some '('
      then error "fts5: syntax error near \"NEAR\""
      else make_leaf columns anchor word (read_prefix ())
    in
    let parse_phrase columns anchor =
      incr pos;
      let buf = Buffer.create 32 in
      let rec scan () =
        if !pos >= n then
          error "fts5: unterminated string in MATCH query"
        else if query.[!pos] = '"' then
          (* [""] inside a phrase is an escaped quote when
             more phrase text follows *)
          if
            !pos + 2 < n
            && query.[!pos + 1] = '"'
            && not
                 (List.mem query.[!pos + 2]
                    [ ' '; '\t'; '\n'; '\r'; ')'; ','; ':' ])
          then begin
            Buffer.add_char buf '"';
            pos := !pos + 2;
            scan ()
          end
          else incr pos
        else begin
          Buffer.add_char buf query.[!pos];
          incr pos;
          scan ()
        end
      in
      scan ();
      make_leaf columns anchor (Buffer.contents buf)
        (read_prefix ())
    in
    let check_column word =
      if spec.wf_detail = Wfts_detail_none then
        error "fts5: column queries are not supported \
               (detail=none)";
      let rec go i = function
        | [] -> error "no such column: %s" word
        | (cname, _) :: _
          when lowercase cname = lowercase word ->
            i
        | _ :: rest -> go (i + 1) rest
      in
      go 0 spec.wf_columns
    in
    let intersect columns cols =
      match columns with
      | None -> Some cols
      | Some enclosing ->
          Some (List.filter (fun c -> List.mem c cols) enclosing)
    in
    let rec parse_anchor columns =
      incr pos;
      skip_ws ();
      match peek () with
      | Some '"' -> Fm_leaf (parse_phrase columns true)
      | Some c when is_term_char c ->
          Fm_leaf (leaf_of_bare columns true (read_word ()))
      | _ -> error "fts5: syntax error near \"^\""
    and parse_near columns =
      if spec.wf_detail <> Wfts_detail_full then
        error "fts5: NEAR queries are not supported \
               (detail!=full)";
      skip_ws ();
      incr pos;
      let operands = ref [] in
      let distance = ref 10 in
      let continue = ref true in
      while !continue do
        skip_ws ();
        match peek () with
        | Some ')' ->
            if !operands = [] then
              error "fts5: syntax error near \")\"";
            incr pos;
            continue := false
        | Some ',' ->
            if !operands = [] then
              error "fts5: syntax error near \",\"";
            incr pos;
            skip_ws ();
            let start = !pos in
            while
              !pos < n
              && query.[!pos] >= '0' && query.[!pos] <= '9'
            do
              incr pos
            done;
            if !pos = start then
              error "fts5: syntax error in NEAR distance";
            let digits = String.sub query start (!pos - start) in
            if String.length digits > 7 then
              error "fts5: NEAR distance over 1000000";
            distance := int_of_string digits;
            if !distance > 1000000 then
              error "fts5: NEAR distance over 1000000";
            skip_ws ();
            (match peek () with
             | Some ')' -> incr pos
             | _ -> error "fts5: syntax error in NEAR group");
            continue := false
        | Some '"' ->
            operands := parse_phrase columns false :: !operands
        | Some '^' ->
            error "fts5: syntax error near \"^\" in NEAR group"
        | Some c when is_term_char c ->
            let word = read_word () in
            if List.mem word [ "AND"; "OR"; "NOT" ] then
              error "fts5: syntax error near \"%s\"" word
            else if
              word = "NEAR" && peek_after_ws !pos = Some '('
            then error "fts5: syntax error near \"NEAR\""
            else if peek_after_ws !pos = Some ':' then
              error "fts5: syntax error near \":\" in NEAR group"
            else
              operands :=
                leaf_of_bare columns false word :: !operands
        | _ -> error "fts5: syntax error in NEAR group"
      done;
      let operands =
        List.filter
          (fun leaf -> leaf.fm_kind <> Fm_empty)
          (List.rev !operands)
      in
      if List.length operands > 16 then
        error "fts5: NEAR group over 16 terms";
      Fm_near (!distance, operands)
    and parse_column_body columns depth =
      skip_ws ();
      match peek () with
      | Some '"' -> Fm_leaf (parse_phrase columns false)
      | Some '^' -> parse_anchor columns
      | Some '(' ->
          incr pos;
          let expr = parse_or columns (depth + 1) in
          skip_ws ();
          (match peek () with
           | Some ')' -> incr pos
           | _ -> error "fts5: syntax error, unbalanced \
                         parentheses");
          expr
      | Some '{' -> parse_column_set columns depth
      | Some c when is_term_char c ->
          let word = read_word () in
          let after_word = !pos in
          skip_ws ();
          if peek () = Some ':' then begin
            let column = check_column word in
            incr pos;
            parse_column_body
              (intersect columns [ column ]) depth
          end
          else if word = "NEAR" && peek () = Some '(' then
            parse_near columns
          else begin
            pos := after_word;
            Fm_leaf (leaf_of_bare columns false word)
          end
      | _ ->
          error "fts5: syntax error after column filter"
    and parse_column_set columns depth =
      if spec.wf_detail = Wfts_detail_none then
        error "fts5: column queries are not supported \
               (detail=none)";
      incr pos;
      let cols = ref [] in
      let continue = ref true in
      while !continue do
        skip_ws ();
        match peek () with
        | Some '}' ->
            if !cols = [] then
              error "fts5: syntax error near \"}\"";
            incr pos;
            continue := false
        | Some c when is_term_char c ->
            let column = check_column (read_word ()) in
            if not (List.mem column !cols) then
              cols := !cols @ [ column ]
        | _ -> error "fts5: syntax error in column set"
      done;
      skip_ws ();
      (match peek () with
       | Some ':' -> incr pos
       | _ -> error "fts5: syntax error, column set must \
                     be followed by \":\"");
      parse_column_body (intersect columns !cols) depth
    and parse_or columns depth =
      let left = ref (parse_and columns depth) in
      while peek_word () = Some "OR" do
        skip_ws ();
        pos := !pos + 2;
        left := Fm_or (!left, parse_and columns depth)
      done;
      !left
    and parse_and columns depth =
      let left = ref (parse_not columns depth) in
      let continue = ref true in
      while !continue do
        match peek_word () with
        | Some "AND" ->
            skip_ws ();
            pos := !pos + 3;
            left := Fm_and (!left, parse_not columns depth)
        | Some "OR" -> continue := false
        | _ -> (
            skip_ws ();
            match peek () with
            | Some c
              when is_term_char c || c = '"' || c = '('
                   || c = '{' || c = '^' ->
                left :=
                  Fm_and (!left, parse_not columns depth)
            | _ -> continue := false)
      done;
      !left
    and parse_not columns depth =
      let left = ref (parse_primary columns depth) in
      while peek_word () = Some "NOT" do
        skip_ws ();
        pos := !pos + 3;
        left := Fm_not (!left, parse_primary columns depth)
      done;
      !left
    and parse_primary columns depth =
      if depth > 32 then
        error "fts5: parentheses nested too deeply";
      skip_ws ();
      match peek () with
      | Some '(' ->
          incr pos;
          let expr = parse_or columns (depth + 1) in
          skip_ws ();
          (match peek () with
           | Some ')' -> incr pos
           | _ -> error "fts5: syntax error, unbalanced \
                         parentheses");
          expr
      | Some '"' -> Fm_leaf (parse_phrase columns false)
      | Some '{' -> parse_column_set columns depth
      | Some '^' -> parse_anchor columns
      | Some c when is_term_char c ->
          let word = read_word () in
          let after_word = !pos in
          skip_ws ();
          if peek () = Some ':' then begin
            let column = check_column word in
            incr pos;
            parse_column_body
              (intersect columns [ column ]) depth
          end
          else if word = "NEAR" && peek () = Some '(' then
            parse_near columns
          else begin
            pos := after_word;
            Fm_leaf (leaf_of_bare columns false word)
          end
      | Some c -> error "fts5: syntax error near \"%c\"" c
      | None -> error "fts5: syntax error, empty MATCH query"
    in
    let expr = parse_or None 0 in
    skip_ws ();
    if !pos < n then
      error "fts5: syntax error near \"%c\"" query.[!pos];
    (* ---- scoring ---- *)
    let columns_len columns =
      List.fold_left
        (fun acc tokens -> acc + List.length tokens)
        0 columns
    in
    let doc_len (_, columns, _) = columns_len columns in
    (* averages count every document, duplicates
       included (phase 135) *)
    let total_docs, avg_len =
      match spec.wf_averages with
      | Some blob when blob <> "" -> (
          try
            let n_docs, p = varint blob 0 in
            let rec totals i p acc =
              if i = n_columns then (acc, p)
              else
                let total, p = varint blob p in
                totals (i + 1) p (Int64.add acc total)
            in
            let total_tokens, _ = totals 0 p 0L in
            if n_docs <= 0L then
              error "fts5: bad averages blob for %s" name;
            ( Int64.to_float n_docs,
              Int64.to_float total_tokens
              /. Int64.to_float n_docs )
          with Bad _ ->
            error "fts5: bad averages blob for %s" name)
      | _ ->
          let total = List.length docs in
          ( float_of_int total,
            if total = 0 then 0.0
            else
              float_of_int
                (List.fold_left
                   (fun acc doc -> acc + doc_len doc)
                   0 docs)
              /. float_of_int total )
    in
    let avg_len = if avg_len <= 0.0 then 1.0 else avg_len in
    let is_prefix prefix token =
      String.length token >= String.length prefix
      && String.sub token 0 (String.length prefix) = prefix
    in
    let char_len token =
      let n = String.length token in
      let rec go i count =
        if i >= n then count
        else
          let _, len = fts_utf8_decode token i in
          go (i + len) (count + 1)
      in
      go 0 0
    in
    let token_prefix token chars =
      let n = String.length token in
      let rec go i count =
        if count = chars then Some (String.sub token 0 i)
        else if i >= n then None
        else
          let _, len = fts_utf8_decode token i in
          go (i + len) (count + 1)
      in
      go 0 0
    in
    (* Merged pseudo-documents (phase 135): documents
       sharing a rowid (external duplicates; every
       other shape is unique) merge per term -- the
       last document containing a term wins its
       (column, position) list whole, likewise per
       configured prefix-index term.  The tuple is
       (rowid, term positions, prefix positions,
       content-lookup columns, _docsize length of
       the last document).  The lookup columns are
       the first document whose stored content_rowid
       equals the rowid under the column affinity
       (TEXT affinity compares against the decimal
       text, numeric/blob against the integer), or
       the document itself for contentful/contentless
       and the default content rowid. *)
    let merged_docs =
      let rec groups acc = function
        | [] -> List.rev acc
        | ((rowid, _, _) :: _) as docs ->
            let rec collect acc = function
              | ((r, _, _) as doc) :: rest when r = rowid ->
                  collect (doc :: acc) rest
              | rest -> (List.rev acc, rest)
            in
            let group, rest = collect [] docs in
            groups (group :: acc) rest
      in
      List.map
        (fun group ->
          let rowid = match group with
            | (r, _, _) :: _ -> r
            | [] -> assert false
          in
          let terms = Hashtbl.create 64 in
          let prefixes = Hashtbl.create 16 in
          List.iter
            (fun (_, columns, _) ->
              let doc_terms = Hashtbl.create 64 in
              let doc_prefixes = Hashtbl.create 16 in
              let add table key value =
                let existing =
                  Option.value (Hashtbl.find_opt table key)
                    ~default:[]
                in
                Hashtbl.replace table key (value :: existing)
              in
              List.iteri
                (fun col tokens ->
                  List.iteri
                    (fun pos token ->
                      add doc_terms token (col, pos);
                      List.iter
                        (fun len ->
                          match token_prefix token len with
                          | Some prefix ->
                              add doc_prefixes (len, prefix)
                                (col, pos)
                          | None -> ())
                        spec.wf_prefix)
                    tokens)
                columns;
              Hashtbl.iter
                (fun key positions ->
                  Hashtbl.replace terms key
                    (List.rev positions))
                doc_terms;
              Hashtbl.iter
                (fun key positions ->
                  Hashtbl.replace prefixes key
                    (List.rev positions))
                doc_prefixes)
            group;
          let lookup =
            List.find_map
              (fun (_, columns, key) ->
                match key with
                | None -> Some columns
                | Some (stored, affinity) ->
                    let target =
                      match affinity with
                      | Aff_text ->
                          WText (Int64.to_string rowid)
                      | Aff_integer | Aff_real
                      | Aff_numeric | Aff_blob ->
                          WInt rowid
                    in
                    if compare_write_value stored target = 0
                    then Some columns
                    else None)
              group
          in
          let last_len =
            match List.rev group with
            | last :: _ -> doc_len last
            | [] -> 0
          in
          (rowid, terms, prefixes, lookup, last_len))
        (groups [] docs)
    in
    (* occurrence intervals of one leaf in one column
       of a merged document, index positions *)
    let leaf_intervals leaf col (_, terms, prefixes, _, _) =
      let col_ok =
        match leaf.fm_columns with
        | None -> true
        | Some cols -> List.mem col cols
      in
      if not col_ok then []
      else
        let in_col positions =
          List.filter_map
            (fun (c, pos) ->
              if c = col then Some pos else None)
            positions
        in
        let term_positions term =
          match Hashtbl.find_opt terms term with
          | Some positions -> in_col positions
          | None -> []
        in
        let prefix_positions prefix =
          let qlen = char_len prefix in
          let applicable =
            List.filter (fun len -> len >= qlen)
              spec.wf_prefix
            |> List.sort compare
            |> (function [] -> None | len :: _ -> Some len)
          in
          let all =
            match applicable with
            | Some len ->
                Hashtbl.fold
                  (fun (l, p) positions acc ->
                    if l = len && is_prefix prefix p then
                      positions @ acc
                    else acc)
                  prefixes []
            | None ->
                Hashtbl.fold
                  (fun term positions acc ->
                    if is_prefix prefix term then
                      positions @ acc
                    else acc)
                  terms []
          in
          List.sort_uniq compare (in_col all)
        in
        let intervals =
          match leaf.fm_kind with
          | Fm_empty -> []
          | Fm_term term ->
              List.map (fun pos -> (pos, pos))
                (term_positions term)
          | Fm_prefix prefix ->
              List.map (fun pos -> (pos, pos))
                (prefix_positions prefix)
          | Fm_phrase (phrase, last_prefix) ->
              let plen = List.length phrase in
              let sets =
                List.mapi
                  (fun j token ->
                    if j = plen - 1 && last_prefix then
                      prefix_positions token
                    else term_positions token)
                  phrase
              in
              (match sets with
               | [] -> []
               | first :: _ ->
                   List.filter_map
                     (fun start ->
                       let rec matches j = function
                         | [] -> true
                         | set :: rest ->
                             List.mem (start + j) set
                             && matches (j + 1) rest
                       in
                       if matches 0 sets then
                         Some (start, start + plen - 1)
                       else None)
                     first)
        in
        if leaf.fm_anchor then
          List.filter (fun (start, _) -> start = 0) intervals
        else intervals
    in
    (* occurrence intervals in one column of plain
       token lists: the content-lookup document,
       whose tf sqlite counts for detail=column/none *)
    let leaf_intervals_tokens leaf col tokens =
      let col_ok =
        match leaf.fm_columns with
        | None -> true
        | Some cols -> List.mem col cols
      in
      if not col_ok then []
      else
        let intervals =
          match leaf.fm_kind with
          | Fm_empty -> []
          | Fm_term term ->
              List.filter_map
                (fun (i, token) ->
                  if token = term then Some (i, i) else None)
                (List.mapi (fun i token -> (i, token)) tokens)
          | Fm_prefix prefix ->
              List.filter_map
                (fun (i, token) ->
                  if is_prefix prefix token then Some (i, i)
                  else None)
                (List.mapi (fun i token -> (i, token)) tokens)
          | Fm_phrase (phrase, last_prefix) ->
              let tokens = Array.of_list tokens in
              let phrase = Array.of_list phrase in
              let plen = Array.length phrase in
              let acc = ref [] in
              for i = 0 to Array.length tokens - plen do
                let rec matches j =
                  j >= plen
                  || ((if j = plen - 1 && last_prefix then
                         is_prefix phrase.(j) tokens.(i + j)
                       else tokens.(i + j) = phrase.(j))
                      && matches (j + 1))
                in
                if matches 0 then
                  acc := (i, i + plen - 1) :: !acc
              done;
              List.rev !acc
        in
        if leaf.fm_anchor then
          List.filter (fun (start, _) -> start = 0) intervals
        else intervals
    in
    let contentless =
      match spec.wf_content with
      | Wfts_contentless _ -> true
      | Wfts_contentful | Wfts_external _ -> false
    in
    (* bm25 reads the content row for detail=column/
       none tf and for columnsize=0 length (external
       and contentful; contentless never) *)
    let needs_content =
      (not contentless)
      && (spec.wf_detail <> Wfts_detail_full
          || not spec.wf_columnsize)
    in
    (* (index count, weighted tf) of a leaf in a
       merged document: matching and df are index
       truth, tf is content truth when sqlite reads
       the content row for it *)
    let leaf_tf leaf ((_, _, _, lookup, _) as merged) =
      let count, tfw =
        List.fold_left
          (fun (count, tfw) col ->
            let here =
              List.length (leaf_intervals leaf col merged)
            in
            ( count + here,
              tfw +. weights.(col) *. float_of_int here ))
          (0, 0.0)
          (List.init n_columns (fun col -> col))
      in
      if contentless || spec.wf_detail = Wfts_detail_full
      then (count, tfw)
      else
        (match lookup with
         | None -> (count, 0.0)
         | Some columns ->
             let tfw =
               List.fold_left
                 (fun tfw (col, tokens) ->
                   let here =
                     List.length
                       (leaf_intervals_tokens leaf col tokens)
                   in
                   tfw
                   +. weights.(col) *. float_of_int here)
                 0.0
                 (List.mapi
                    (fun col tokens -> (col, tokens))
                    columns)
             in
             (count, tfw))
    in
    let leaves =
      let rec go acc = function
        | Fm_leaf leaf -> leaf :: acc
        | Fm_and (a, b) | Fm_or (a, b) | Fm_not (a, b) ->
            go (go acc a) b
        | Fm_near (_, operands) ->
            List.fold_left (fun acc leaf -> leaf :: acc) acc
              operands
      in
      List.rev (go [] expr)
    in
    let leaf_idf =
      List.map
        (fun leaf ->
          let df =
            List.fold_left
              (fun acc doc ->
                if fst (leaf_tf leaf doc) > 0 then acc + 1
                else acc)
              0 merged_docs
          in
          let df = float_of_int df in
          ( leaf.fm_id,
            max 1e-6
              (log
                 ((total_docs -. df +. 0.5) /. (df +. 0.5))) ))
        leaves
    in
    let contribution (_, _, _, lookup, last_len) leaf tfw =
      if tfw = 0.0 then 0.0
      else if contentless
              && spec.wf_detail <> Wfts_detail_full
      then 0.0
      else
        let len =
          if contentless && not spec.wf_columnsize then
            -List.length
               (List.filter
                  (fun (_, unindexed) -> not unindexed)
                  spec.wf_columns)
          else if not spec.wf_columnsize then
            (* length of the content-lookup row; a
               missing row errors at the hit below *)
            (* no floor at 1: a duplicate pair whose
               last (or lookup) document is empty
               scores with length 0, as sqlite does *)
            (match lookup with
             | Some columns -> columns_len columns
             | None -> last_len)
          else last_len
        in
        List.assoc leaf.fm_id leaf_idf *. tfw *. 2.2
        /. (tfw
           +. 1.2
              *. (0.25
                 +. 0.75 *. float_of_int len /. avg_len))
    in
    (* NEAR participation, as session_search phase 61:
       an occurrence participates when some selection of
       one interval per operand (same column) has
       max start - min end - 1 <= distance *)
    let near_participation distance operand_intervals =
      let operands = Array.of_list operand_intervals in
      let starts =
        Array.map
          (fun intervals ->
            Array.of_list (List.map fst intervals))
          operands
      in
      let lengths =
        Array.map
          (function
            | (start, end_) :: _ -> end_ - start + 1
            | [] -> 1)
          operands
      in
      let participating =
        Array.map
          (fun intervals ->
            Array.make (List.length intervals) false)
          operands
      in
      let lower_bound arr value =
        let lo = ref 0 and hi = ref (Array.length arr) in
        while !lo < !hi do
          let mid = (!lo + !hi) / 2 in
          if arr.(mid) < value then lo := mid + 1
          else hi := mid
        done;
        !lo
      in
      let matched = ref false in
      Array.iter
        (fun intervals ->
          List.iter
            (fun (_, a_end) ->
              let right = a_end + 1 + distance in
              let ranges =
                Array.mapi
                  (fun j _ ->
                    let lo =
                      lower_bound starts.(j)
                        (a_end - lengths.(j) + 1)
                    in
                    let hi = lower_bound starts.(j) (right + 1) in
                    (lo, hi))
                  operands
              in
              if Array.for_all (fun (lo, hi) -> hi > lo) ranges
              then begin
                matched := true;
                Array.iteri
                  (fun j (lo, hi) ->
                    for i = lo to hi - 1 do
                      participating.(j).(i) <- true
                    done)
                  ranges
              end)
            intervals)
        operands;
      ( !matched,
        Array.to_list
          (Array.map
             (fun flags ->
               Array.fold_left
                 (fun acc flag -> if flag then acc + 1 else acc)
                 0 flags)
             participating) )
    in
    let rec eval doc = function
      | Fm_leaf leaf ->
          let count, tfw = leaf_tf leaf doc in
          (count > 0, contribution doc leaf tfw)
      | Fm_and (a, b) ->
          let matched_a, score_a = eval doc a in
          let matched_b, score_b = eval doc b in
          ( matched_a && matched_b,
            if matched_a && matched_b then score_a +. score_b
            else 0.0 )
      | Fm_or (a, b) ->
          let matched_a, score_a = eval doc a in
          let matched_b, score_b = eval doc b in
          (matched_a || matched_b, score_a +. score_b)
      | Fm_not (a, b) ->
          let matched_a, score_a = eval doc a in
          let matched_b, _ = eval doc b in
          ( matched_a && not matched_b,
            if matched_a && not matched_b then score_a else 0.0 )
      | Fm_near (_, []) -> (false, 0.0)
      | Fm_near (distance, operands) ->
          let matched = ref false in
          let tfws = Array.make (List.length operands) 0.0 in
          List.iter
            (fun col ->
              let col_matched, counts =
                near_participation distance
                  (List.map
                     (fun leaf ->
                       leaf_intervals leaf col doc)
                     operands)
              in
              if col_matched then matched := true;
              List.iteri
                (fun j count ->
                  tfws.(j) <-
                    tfws.(j)
                    +. weights.(col) *. float_of_int count)
                counts)
            (List.init n_columns (fun col -> col));
          ( !matched,
            if not !matched then 0.0
            else
              List.fold_left
                (fun acc (j, leaf) ->
                  acc +. contribution doc leaf tfws.(j))
                0.0
                (List.mapi (fun j leaf -> (j, leaf)) operands) )
    in
    let hits =
      List.filter_map
        (fun ((rowid, _, _, lookup, _) as doc) ->
          let matched, score = eval doc expr in
          if matched then begin
            (* bm25() on a hit whose content row does
               not look up is sqlite's malformed error
               (phase 135) *)
            if needs_content && lookup = None then
              error "database disk image is malformed";
            Some { fm_rowid = rowid; fm_bm25 = -.score }
          end
          else None)
        merged_docs
    in
    Ok
      (List.sort
         (fun a b ->
           match compare a.fm_bm25 b.fm_bm25 with
           | 0 -> Int64.compare a.fm_rowid b.fm_rowid
           | order -> order)
         hits)
  with
  | Fts_match_error e -> Error e
  | Bad e -> Error e)

let fts_match_query db name spec ?weights
    ?(column_types = []) query =
  Result.map_error Duck_db.classified_error_to_string
    (fts_match_query_classified db name spec ?weights
       ~column_types query)

(* character-length prefix of a token, [None] when the
   token has fewer characters than the prefix length *)
let fts_token_prefix token chars =
  let n = String.length token in
  let i = ref 0 in
  let count = ref 0 in
  while !i < n && !count < chars do
    let _, len = fts_utf8_decode token !i in
    i := !i + len;
    incr count
  done;
  if !count < chars then None
  else Some (String.sub token 0 !i)

(* One document for the segment builder: rowid and
   per-column token lists (UNINDEXED columns and NULL
   values give []). *)
type fts_doc = int64 * string list list

(* Encode one term's doclist as per-document
   entries: (rowid, tail) where tail is the
   position-list part after the rowid delta varint
   (empty for detail=none).  Keeping entries apart
   lets the leaf packer split a large doclist
   across leaves: the first entry of a fresh chunk
   carries its absolute rowid, later entries carry
   deltas.  [postings] is (rowid, document index,
   column, position) in rowid/document/column/
   position order.  Documents sharing a rowid
   (external duplicates, phase 135) keep only the
   last document's postings for this term, as
   sqlite's segment merge does. *)
let fts_doclist_entries detail postings =
  let rec group_docs acc = function
    | [] -> List.rev acc
    | (rowid, _, _, _) :: _ as postings ->
        let rec collect acc = function
          | ((r, _, _, _) as posting) :: rest
            when r = rowid ->
              collect (posting :: acc) rest
          | rest -> (List.rev acc, rest)
        in
        let here, rest = collect [] postings in
        let last_doc =
          match List.rev here with
          | (_, doc, _, _) :: _ -> doc
          | [] -> assert false
        in
        let here =
          List.filter_map
            (fun (_, doc, col, pos) ->
              if doc = last_doc then Some (col, pos)
              else None)
            here
        in
        group_docs ((rowid, here) :: acc) rest
  in
  List.map
    (fun (rowid, col_positions) ->
      let tail =
        match detail with
        | Wfts_detail_none -> ""
        | Wfts_detail_column ->
            let cols =
              List.sort_uniq compare
                (List.map fst col_positions)
            in
            let content = Buffer.create 8 in
            List.iter
              (fun col ->
                Buffer.add_string content
                  (fts_varint_encode
                     (Int64.of_int (col + 2))))
              cols;
            let content = Buffer.contents content in
            fts_varint_encode
              (Int64.of_int (2 * String.length content))
            ^ content
        | Wfts_detail_full ->
            let content = Buffer.create 16 in
            let cur_col = ref 0 in
            let prev_pos = ref 0 in
            List.iter
              (fun (col, pos) ->
                if col <> !cur_col then begin
                  Buffer.add_string content
                    (fts_varint_encode 1L);
                  (* the column varint is the absolute
                     column index, not a delta (phase
                     79: with two columns delta and
                     absolute coincide, so earlier
                     fixtures never exposed this; a
                     term in columns 1 and 8 exported
                     as columns 1 and 7) *)
                  Buffer.add_string content
                    (fts_varint_encode
                       (Int64.of_int col));
                  cur_col := col;
                  prev_pos := 0
                end;
                Buffer.add_string content
                  (fts_varint_encode
                     (Int64.of_int (pos - !prev_pos + 2)));
                prev_pos := pos)
              col_positions;
            let content = Buffer.contents content in
            fts_varint_encode
              (Int64.of_int (2 * String.length content))
            ^ content
      in
      (rowid, tail))
    (group_docs [] postings)

(* A whole doclist in one string, absolute rowid
   first, deltas after. *)
let fts_encode_doclist doc_entries =
  let buf = Buffer.create 64 in
  let prev_rowid = ref 0L in
  List.iter
    (fun (rowid, tail) ->
      Buffer.add_string buf
        (fts_varint_encode (Int64.sub rowid !prev_rowid));
      Buffer.add_string buf tail;
      prev_rowid := rowid)
    doc_entries;
  Buffer.contents buf

(* Build the segment leaves and _idx rows for [docs]
   (sorted by rowid).  Returns (leaf blobs in pgno
   order, (term, pgno) _idx rows, (start leaf,
   interior blob) doclist index pages, phase 134).
   All empty when no document has any token. *)
let fts_build_segment spec docs =
  let postings = Hashtbl.create 1024 in
  let add term_key rowid doc col pos =
    let existing =
      Option.value (Hashtbl.find_opt postings term_key)
        ~default:[]
    in
    Hashtbl.replace postings term_key
      ((rowid, doc, col, pos) :: existing)
  in
  List.iteri
    (fun doc (rowid, columns) ->
      List.iteri
        (fun col tokens ->
          List.iteri
            (fun pos token ->
              add ("0" ^ token) rowid doc col pos;
              List.iteri
                (fun index prefix_len ->
                  match
                    fts_token_prefix token prefix_len
                  with
                  | Some prefix ->
                      add
                        (String.make 1
                           (Char.chr (0x31 + index))
                         ^ prefix)
                        rowid doc col pos
                  | None -> ())
                spec.wf_prefix)
            tokens)
        columns)
    docs;
  if Hashtbl.length postings = 0 then ([], [], [])
  else begin
    let terms =
      Hashtbl.fold (fun term _ acc -> term :: acc) postings []
      |> List.sort String.compare
    in
    let entries =
      List.map
        (fun term ->
          let plist =
            List.rev (Hashtbl.find postings term)
          in
          (term, fts_doclist_entries spec.wf_detail plist))
        terms
    in
    (* Pack entries into leaves; an entry is encoded
       against the previous term in its leaf, the
       first entry of a leaf carries its full term.
       A doclist longer than one leaf body splits
       across leaves (phase 76) the way sqlite splits
       it: leaves fill to [body_capacity] body bytes,
       splitting a document entry at any byte
       boundary; the next leaf starts with the
       completion of that entry, then a fresh doclist
       for the same term (absolute rowid first), and
       term entries resume after it with a truncated
       separator term in _idx.  One huge document
       entry completes across pure-completion leaves
       (restart word 0, footer at leaf end, no _idx
       row).  A split doclist spanning at least five
       leaves with a fresh entry after its start leaf
       also gets a doclist index page (phase 134):
       an interior page keyed by the start leaf
       holding varint 0, the first indexed leaf's
       pgno, then signed varint deltas of each
       indexed leaf's first fresh-doclist rowid (0
       for a pure-completion leaf once indexing has
       started; pure leaves before the first fresh
       leaf are skipped and the pgno points past
       them), and the start leaf's _idx pgno goes
       odd.  Sqlite writes the same page for a
       five-leaf doclist that ends the segment but
       wants a sixth leaf when another term follows
       (probed 3.45.1); the page is an optional seek
       optimisation -- deleting it and clearing the
       odd bit, or adding one where sqlite wrote
       none, both leave MATCH, integrity-check,
       delete and optimize working (probed), so this
       writer indexes on span alone. *)
    let encode_header prev_term term =
      let buf = Buffer.create (String.length term + 8) in
      (match prev_term with
       | None ->
           Buffer.add_string buf
             (fts_varint_encode
                (Int64.of_int (String.length term)));
           Buffer.add_string buf term
       | Some prev ->
           let limit =
             min (String.length prev) (String.length term)
           in
           let common = ref 0 in
           while
             !common < limit
             && prev.[!common] = term.[!common]
           do
             incr common
           done;
           Buffer.add_string buf
             (fts_varint_encode (Int64.of_int !common));
           Buffer.add_string buf
             (fts_varint_encode
                (Int64.of_int
                   (String.length term - !common)));
           Buffer.add_string buf
             (String.sub term !common
                (String.length term - !common)));
      Buffer.contents buf
    in
    let body_capacity = 4046 in
    let leaves = ref [] in
    let idx_rows = ref [] in
    let interiors = ref [] in
    let body = Buffer.create 4096 in
    let offsets = ref [] in
    let prev_term = ref None in
    (* restart offset of the current leaf's fresh
       doclist region, 0 for a normal or
       pure-completion leaf; the term whose doclist
       continues into this leaf, if any; and this
       leaf's _idx term once an entry lands in it
       (a leaf with no entry gets no _idx row) *)
    let restart = ref 0 in
    let continuation_term = ref None in
    let idx_term = ref None in
    (* shortest prefix of [term] greater than [prev],
       sqlite's separator for a leaf where entries
       resume after a split doclist *)
    let separator prev term =
      let limit =
        min (String.length prev) (String.length term)
      in
      let i = ref 0 in
      while !i < limit && prev.[!i] = term.[!i] do
        incr i
      done;
      String.sub term 0 (!i + 1)
    in
    let note_entry term =
      if !idx_term = None then
        idx_term :=
          Some
            (if !leaves = [] then ""
             else
               match !continuation_term with
               | Some cont -> separator cont term
               | None -> term)
    in
    let flush_leaf () =
      if Buffer.length body > 0 then begin
        let footer = Buffer.create 64 in
        let prev_offset = ref 0 in
        List.iter
          (fun offset ->
            Buffer.add_string footer
              (fts_varint_encode
                 (Int64.of_int (offset - !prev_offset)));
            prev_offset := offset)
          (List.rev !offsets);
        let footer_offset = 4 + Buffer.length body in
        let first_offset =
          match List.rev !offsets with
          | [] -> footer_offset
          | first :: _ -> first
        in
        (* an empty fresh region is a completion-only
           leaf: restart word 0, as sqlite writes it *)
        let restart_word =
          if !restart >= first_offset then 0 else !restart
        in
        let header = Bytes.create 4 in
        Bytes.set header 0
          (Char.chr ((restart_word lsr 8) land 0xff));
        Bytes.set header 1
          (Char.chr (restart_word land 0xff));
        Bytes.set header 2
          (Char.chr ((footer_offset lsr 8) land 0xff));
        Bytes.set header 3
          (Char.chr (footer_offset land 0xff));
        leaves :=
          (Bytes.to_string header
           ^ Buffer.contents body
           ^ Buffer.contents footer)
          :: !leaves;
        (match !idx_term with
         | Some term ->
             idx_rows :=
               (term, 2 * List.length !leaves)
               :: !idx_rows
         | None -> ());
        Buffer.clear body;
        offsets := [];
        prev_term := None;
        restart := 0;
        continuation_term := None;
        idx_term := None
      end
    in
    (* begin a continuation leaf for [term] with the
       completion of the entry split at the previous
       leaf's end (possibly empty, possibly spanning
       pure-completion leaves); the fresh doclist
       region follows it.  Returns the pure-completion
       leaf numbers flushed on the way and the leaf
       number the fresh region starts in (phase 134
       doclist index tracking) *)
    let start_continuation term completion =
      let len = String.length completion in
      let pure = ref [] in
      let rec go off =
        continuation_term := Some term;
        let chunk = min body_capacity (len - off) in
        Buffer.add_substring body completion off chunk;
        if off + chunk < len then begin
          restart := 0;
          flush_leaf ();
          pure := List.length !leaves :: !pure;
          go (off + chunk)
        end
        else restart := 4 + chunk
      in
      go 0;
      (List.rev !pure, List.length !leaves + 1)
    in
    let write_entry term doc_entries =
      let doclist = fts_encode_doclist doc_entries in
      if String.length doclist <= body_capacity then begin
        let header = encode_header !prev_term term in
        if
          Buffer.length body > 0
          && 4 + Buffer.length body
             + String.length header
             + String.length doclist
             + List.length !offsets + 8
             > 4050
        then begin
          flush_leaf ();
          note_entry term;
          offsets := [ 4 ];
          Buffer.add_string body (encode_header None term);
          Buffer.add_string body doclist;
          prev_term := Some term
        end
        else begin
          note_entry term;
          offsets :=
            (4 + Buffer.length body) :: !offsets;
          Buffer.add_string body header;
          Buffer.add_string body doclist;
          prev_term := Some term
        end
      end
      else begin
        (* split doclist: start the entry here unless
           the header alone fills the leaf *)
        let header = encode_header !prev_term term in
        if
          Buffer.length body > 0
          && Buffer.length body + String.length header
             >= body_capacity
        then flush_leaf ();
        note_entry term;
        offsets := (4 + Buffer.length body) :: !offsets;
        Buffer.add_string body
          (encode_header !prev_term term);
        prev_term := Some term;
        (* doclist index tracking (phase 134): the
           leaf this doclist starts in, the indexed
           leaves after it in reverse order as
           (leaf, first fresh rowid) with [None] for
           a pure-completion leaf once indexing has
           started, and the continuation leaf still
           awaiting its first fresh entry *)
        let start_leaf = List.length !leaves + 1 in
        let fresh = ref [] in
        let indexing = ref false in
        let pending_fresh = ref None in
        let note_fresh leaf rowid =
          indexing := true;
          fresh := (leaf, Some rowid) :: !fresh
        in
        let note_pure leaf =
          if !indexing then
            fresh := (leaf, None) :: !fresh
        in
        let prev_rowid = ref 0L in
        let rec write_docs = function
          | [] -> ()
          | (rowid, tail) :: rest ->
              let bytes =
                fts_varint_encode
                  (Int64.sub rowid !prev_rowid)
                ^ tail
              in
              let remaining =
                body_capacity - Buffer.length body
              in
              (* A split may only fall inside the
                 position-list content, never between
                 the rowid delta and its header varint
                 (or inside either): sqlite's reader
                 drops the split document then, probed
                 phase 76 (completion holding the
                 whole tail).  Its own writer keeps
                 delta and header on one leaf. *)
              let min_prefix =
                String.length bytes - String.length tail
                +
                if tail = "" then 0
                else begin
                  let i = ref 0 in
                  while
                    Char.code tail.[!i] land 0x80 <> 0
                  do
                    incr i
                  done;
                  !i + 1
                end
              in
              if String.length bytes <= remaining then begin
                (match !pending_fresh with
                 | Some leaf ->
                     note_fresh leaf rowid;
                     pending_fresh := None
                 | None -> ());
                Buffer.add_string body bytes;
                prev_rowid := rowid;
                write_docs rest
              end
              else if remaining >= min_prefix then begin
                (match !pending_fresh with
                 | Some leaf ->
                     note_fresh leaf rowid;
                     pending_fresh := None
                 | None -> ());
                Buffer.add_substring body bytes 0 remaining;
                let completion =
                  String.sub bytes remaining
                    (String.length bytes - remaining)
                in
                flush_leaf ();
                let pure, final_leaf =
                  start_continuation term completion
                in
                List.iter note_pure pure;
                pending_fresh := Some final_leaf;
                prev_rowid := 0L;
                write_docs rest
              end
              else begin
                (* the fresh region of the pending leaf
                   stays empty: this entry moves whole
                   to the next leaf *)
                (match !pending_fresh with
                 | Some leaf ->
                     note_pure leaf;
                     pending_fresh := None
                 | None -> ());
                flush_leaf ();
                let pure, final_leaf =
                  start_continuation term ""
                in
                List.iter note_pure pure;
                pending_fresh := Some final_leaf;
                prev_rowid := 0L;
                write_docs ((rowid, tail) :: rest)
              end
        in
        write_docs doc_entries;
        (* a trailing completion-only leaf still gets
           its zero entry once indexing has started,
           as sqlite writes for a huge last document *)
        (match !pending_fresh with
         | Some leaf -> note_pure leaf
         | None -> ());
        let end_leaf = List.length !leaves + 1 in
        if
          end_leaf - start_leaf + 1 >= 5
          && !indexing
          && not (List.mem_assoc start_leaf !interiors)
        then begin
          let indexed = List.rev !fresh in
          let buf = Buffer.create 32 in
          Buffer.add_string buf (fts_varint_encode 0L);
          Buffer.add_string buf
            (fts_varint_encode
               (Int64.of_int (fst (List.hd indexed))));
          let prev = ref 0L in
          List.iter
            (fun (_, first_rowid) ->
              match first_rowid with
              | Some rowid ->
                  Buffer.add_string buf
                    (fts_varint_encode
                       (Int64.sub rowid !prev));
                  prev := rowid
              | None ->
                  Buffer.add_string buf
                    (fts_varint_encode 0L))
            indexed;
          interiors :=
            (start_leaf, Buffer.contents buf)
            :: !interiors
        end
      end
    in
    List.iter
      (fun (term, doc_entries) ->
        write_entry term doc_entries)
      entries;
    flush_leaf ();
    let interiors = List.rev !interiors in
    (* the _idx row of an interior page's start leaf
       carries an odd pgno (2 * leaf + 1) *)
    let idx_rows =
      List.map
        (fun (term, pgno) ->
          if List.mem_assoc (pgno / 2) interiors then
            (term, pgno + 1)
          else (term, pgno))
        (List.rev !idx_rows)
    in
    (List.rev !leaves, idx_rows, interiors)
  end

let fts_averages_blob n_columns docs =
  match docs with
  | [] -> ""
  | _ ->
      let totals = Array.make n_columns 0 in
      List.iter
        (fun (_, columns) ->
          List.iteri
            (fun col tokens ->
              totals.(col) <-
                totals.(col) + List.length tokens)
            columns)
        docs;
      let buf = Buffer.create 32 in
      Buffer.add_string buf
        (fts_varint_encode (Int64.of_int (List.length docs)));
      Array.iter
        (fun total ->
          Buffer.add_string buf
            (fts_varint_encode (Int64.of_int total)))
        totals;
      Buffer.contents buf

(* Structure record for one synthesized segment.
   A contentless_delete table's structure carries a
   flag word (ff 00 00 01) after the cookie and a
   longer segment record (segid, pgnoFirst, pgnoLast,
   origin, origin, 0, 0, document count) -- without
   it sqlite removes the _docsize row on DELETE but
   writes no tombstone and MATCH still hits the
   deleted document (phase 67 probe). *)
let fts_structure_blob spec n_leaves n_docs =
  let delete_flag = spec.wf_content = Wfts_contentless true in
  if n_leaves = 0 then
    if delete_flag then
      "\000\000\000\000\255\000\000\001\000\000\000"
    else "\000\000\000\000\000\000\000"
  else begin
    let buf = Buffer.create 32 in
    Buffer.add_string buf "\000\000\000\000";
    if delete_flag then
      Buffer.add_string buf "\255\000\000\001";
    let varint v =
      Buffer.add_string buf
        (fts_varint_encode (Int64.of_int v))
    in
    varint 1;
    (* nLevel *)
    varint 1;
    (* nSegment *)
    varint n_leaves;
    (* nMerge: pages in level 0, as after one insert
       transaction under default automerge *)
    varint 0;
    (* level field *)
    varint 1;
    (* segments in level *)
    varint 1;
    (* segid *)
    varint 1;
    (* pgnoFirst *)
    varint n_leaves;
    (* pgnoLast *)
    if delete_flag then begin
      varint 1;
      (* origin *)
      varint 1;
      varint 0;
      varint 0;
      varint n_docs
    end;
    Buffer.contents buf
  end

let fts_docsize_blob columns =
  let buf = Buffer.create 16 in
  List.iter
    (fun tokens ->
      Buffer.add_string buf
        (fts_varint_encode
           (Int64.of_int (List.length tokens))))
    columns;
  Buffer.contents buf

let fts_quote_literal s =
  "'" ^ String.concat "''" (String.split_on_char '\'' s)
  ^ "'"

(* CREATE VIRTUAL TABLE text for the spec, canonical
   form (not the source declaration's exact text):
   non-default options only, in sqlite's usual order *)
let fts_create_sql name spec =
  let column_defs =
    List.map
      (fun (cname, unindexed) ->
        quote_ident cname
        ^ if unindexed then " UNINDEXED" else "")
      spec.wf_columns
  in
  let options = ref [] in
  (match spec.wf_content with
   | Wfts_external (content_table, rowid_column) ->
       options :=
         ("content=" ^ fts_quote_literal content_table)
         :: !options;
       (match rowid_column with
        | Some cname ->
            options :=
              ("content_rowid=" ^ fts_quote_literal cname)
              :: !options
        | None -> ())
   | Wfts_contentless delete_flag ->
       options := "content=''" :: !options;
       if delete_flag then
         options := "contentless_delete=1" :: !options
   | Wfts_contentful -> ());
  (match (spec.wf_tokenizer, spec.wf_porter) with
   | Wfts_unicode61 1, false -> ()
   | (Wfts_unicode61 _ | Wfts_unicode61_opts _), porter ->
       let opts =
         unicode61_options_of_tokenizer spec.wf_tokenizer
       in
       let args = ref [] in
       if
         opts.u61_remove_diacritics <> 1
         || opts.u61_categories <> None
         || opts.u61_overrides <> []
       then
         args :=
           ("remove_diacritics "
            ^ string_of_int opts.u61_remove_diacritics)
           :: !args;
       (match opts.u61_categories with
        | None -> ()
        | Some entries ->
            args :=
              ("categories '"
               ^ String.concat " " entries
               ^ "'")
              :: !args);
       List.iter
         (fun (is_tokenchars, chars) ->
           args :=
             ((if is_tokenchars then "tokenchars '"
               else "separators '")
              ^ chars ^ "'")
             :: !args)
         opts.u61_overrides;
       options :=
         Printf.sprintf "tokenize=%s"
           (fts_quote_literal
              ((if porter then "porter " else "")
               ^ "unicode61"
               ^ String.concat ""
                   (List.map
                      (fun arg -> " " ^ arg)
                      (List.rev !args))))
         :: !options
   | Wfts_ascii, porter ->
       options :=
         Printf.sprintf "tokenize=%s"
           (fts_quote_literal
              ((if porter then "porter " else "") ^ "ascii"))
         :: !options
   | Wfts_trigram (case_sensitive, rd), porter ->
       options :=
         Printf.sprintf "tokenize=%s"
           (fts_quote_literal
              ((if porter then "porter " else "")
               ^ "trigram"
               ^ (if case_sensitive then
                    " case_sensitive 1"
                  else "")
               ^
               if rd > 0 then
                 " remove_diacritics "
                 ^ string_of_int rd
               else ""))
         :: !options);
  if spec.wf_prefix <> [] then
    options :=
      Printf.sprintf "prefix=%s"
        (fts_quote_literal
           (String.concat " "
              (List.map string_of_int spec.wf_prefix)))
      :: !options;
  (match spec.wf_detail with
   | Wfts_detail_full -> ()
   | Wfts_detail_column ->
       options := "detail=column" :: !options
   | Wfts_detail_none ->
       options := "detail=none" :: !options);
  if not spec.wf_columnsize then
    options := "columnsize=0" :: !options;
  Printf.sprintf "CREATE VIRTUAL TABLE %s USING fts5(%s)"
    (quote_ident name)
    (String.concat ", "
       (column_defs @ List.rev !options))

(* Emit one FTS5 virtual table and its shadows.
   [docs] is sorted by rowid; [content_rows] is
   [Some rows] for a contentful table (stored values
   per document, parallel to [docs]) and [None] for
   external content.  [add_schema_row] and [ps] are
   the writer's.  Returns the shadow table count. *)
let fts_emit ps add_schema_row name spec docs content_rows =
  let n_columns = List.length spec.wf_columns in
  let leaves, idx_rows, interiors =
    fts_build_segment spec docs
  in
  (* Doclists split across leaves (phase 76), so a
     leaf past the header's 16-bit restart/footer
     offsets can now only come from a single term
     name too long for one leaf (sqlite truncates
     tokens far below this; this writer does not).
     Refuse by name instead of writing a file sqlite
     would call malformed (phase 75 sample: a
     120228-byte leaf). *)
  List.iter
    (fun leaf ->
      if String.length leaf > 65535 then
        bad
          (Printf.sprintf
             "sqlite export fts5 table %s: a term \
              name needs a %d-byte segment leaf, \
              over the 65535-byte leaf bound"
             name (String.length leaf)))
    leaves;
  add_schema_row "table" name name 0
    (Some (fts_create_sql name spec));
  let shadow suffix sql payloads build =
    let rootpage = build ps payloads in
    add_schema_row "table" (name ^ suffix) (name ^ suffix)
      rootpage (Some sql)
  in
  let shadow_name suffix =
    fts_quote_literal (name ^ suffix)
  in
  (* _data *)
  let data_rows =
    (1L, record_of_values
           [ WNull;
             WBlob
               (Option.value spec.wf_averages
                  ~default:
                    (fts_averages_blob n_columns docs)) ])
    :: (10L, record_of_values
               [ WNull;
                 WBlob
                   (fts_structure_blob spec
                      (List.length leaves)
                      (List.length docs)) ])
    :: List.mapi
         (fun i leaf ->
           ( Int64.add
               (Int64.shift_left 1L 37)
               (Int64.of_int (i + 1)),
             record_of_values [ WNull; WBlob leaf ] ))
         leaves
    (* doclist index interior pages (phase 134) at
       id (segid lsl 37) lor (1 lsl 36) lor start
       leaf; the importer ignores bit-36 pages *)
    @ List.map
        (fun (leaf, blob) ->
          ( Int64.add
              (Int64.shift_left 1L 37)
              (Int64.add 0x1000000000L
                 (Int64.of_int leaf)),
            record_of_values [ WNull; WBlob blob ] ))
        interiors
  in
  shadow "_data"
    (Printf.sprintf
       "CREATE TABLE %s(id INTEGER PRIMARY KEY, block BLOB)"
       (shadow_name "_data"))
    data_rows
    (fun ps rows -> build_btree ps ~root:None rows);
  (* _idx: WITHOUT ROWID, key (segid, term, pgno),
     record is the key alone, term stored as blob *)
  shadow "_idx"
    (Printf.sprintf
       "CREATE TABLE %s(segid, term, pgno, PRIMARY KEY(segid, term)) WITHOUT ROWID"
       (shadow_name "_idx"))
    (List.map
       (fun (term, pgno) ->
         record_of_values
           [ WInt 1L; WBlob term;
             WInt (Int64.of_int pgno) ])
       idx_rows)
    build_index_btree;
  let shadow_count = ref 2 in
  (* _content, contentful only *)
  (match content_rows with
   | Some rows ->
       incr shadow_count;
       let columns_sql =
         String.concat ", "
           (List.mapi
              (fun i _ -> "c" ^ string_of_int i)
              spec.wf_columns)
       in
       shadow "_content"
         (Printf.sprintf
            "CREATE TABLE %s(id INTEGER PRIMARY KEY, %s)"
            (shadow_name "_content") columns_sql)
         (List.map2
            (fun (rowid, _) values ->
              (rowid, record_of_values (WNull :: values)))
            docs rows)
         (fun ps rows -> build_btree ps ~root:None rows)
   | None -> ());
  (* _docsize, unless columnsize=0; a
     contentless_delete table's _docsize carries the
     origin segment column (phase 67), segment 1 here *)
  if spec.wf_columnsize then begin
    incr shadow_count;
    let delete_flag =
      spec.wf_content = Wfts_contentless true
    in
    shadow "_docsize"
      (Printf.sprintf
         "CREATE TABLE %s(id INTEGER PRIMARY KEY, sz \
          BLOB%s)"
         (shadow_name "_docsize")
         (if delete_flag then ", origin INTEGER"
          else ""))
      (* one _docsize row per rowid, last document
         wins (external duplicates, phase 135);
         averages above still count every document *)
      (let rec dedup acc = function
         | [] -> List.rev acc
         | (rowid, _) :: _ as docs ->
             let rec last found = function
               | ((r, _) as doc) :: rest when r = rowid ->
                   last doc rest
               | rest -> (found, rest)
             in
             let (rowid, columns), rest =
               last (List.hd docs) docs
             in
             dedup
               (( rowid,
                  record_of_values
                    ([ WNull;
                       WBlob (fts_docsize_blob columns) ]
                     @ if delete_flag then [ WInt 1L ]
                       else []) )
                :: acc)
               rest
       in
       dedup [] docs)
      (fun ps rows -> build_btree ps ~root:None rows)
  end;
  (* _config *)
  incr shadow_count;
  shadow "_config"
    (Printf.sprintf
       "CREATE TABLE %s(k PRIMARY KEY, v) WITHOUT ROWID"
       (shadow_name "_config"))
    [ record_of_values [ WText "version"; WInt 4L ] ]
    build_index_btree;
  !shadow_count


(* ---- rtree virtual-table export (phase 69) ---- *)

(* sqlite's float coordinate conversion: nearest
   float32, unless that lies inward of the double, in
   which case the double is scaled outward by
   FLT_EPSILON (2^-23) first and then cast.  NaN
   arrives as 0 (sqlite3_value_double of a NaN real),
   infinities and subnormals follow the cast. *)
let rtree_float_coord ~is_min value =
  let value = if Float.is_nan value then 0.0 else value in
  let nearest =
    Int32.float_of_bits (Int32.bits_of_float value)
  in
  let inward =
    if is_min then nearest > value else nearest < value
  in
  if not inward then nearest
  else
    let eps = 1.1920928955078125e-07 (* 2^-23 *) in
    let scaled =
      if is_min then value -. (Float.abs value *. eps)
      else value +. (Float.abs value *. eps)
    in
    Int32.float_of_bits (Int32.bits_of_float scaled)

(* sqlite's rtree_i32 coordinate conversion:
   sqlite3_value_int (truncate toward zero, saturate
   to int64) then wrap to 32 bits *)
let rtree_i32_coord_of_float value =
  let value = if Float.is_nan value then 0.0 else value in
  let as_int64 =
    if value >= 9223372036854775808.0 then Int64.max_int
    else if value < -9223372036854775808.0 then
      Int64.min_int
    else Int64.of_float value
  in
  Int64.of_int32 (Int64.to_int32 as_int64)

(* one coordinate cell as a double, sqlite insert
   conversion: NULL 0, numeric text by prefix.  The
   one departure: the exact texts "inf"/"-inf" read
   as infinities, because that is how an imported
   infinite coordinate lands in duck ("%.17g" Text,
   phase 53) and the round trip must keep it; sqlite
   inserting that text would store 0. *)
let rtree_coord_double = function
  | Duck_db.Null -> 0.0
  | Duck_db.Int i -> Int64.to_float i
  | Duck_db.Text "inf" -> Float.infinity
  | Duck_db.Text "-inf" -> Float.neg_infinity
  | Duck_db.Text ("-0" | "-0.0") -> -0.0
  | Duck_db.Text s -> (
      match parse_numeric_prefix s with
      | `Int i -> Int64.to_float i
      | `Float f -> f)

let rtree_coord_i32 = function
  | Duck_db.Null -> 0L
  | Duck_db.Int i -> Int64.of_int32 (Int64.to_int32 i)
  | Duck_db.Text s -> (
      match parse_numeric_prefix s with
      | `Int i -> Int64.of_int32 (Int64.to_int32 i)
      | `Float f -> rtree_i32_coord_of_float f)

let rtree_create_sql name decl =
  let column_defs =
    quote_ident decl.rt_id_column
    :: List.map quote_ident decl.rt_coord_columns
    @ List.map
        (fun cname -> "+" ^ quote_ident cname)
        decl.rt_aux_columns
  in
  Printf.sprintf "CREATE VIRTUAL TABLE %s USING %s(%s)"
    (quote_ident name)
    (if decl.rt_i32 then "rtree_i32" else "rtree")
    (String.concat ", " column_defs)

let geopoly_create_sql name decl =
  match decl.gp_aux_columns with
  | [] ->
      Printf.sprintf "CREATE VIRTUAL TABLE %s USING geopoly"
        (quote_ident name)
  | aux ->
      Printf.sprintf "CREATE VIRTUAL TABLE %s USING geopoly(%s)"
        (quote_ident name)
        (String.concat ", " (List.map quote_ident aux))

(* Emit one rtree virtual table and its shadows.
   [entries] is (id, coordinate values, numeric
   coordinates, auxiliary write values) per row, ids
   unique and every min <= max already checked by the
   caller.  Leaves are filled in first-dimension-min
   order for locality; levels group evenly at fanout
   51; nodes are numbered breadth-first from the root
   (nodeno 1).  Returns the shadow table count (3). *)
type rtree_node = {
  rn_depth : int;
  rn_cells : (int64 * value list * float list) list;
  rn_children : rtree_node list;
}

let rtree_emit ps add_schema_row name decl ~create_sql entries =
  let dims = List.length decl.rt_coord_columns / 2 in
  let cell_size = 8 + (8 * dims) in
  let node_size = 4 + (51 * cell_size) in
  (* tree node: depth, cells (id, values, numeric),
     child nodes in cell order (leaves: []) *)
  let build_level level =
    (* level: (cells, children) groups already chunked
       to at most 51 cells each; returns the nodes *)
    List.map
      (fun (cells, children) ->
        let depth =
          match children with
          | [] -> 0
          | child :: _ -> child.rn_depth + 1
        in
        { rn_depth = depth; rn_cells = cells;
          rn_children = children })
      level
  in
  let chunk_evenly items =
    let n = List.length items in
    if n = 0 then [ [] ]
    else
      let groups = (n + 50) / 51 in
      let base = n / groups in
      let extra = n mod groups in
      let rec go i rest =
        if i >= groups then []
        else
          let size = base + if i < extra then 1 else 0 in
          let rec take k acc rest =
            if k = 0 then (List.rev acc, rest)
            else
              match rest with
              | [] -> (List.rev acc, [])
              | x :: xs -> take (k - 1) (x :: acc) xs
          in
          let group, rest = take size [] rest in
          group :: go (i + 1) rest
      in
      go 0 items
  in
  let bbox_of cells =
    List.init (2 * dims) (fun k ->
        let values =
          List.map (fun (_, _, numeric) -> List.nth numeric k)
            cells
        in
        if k mod 2 = 0 then
          List.fold_left min Float.infinity values
        else List.fold_left max Float.neg_infinity values)
  in
  let sorted =
    List.sort
      (fun (id_a, _, numeric_a, _) (id_b, _, numeric_b, _) ->
        match
          Float.compare (List.hd numeric_a)
            (List.hd numeric_b)
        with
        | 0 -> Int64.compare id_a id_b
        | c -> c)
      entries
  in
  let leaf_cells =
    List.map
      (fun (id, values, numeric, _aux) ->
        (id, values, numeric))
      sorted
  in
  let rec build nodes =
    (* nodes: one level, left to right; group into
       parents until a single root remains *)
    match nodes with
    | [ root ] -> root
    | _ ->
        let parents =
          chunk_evenly nodes
          |> List.map (fun children ->
                 let cells =
                   List.map
                     (fun child ->
                       (* placeholder id, replaced by the
                          child nodeno at numbering *)
                       (0L, [], bbox_of child.rn_cells))
                     children
                 in
                 (cells, children))
          |> build_level
        in
        build parents
  in
  let root =
    build
      (build_level
         (List.map
            (fun cells -> (cells, []))
            (chunk_evenly leaf_cells)))
  in
  (* breadth-first numbering from the root *)
  let node_rows = ref [] in
  let parent_rows = ref [] in
  let leaf_of_id = Hashtbl.create 64 in
  let next_nodeno = ref 1L in
  let queue = Queue.create () in
  Queue.add (1L, root) queue;
  next_nodeno := 2L;
  while not (Queue.is_empty queue) do
    let nodeno, node = Queue.take queue in
    let depth = node.rn_depth in
    let cells = node.rn_cells in
    let children = node.rn_children in
    let child_nodenos =
      List.map
        (fun child ->
          let child_nodeno = !next_nodeno in
          next_nodeno := Int64.succ child_nodeno;
          parent_rows :=
            (child_nodeno, nodeno) :: !parent_rows;
          Queue.add (child_nodeno, child) queue;
          child_nodeno)
        children
    in
    let cells =
      match children with
      | [] ->
          List.iter
            (fun (id, _, _) ->
              Hashtbl.replace leaf_of_id id nodeno)
            cells;
          cells
      | _ ->
          List.map2
            (fun child_nodeno (_, values, numeric) ->
              (child_nodeno, values, numeric))
            child_nodenos cells
    in
    node_rows := (nodeno, depth, cells) :: !node_rows
  done;
  let node_blob depth cells =
    let buf = Buffer.create node_size in
    let put16 v =
      Buffer.add_char buf (Char.chr ((v lsr 8) land 0xff));
      Buffer.add_char buf (Char.chr (v land 0xff))
    in
    let put32 bits =
      for k = 3 downto 0 do
        Buffer.add_char buf
          (Char.chr
             (Int32.to_int
                (Int32.logand
                   (Int32.shift_right_logical bits (8 * k))
                   0xffl)))
      done
    in
    put16 depth;
    put16 (List.length cells);
    List.iter
      (fun (id, values, numeric) ->
        for k = 7 downto 0 do
          Buffer.add_char buf
            (Char.chr
               (Int64.to_int
                  (Int64.logand
                     (Int64.shift_right_logical id (8 * k))
                     0xffL)))
        done;
        (* interior cells carry no stored values; their
           box is the numeric bbox, already float32- or
           int32-exact from the leaves *)
        let coords =
          match values with
          | [] ->
              List.map
                (fun f ->
                  if decl.rt_i32 then Int (Int64.of_float f)
                  else Float f)
                numeric
          | _ -> values
        in
        List.iter
          (function
            | Float f -> put32 (Int32.bits_of_float f)
            | Int i -> put32 (Int64.to_int32 i)
            | _ -> put32 0l)
          coords)
      cells;
    let blob = Buffer.contents buf in
    blob ^ String.make (node_size - String.length blob) '\000'
  in
  add_schema_row "table" name name 0 (Some create_sql);
  let shadow suffix sql rows =
    let rootpage =
      build_btree ps ~root:None rows
    in
    add_schema_row "table" (name ^ suffix) (name ^ suffix)
      rootpage (Some sql)
  in
  let shadow_name suffix =
    fts_quote_literal (name ^ suffix)
  in
  (* _rowid, in id order *)
  let rowid_rows =
    entries
    |> List.sort (fun (a, _, _, _) (b, _, _, _) ->
           Int64.compare a b)
    |> List.map (fun (id, _values, _numeric, aux) ->
           ( id,
             record_of_values
               (WNull
                :: WInt (Hashtbl.find leaf_of_id id)
                :: aux) ))
  in
  shadow "_rowid"
    (Printf.sprintf
       "CREATE TABLE %s(rowid INTEGER PRIMARY KEY,nodeno%s)"
       (shadow_name "_rowid")
       (String.concat ""
          (List.mapi
             (fun i _ -> ",a" ^ string_of_int i)
             decl.rt_aux_columns)))
    rowid_rows;
  (* _node, in nodeno order *)
  shadow "_node"
    (Printf.sprintf
       "CREATE TABLE %s(nodeno INTEGER PRIMARY KEY,data)"
       (shadow_name "_node"))
    (!node_rows
     |> List.sort (fun (a, _, _) (b, _, _) ->
            Int64.compare a b)
     |> List.map (fun (nodeno, depth, cells) ->
            ( nodeno,
              record_of_values
                [ WNull;
                  WBlob
                    (node_blob
                       (if nodeno = 1L then depth else 0)
                       cells) ] )));
  (* _parent, in nodeno order *)
  shadow "_parent"
    (Printf.sprintf
       "CREATE TABLE %s(nodeno INTEGER PRIMARY KEY,parentnode)"
       (shadow_name "_parent"))
    (!parent_rows
     |> List.sort (fun (a, _) (b, _) ->
            Int64.compare a b)
     |> List.map (fun (nodeno, parent) ->
            ( nodeno,
              record_of_values [ WNull; WInt parent ] )));
  3

let write_sqlite_file_with_options_classified_core db options path =
  let check_name kind name =
    if name = "" then bad ("empty " ^ kind ^ " name in sqlite export");
    if String.contains name '\000' then
      bad (kind ^ " name with NUL in sqlite export: " ^ name)
  in
  try
    if Sys.file_exists path then
      bad ("sqlite export target exists, refusing to clobber: " ^ path);
    List.iter
      (fun suffix ->
        if Sys.file_exists (path ^ suffix) then
          bad
            ("sqlite export sidecar exists, refusing: "
             ^ path ^ suffix))
      [ "-wal"; "-journal"; "-shm" ];
    let blob_cells = ref 0 in
    let affinity_conversions = ref 0 in
    let ps = { ps_pages = Hashtbl.create 64; ps_next = 2 } in
    let total_rows = ref 0 in
    let schema_rows = ref [] in
    let table_names = Duck_db.table_names db in
    let columns_of name =
      Option.value (Duck_db.table_columns db name) ~default:[]
    in
    (* validate options up front; table/column references
       must match exactly *)
    let seen_type_tables = ref [] in
    List.iter
      (fun (tname, decls) ->
        if not (List.mem tname table_names) then
          bad
            ("sqlite export declared types for unknown table: "
             ^ tname);
        if List.mem tname !seen_type_tables then
          bad
            ("sqlite export duplicate declared types for table: "
             ^ tname);
        seen_type_tables := tname :: !seen_type_tables;
        let cols = columns_of tname in
        let seen = ref [] in
        List.iter
          (fun (cname, decl) ->
            if not (List.mem cname cols) then
              bad
                (Printf.sprintf
                   "sqlite export declared type for unknown \
                    column %s.%s"
                   tname cname);
            if List.mem cname !seen then
              bad
                (Printf.sprintf
                   "sqlite export duplicate declared type for \
                    %s.%s"
                   tname cname);
            seen := cname :: !seen;
            ignore (validate_declared_type tname cname decl))
          decls)
      options.wo_column_types;
    let seen_index_names = ref [] in
    List.iter
      (fun ix ->
        check_name "index" ix.wi_name;
        if String.length ix.wi_name >= 7
           && lowercase (String.sub ix.wi_name 0 7) = "sqlite_"
        then
          bad
            ("sqlite export refuses reserved index name: "
             ^ ix.wi_name);
        if
          List.exists
            (fun t -> lowercase t = lowercase ix.wi_name)
            table_names
        then
          bad
            ("sqlite export index name collides with table \
              name: " ^ ix.wi_name);
        if List.mem (lowercase ix.wi_name) !seen_index_names
        then
          bad
            ("sqlite export duplicate index name: " ^ ix.wi_name);
        seen_index_names :=
          lowercase ix.wi_name :: !seen_index_names;
        if not (List.mem ix.wi_table table_names) then
          bad
            ("sqlite export index " ^ ix.wi_name
             ^ " on unknown table: " ^ ix.wi_table);
        if ix.wi_columns <> [] && ix.wi_keys <> [] then
          bad
            ("sqlite export index " ^ ix.wi_name
             ^ " gives both wi_columns and wi_keys");
        let keys = index_keys ix in
        if keys = [] then
          bad ("sqlite export index with no columns: " ^ ix.wi_name);
        let cols = columns_of ix.wi_table in
        (* key parts (phase 60): plain columns must exist;
           expression parts reuse the CHECK validation,
           column check and reader-reserved-phrase guard *)
        List.iter
          (function
            | Wik_column cname ->
                if not (List.mem cname cols) then
                  bad
                    (Printf.sprintf
                       "sqlite export index %s on unknown \
                        column %s.%s"
                       ix.wi_name ix.wi_table cname)
            | Wik_expr expr ->
                validate_check_expr "expression index"
                  ix.wi_table expr;
                List.iter
                  (fun cname ->
                    if not (List.mem cname cols) then
                      bad
                        (Printf.sprintf
                           "sqlite export expression index \
                            %s on unknown column %s.%s"
                           ix.wi_name ix.wi_table cname))
                  (check_expr_columns [] expr);
                guard_constraint_text ix.wi_table
                  (render_check_expr expr))
          keys;
        (* key order (phase 59) must parallel the key parts *)
        if
          ix.wi_order <> []
          && List.length ix.wi_order <> List.length keys
        then
          bad
            (Printf.sprintf
               "sqlite export index %s key order has %d \
                parts for %d columns"
               ix.wi_name (List.length ix.wi_order)
               (List.length keys));
        (* partial-index predicate (phase 58): same AST,
           same validation and reader-reserved-phrase
           guard as CHECK; columns must be the index's
           own table's (the AST has no subquery form) *)
        (match ix.wi_where with
         | None -> ()
         | Some pred ->
             validate_check_expr "partial index WHERE"
               ix.wi_table pred;
             List.iter
               (fun cname ->
                 if not (List.mem cname cols) then
                   bad
                     (Printf.sprintf
                        "sqlite export partial index %s \
                         WHERE on unknown column %s.%s"
                        ix.wi_name ix.wi_table cname))
               (check_expr_columns [] pred);
             guard_constraint_text ix.wi_table
               (render_check_expr pred)))
      options.wo_indexes;
    let seen_wor_tables = ref [] in
    List.iter
      (fun (tname, pk_columns) ->
        if not (List.mem tname table_names) then
          bad
            ("sqlite export WITHOUT ROWID for unknown table: "
             ^ tname);
        if List.mem tname !seen_wor_tables then
          bad
            ("sqlite export duplicate WITHOUT ROWID for table: "
             ^ tname);
        seen_wor_tables := tname :: !seen_wor_tables;
        if pk_columns = [] then
          bad
            ("sqlite export WITHOUT ROWID with no primary \
              key columns: " ^ tname);
        let cols = columns_of tname in
        let seen = ref [] in
        List.iter
          (fun cname ->
            if not (List.mem cname cols) then
              bad
                (Printf.sprintf
                   "sqlite export WITHOUT ROWID primary key \
                    on unknown column %s.%s"
                   tname cname);
            if List.mem (lowercase cname) !seen then
              bad
                (Printf.sprintf
                   "sqlite export WITHOUT ROWID duplicate \
                    primary key column %s.%s"
                   tname cname);
            seen := lowercase cname :: !seen)
          pk_columns)
      options.wo_without_rowid;
    (* WITHOUT ROWID key order (phase 59): entries only
       for declared WITHOUT ROWID tables, parallel to
       the key columns *)
    let seen_wor_order_tables = ref [] in
    List.iter
      (fun (tname, orders) ->
        match List.assoc_opt tname options.wo_without_rowid with
        | None ->
            bad
              ("sqlite export WITHOUT ROWID key order for \
                table not declared WITHOUT ROWID: " ^ tname)
        | Some pk_columns ->
            if List.mem tname !seen_wor_order_tables then
              bad
                ("sqlite export duplicate WITHOUT ROWID key \
                  order for table: " ^ tname);
            seen_wor_order_tables :=
              tname :: !seen_wor_order_tables;
            if
              orders <> []
              && List.length orders <> List.length pk_columns
            then
              bad
                (Printf.sprintf
                   "sqlite export WITHOUT ROWID key order \
                    for %s has %d parts for %d key columns"
                   tname (List.length orders)
                   (List.length pk_columns)))
      options.wo_without_rowid_order;
    (* constraints (phase 57): validate declarations up
       front; row-level checks run in the table loop,
       foreign-key row checks after it *)
    let constraints_of tname =
      Option.value
        (List.assoc_opt tname options.wo_constraints)
        ~default:no_write_table_constraints
    in
    let primary_key_of tname =
      match (constraints_of tname).wtc_primary_key with
      | [] -> List.assoc_opt tname options.wo_without_rowid
      | pk -> Some pk
    in
    let resolved_ref_columns fk =
      if fk.wfk_ref_columns <> [] then fk.wfk_ref_columns
      else
        Option.value (primary_key_of fk.wfk_ref_table)
          ~default:[]
    in
    let check_constraint_columns tname what cols known =
      let seen = ref [] in
      List.iter
        (fun cname ->
          if not (List.mem cname known) then
            bad
              (Printf.sprintf
                 "sqlite export %s on unknown column %s.%s"
                 what tname cname);
          if List.mem (lowercase cname) !seen then
            bad
              (Printf.sprintf
                 "sqlite export duplicate %s column %s.%s"
                 what tname cname);
          seen := lowercase cname :: !seen)
        cols
    in
    let seen_constraint_tables = ref [] in
    List.iter
      (fun (tname, tc) ->
        if not (List.mem tname table_names) then
          bad
            ("sqlite export constraints for unknown table: "
             ^ tname);
        if List.mem tname !seen_constraint_tables then
          bad
            ("sqlite export duplicate constraints for table: "
             ^ tname);
        seen_constraint_tables :=
          tname :: !seen_constraint_tables;
        let cols = columns_of tname in
        if
          tc.wtc_primary_key <> []
          && List.mem_assoc tname options.wo_without_rowid
        then
          bad
            ("sqlite export primary key declared both as \
              constraint and WITHOUT ROWID for table: "
             ^ tname);
        (* AUTOINCREMENT (phase 58): sqlite allows it
           only on the single INTEGER PRIMARY KEY rowid
           alias -- not WITHOUT ROWID, not composite, not
           a non-INTEGER or undeclared type *)
        if tc.wtc_autoincrement then begin
          if List.mem_assoc tname options.wo_without_rowid
          then
            bad
              ("sqlite export AUTOINCREMENT not allowed on \
                WITHOUT ROWID table: " ^ tname);
          match tc.wtc_primary_key with
          | [ c ] -> (
              let decl =
                match
                  List.assoc_opt tname
                    options.wo_column_types
                with
                | None -> None
                | Some decls -> List.assoc_opt c decls
              in
              match decl with
              | Some d
                when String.uppercase_ascii (trim d)
                     = "INTEGER" ->
                  ()
              | _ ->
                  bad
                    (Printf.sprintf
                       "sqlite export AUTOINCREMENT on %s.%s: \
                        only an INTEGER PRIMARY KEY may be \
                        AUTOINCREMENT"
                       tname c))
          | _ ->
              bad
                ("sqlite export AUTOINCREMENT on table "
                 ^ tname
                 ^ ": only a single-column INTEGER PRIMARY \
                    KEY may be AUTOINCREMENT")
        end;
        (* primary-key order (phase 59) parallels the key;
           AUTOINCREMENT takes no key order (the alias has
           none), and COLLATE alone on the INTEGER alias
           is refused rather than silently dropped *)
        if
          tc.wtc_primary_key_order <> []
          && List.length tc.wtc_primary_key_order
             <> List.length tc.wtc_primary_key
        then
          bad
            (Printf.sprintf
               "sqlite export primary key order for %s has \
                %d parts for %d key columns"
               tname
               (List.length tc.wtc_primary_key_order)
               (List.length tc.wtc_primary_key));
        if
          tc.wtc_autoincrement
          && List.exists
               (fun o -> not (key_order_is_default o))
               tc.wtc_primary_key_order
        then
          bad
            ("sqlite export AUTOINCREMENT with DESC / \
              COLLATE key order on table: " ^ tname);
        (match
           (tc.wtc_primary_key, tc.wtc_primary_key_order)
         with
         | [ c ], [ o ]
           when (not o.wko_desc)
                && o.wko_collate <> Wcol_binary -> (
             let decl =
               match
                 List.assoc_opt tname options.wo_column_types
               with
               | None -> None
               | Some decls -> List.assoc_opt c decls
             in
             match decl with
             | Some d
               when String.uppercase_ascii (trim d)
                    = "INTEGER" ->
                 bad
                   (Printf.sprintf
                      "sqlite export COLLATE on INTEGER \
                       PRIMARY KEY alias %s.%s: collation \
                       is meaningless on the rowid alias"
                      tname c)
             | _ -> ())
         | _ -> ());
        check_constraint_columns tname "primary key"
          tc.wtc_primary_key cols;
        check_constraint_columns tname "NOT NULL"
          tc.wtc_not_null cols;
        check_constraint_columns tname "DEFAULT"
          (List.map fst tc.wtc_defaults) cols;
        List.iter
          (fun (_, d) -> validate_write_default tname d)
          tc.wtc_defaults;
        List.iter
          (fun ck ->
            (match ck.wc_name with
             | Some n -> check_name "constraint" n
             | None -> ());
            validate_check_expr "CHECK" tname ck.wc_expr;
            List.iter
              (fun cname ->
                if not (List.mem cname cols) then
                  bad
                    (Printf.sprintf
                       "sqlite export CHECK on unknown \
                        column %s.%s"
                       tname cname))
              (check_expr_columns [] ck.wc_expr);
            guard_constraint_text tname
              (render_check_expr ck.wc_expr))
          tc.wtc_checks;
        List.iter
          (fun fk ->
            if fk.wfk_columns = [] then
              bad
                ("sqlite export foreign key with no \
                  columns on table: " ^ tname);
            check_constraint_columns tname "foreign key"
              fk.wfk_columns cols;
            if not (List.mem fk.wfk_ref_table table_names)
            then
              bad
                (Printf.sprintf
                   "sqlite export foreign key on %s \
                    references unknown table: %s"
                   tname fk.wfk_ref_table);
            let ref_cols = resolved_ref_columns fk in
            if ref_cols = [] then
              bad
                (Printf.sprintf
                   "sqlite export foreign key on %s \
                    references %s, which has no primary key"
                   tname fk.wfk_ref_table);
            if List.length ref_cols <> List.length fk.wfk_columns
            then
              bad
                (Printf.sprintf
                   "sqlite export foreign key on %s has %d \
                    columns referencing %d columns of %s"
                   tname
                   (List.length fk.wfk_columns)
                   (List.length ref_cols) fk.wfk_ref_table);
            check_constraint_columns fk.wfk_ref_table
              "foreign key reference" ref_cols
              (columns_of fk.wfk_ref_table);
            (* parent columns must be the parent primary
               key or a declared unique index, else sqlite
               would fail every write with a foreign key
               mismatch *)
            let same_set a b =
              List.sort compare (List.map lowercase a)
              = List.sort compare (List.map lowercase b)
            in
            let is_parent_key =
              (match primary_key_of fk.wfk_ref_table with
               | Some pk -> same_set pk ref_cols
               | None -> false)
              || List.exists
                   (fun ix ->
                     ix.wi_unique && ix.wi_where = None
                     && ix.wi_table = fk.wfk_ref_table
                     && (match index_plain_columns ix with
                         | Some plain ->
                             same_set plain ref_cols
                         | None -> false))
                   options.wo_indexes
            in
            if not is_parent_key then
              bad
                (Printf.sprintf
                   "sqlite export foreign key on %s \
                    references %s (%s), not a primary key \
                    or declared unique index"
                   tname fk.wfk_ref_table
                   (String.concat ", " ref_cols));
            (* a parent key with a non-BINARY collation
               (phase 59) makes sqlite itself report a
               foreign key mismatch (the column collation
               is BINARY); refuse rather than export a
               broken parent.  DESC parents are fine. *)
            let parent_key_parts =
              match primary_key_of fk.wfk_ref_table with
              | Some pk when same_set pk ref_cols ->
                  let orders =
                    if
                      (constraints_of fk.wfk_ref_table)
                        .wtc_primary_key
                      <> []
                    then
                      (constraints_of fk.wfk_ref_table)
                        .wtc_primary_key_order
                    else
                      Option.value
                        (List.assoc_opt fk.wfk_ref_table
                           options.wo_without_rowid_order)
                        ~default:[]
                  in
                  List.combine pk
                    (expand_key_order orders
                       (List.length pk))
              | _ -> (
                  match
                    List.find_opt
                      (fun ix ->
                        ix.wi_unique && ix.wi_where = None
                        && ix.wi_table = fk.wfk_ref_table
                        && (match index_plain_columns ix with
                            | Some plain ->
                                same_set plain ref_cols
                            | None -> false))
                      options.wo_indexes
                  with
                  | Some ix -> (
                      match index_plain_columns ix with
                      | Some plain ->
                          List.combine plain
                            (expand_key_order ix.wi_order
                               (List.length plain))
                      | None -> [])
                  | None -> [])
            in
            if
              List.exists
                (fun (_, o) -> o.wko_collate <> Wcol_binary)
                parent_key_parts
            then
              bad
                (Printf.sprintf
                   "sqlite export foreign key on %s \
                    references %s (%s) under a non-BINARY \
                    collation: sqlite would report a \
                    foreign key mismatch"
                   tname fk.wfk_ref_table
                   (String.concat ", " ref_cols)))
          tc.wtc_foreign_keys)
      options.wo_constraints;
    (* effective rows of tables taking part in a foreign
       key, retained for the row-level check after the
       table loop *)
    let fk_tables =
      List.concat_map
        (fun (tname, tc) ->
          List.concat_map
            (fun fk -> [ tname; fk.wfk_ref_table ])
            tc.wtc_foreign_keys)
        options.wo_constraints
    in
    let retained_rows = Hashtbl.create 8 in
    (* AUTOINCREMENT sequence rows (phase 58), in table
       order; [seq_declared] tracks whether any table
       declared AUTOINCREMENT at all (the sqlite_sequence
       table exists even if every such table is empty) *)
    let seq_rows = ref [] in
    let seq_declared = ref false in
    let schema_rowid = ref 0 in
    let add_schema_row ty name tbl rootpage sql =
      incr schema_rowid;
      schema_rows :=
        ( Int64.of_int !schema_rowid,
          record_of_values
            [ value_of_cell blob_cells (Duck_db.Text ty);
              value_of_cell blob_cells (Duck_db.Text name);
              value_of_cell blob_cells (Duck_db.Text tbl);
              WInt (Int64.of_int rootpage);
              (match sql with
               | Some s ->
                   value_of_cell blob_cells (Duck_db.Text s)
               | None -> WNull) ] )
        :: !schema_rows
    in
    (* FTS5 specs (phase 66): validate up front, then
       emit in duck table order in the loop below *)
    let fts_shadow_tables = ref 0 in
    let fts_spec_of name =
      List.assoc_opt name options.wo_fts5
    in
    let rtree_shadow_tables = ref 0 in
    let rtree_spec_of name =
      List.assoc_opt name options.wo_rtree
    in
    let geopoly_shadow_tables = ref 0 in
    let geopoly_spec_of name =
      List.assoc_opt name options.wo_geopoly
    in
    let shadow_names = ref [] in
    (let seen = ref [] in
     List.iter
       (fun (tname, spec) ->
         if not (List.mem tname table_names) then
           bad
             ("sqlite export fts5 spec for unknown table: "
              ^ tname);
         if List.mem (lowercase tname) !seen then
           bad
             ("sqlite export duplicate fts5 spec for table: "
              ^ tname);
         seen := lowercase tname :: !seen;
         if spec.wf_columns = [] then
           bad
             ("sqlite export fts5 table with no columns: "
              ^ tname);
         if
           List.map fst spec.wf_columns <> columns_of tname
         then
           bad
             (Printf.sprintf
                "sqlite export fts5 columns for %s do not \
                 match the duck table columns"
                tname);
         (match spec.wf_tokenizer with
          | Wfts_unicode61 rd when rd < 0 || rd > 2 ->
              bad
                (Printf.sprintf
                   "sqlite export fts5 remove_diacritics \
                    %d for %s: only 0, 1 or 2"
                   rd tname)
          | Wfts_trigram (_, rd) when rd < 0 || rd > 2 ->
              bad
                (Printf.sprintf
                   "sqlite export fts5 trigram \
                    remove_diacritics %d for %s: only \
                    0, 1 or 2"
                   rd tname)
          | Wfts_trigram (true, rd) when rd >= 1 ->
              bad
                (Printf.sprintf
                   "sqlite export fts5 trigram \
                    case_sensitive 1 with \
                    remove_diacritics %d for %s: sqlite \
                    refuses the combination"
                   rd tname)
          | Wfts_unicode61_opts opts ->
              if
                opts.u61_remove_diacritics < 0
                || opts.u61_remove_diacritics > 2
              then
                bad
                  (Printf.sprintf
                     "sqlite export fts5 \
                      remove_diacritics %d for %s: only \
                      0, 1 or 2"
                     opts.u61_remove_diacritics tname);
              (match opts.u61_categories with
               | None -> ()
               | Some entries ->
                   List.iter
                     (fun entry ->
                       if
                         not
                           (fts_categories_entry_ok entry)
                       then
                         bad
                           (Printf.sprintf
                              "sqlite export fts5 \
                               categories entry %S for %s: \
                               sqlite's tokenizer \
                               constructor refuses it"
                              entry tname))
                     entries);
              List.iter
                (fun (_, chars) ->
                  if not (fts_override_chars_ok chars)
                  then
                    bad
                      (Printf.sprintf
                         "sqlite export fts5 \
                          tokenchars/separators for %s: \
                          quote and NUL characters \
                          cannot be carried in the \
                          tokenize directive"
                         tname))
                opts.u61_overrides
          | _ -> ());
         List.iter
           (fun prefix_len ->
             if prefix_len < 1 || prefix_len > 64 then
               bad
                 (Printf.sprintf
                    "sqlite export fts5 prefix length %d \
                     for %s: only 1..64"
                    prefix_len tname))
           spec.wf_prefix;
         if
           List.length (List.sort_uniq compare spec.wf_prefix)
           <> List.length spec.wf_prefix
         then
           bad
             ("sqlite export fts5 duplicate prefix length \
               for " ^ tname);
         let conflict what =
           bad
             (Printf.sprintf
                "sqlite export %s for fts5 table %s: a \
                 virtual table takes no %s"
                what tname what)
         in
         if List.mem_assoc tname options.wo_column_types
         then conflict "declared types";
         if List.mem_assoc tname options.wo_without_rowid
         then conflict "WITHOUT ROWID key";
         if
           List.mem_assoc tname
             options.wo_without_rowid_order
         then conflict "WITHOUT ROWID key order";
         if List.mem_assoc tname options.wo_constraints
         then conflict "constraints";
         if
           List.exists
             (fun ix -> ix.wi_table = tname)
             options.wo_indexes
         then conflict "indexes";
         if
           spec.wf_pretokenized
           && (match spec.wf_content with
               | Wfts_contentless _ -> false
               | _ -> true)
         then
           bad
             ("sqlite export fts5 pretokenized spec \
               for " ^ tname
              ^ " is not contentless");
         if
           spec.wf_averages <> None
           && (match spec.wf_content with
               | Wfts_contentless _ -> false
               | _ -> true)
         then
           bad
             ("sqlite export fts5 carried averages \
               for " ^ tname
              ^ " is not contentless");
         let suffixes =
           [ "_data"; "_idx"; "_config" ]
           @ (if spec.wf_content = Wfts_contentful
              then [ "_content" ]
              else [])
           @ if spec.wf_columnsize then [ "_docsize" ]
             else []
         in
         List.iter
           (fun suffix ->
             let shadow = tname ^ suffix in
             if
               List.exists
                 (fun other ->
                   lowercase other = lowercase shadow)
                 table_names
               || List.mem (lowercase shadow) !shadow_names
               || List.exists
                    (fun ix ->
                      lowercase ix.wi_name
                      = lowercase shadow)
                    options.wo_indexes
             then
               bad
                 (Printf.sprintf
                    "sqlite export fts5 shadow table %s \
                     collides with an existing table or \
                     index name"
                    shadow);
             shadow_names :=
               lowercase shadow :: !shadow_names)
           suffixes;
         match spec.wf_content with
         | Wfts_contentful | Wfts_contentless _ -> ()
         | Wfts_external (content_table, rowid_column) ->
             if not (List.mem content_table table_names)
             then
               bad
                 (Printf.sprintf
                    "sqlite export fts5 content table %s \
                     for %s is not in the duck snapshot"
                    content_table tname);
             if lowercase content_table = lowercase tname
             then
               bad
                 ("sqlite export fts5 content table names \
                   the virtual table itself: " ^ tname);
             if fts_spec_of content_table <> None then
               bad
                 (Printf.sprintf
                    "sqlite export fts5 content table %s \
                     for %s is itself an fts5 table"
                    content_table tname);
             if rtree_spec_of content_table <> None then
               bad
                 (Printf.sprintf
                    "sqlite export fts5 content table %s \
                     for %s is itself an rtree table"
                    content_table tname);
             let content_columns =
               columns_of content_table
             in
             List.iter
               (fun (cname, _) ->
                 if
                   not
                     (List.exists
                        (fun c ->
                          lowercase c = lowercase cname)
                        content_columns)
                 then
                   bad
                     (Printf.sprintf
                        "sqlite export fts5 column %s.%s \
                         not in content table %s"
                        tname cname content_table))
               spec.wf_columns;
             (match rowid_column with
              | Some cname ->
                  if
                    not
                      (List.exists
                         (fun c ->
                           lowercase c = lowercase cname)
                         content_columns)
                  then
                    bad
                      (Printf.sprintf
                         "sqlite export fts5 \
                          content_rowid column %s not in \
                          content table %s"
                         cname content_table)
              | None ->
                  (* exported rowids are 1..N unless the
                     content table has an INTEGER PRIMARY
                     KEY alias, whose values are its
                     rowids; name that column instead *)
                  let decls =
                    Option.value
                      (List.assoc_opt content_table
                         options.wo_column_types)
                      ~default:[]
                  in
                  (match
                     (constraints_of content_table)
                       .wtc_primary_key
                   with
                   | [ cname ] -> (
                       match List.assoc_opt cname decls with
                       | Some decl
                         when String.uppercase_ascii decl
                              = "INTEGER" ->
                           bad
                             (Printf.sprintf
                                "sqlite export fts5 table \
                                 %s: content table %s has \
                                 INTEGER PRIMARY KEY %s, \
                                 name it as content_rowid"
                                tname content_table cname)
                       | _ -> ())
                   | _ -> ())))
       options.wo_fts5);
    (* geopoly specs (phase 216): validate up front,
       then emit in duck table order below *)
    (let seen = ref [] in
     List.iter
       (fun (tname, decl) ->
         if not (List.mem tname table_names) then
           bad
             ("sqlite export geopoly spec for unknown \
               table: " ^ tname);
         if List.mem (lowercase tname) !seen then
           bad
             ("sqlite export duplicate geopoly spec for \
               table: " ^ tname);
         seen := lowercase tname :: !seen;
         if fts_spec_of tname <> None then
           bad
             ("sqlite export table " ^ tname
              ^ " has both an fts5 and a geopoly spec");
         if rtree_spec_of tname <> None then
           bad
             ("sqlite export table " ^ tname
              ^ " has both a geopoly and an rtree spec");
         let lowered =
           List.map lowercase (geopoly_columns decl)
         in
         if
           List.length (List.sort_uniq compare lowered)
           <> List.length lowered
         then
           bad
             ("sqlite export geopoly duplicate column \
               name in " ^ tname);
         if geopoly_columns decl <> columns_of tname then
           bad
             ("sqlite export geopoly columns for " ^ tname
              ^ " do not match the duck table columns");
         let conflict what =
           bad
             (Printf.sprintf
                "sqlite export %s for geopoly table %s: a \
                 virtual table takes no %s"
                what tname what)
         in
         if List.mem_assoc tname options.wo_column_types
         then conflict "declared types";
         if List.mem_assoc tname options.wo_without_rowid
         then conflict "WITHOUT ROWID key";
         if
           List.mem_assoc tname
             options.wo_without_rowid_order
         then conflict "WITHOUT ROWID key order";
         if List.mem_assoc tname options.wo_constraints
         then conflict "constraints";
         if
           List.exists
             (fun ix -> ix.wi_table = tname)
             options.wo_indexes
         then conflict "indexes";
         List.iter
           (fun suffix ->
             let shadow = tname ^ suffix in
             if
               List.exists
                 (fun other ->
                   lowercase other = lowercase shadow)
                 table_names
               || List.mem (lowercase shadow) !shadow_names
               || List.exists
                    (fun ix ->
                      lowercase ix.wi_name
                      = lowercase shadow)
                    options.wo_indexes
             then
               bad
                 (Printf.sprintf
                    "sqlite export geopoly shadow table %s \
                     collides with an existing table or \
                     index name"
                    shadow);
             shadow_names :=
               lowercase shadow :: !shadow_names)
           rtree_shadow_suffixes)
       options.wo_geopoly);
    (* rtree specs (phase 69): validate up front, then
       emit in duck table order in the loop below *)
    (let seen = ref [] in
     List.iter
       (fun (tname, decl) ->
         if not (List.mem tname table_names) then
           bad
             ("sqlite export rtree spec for unknown \
               table: " ^ tname);
         if List.mem (lowercase tname) !seen then
           bad
             ("sqlite export duplicate rtree spec for \
               table: " ^ tname);
         seen := lowercase tname :: !seen;
         if fts_spec_of tname <> None then
           bad
             ("sqlite export table " ^ tname
              ^ " has both an fts5 and an rtree spec");
         let n_coords =
           List.length decl.rt_coord_columns
         in
         if n_coords < 2 || n_coords > 10
            || n_coords mod 2 <> 0
         then
           bad
             (Printf.sprintf
                "sqlite export rtree table %s has %d \
                 coordinate columns: only 1..5 dimension \
                 pairs"
                tname n_coords);
         if rtree_columns decl <> columns_of tname then
           bad
             (Printf.sprintf
                "sqlite export rtree columns for %s do \
                 not match the duck table columns"
                tname);
         let lowered =
           List.map lowercase (rtree_columns decl)
         in
         if
           List.length (List.sort_uniq compare lowered)
           <> List.length lowered
         then
           bad
             ("sqlite export rtree duplicate column \
               name in " ^ tname);
         let conflict what =
           bad
             (Printf.sprintf
                "sqlite export %s for rtree table %s: a \
                 virtual table takes no %s"
                what tname what)
         in
         if List.mem_assoc tname options.wo_column_types
         then conflict "declared types";
         if List.mem_assoc tname options.wo_without_rowid
         then conflict "WITHOUT ROWID key";
         if
           List.mem_assoc tname
             options.wo_without_rowid_order
         then conflict "WITHOUT ROWID key order";
         if List.mem_assoc tname options.wo_constraints
         then conflict "constraints";
         if
           List.exists
             (fun ix -> ix.wi_table = tname)
             options.wo_indexes
         then conflict "indexes";
         List.iter
           (fun suffix ->
             let shadow = tname ^ suffix in
             if
               List.exists
                 (fun other ->
                   lowercase other = lowercase shadow)
                 table_names
               || List.mem (lowercase shadow) !shadow_names
               || List.exists
                    (fun ix ->
                      lowercase ix.wi_name
                      = lowercase shadow)
                    options.wo_indexes
             then
               bad
                 (Printf.sprintf
                    "sqlite export rtree shadow table %s \
                     collides with an existing table or \
                     index name"
                    shadow);
             shadow_names :=
               lowercase shadow :: !shadow_names)
           rtree_shadow_suffixes)
       options.wo_rtree);
    let emit_rtree_table name decl =
      check_name "table" name;
      if
        String.length name >= 7
        && lowercase (String.sub name 0 7) = "sqlite_"
      then
        bad
          ("sqlite export refuses reserved table name: "
           ^ name);
      List.iter (check_name "column") (rtree_columns decl);
      let rows =
        match Duck_db.select_all_classified db name with
        | Ok rows -> rows
        | Error e -> bad_classified e
      in
      let n_coords = List.length decl.rt_coord_columns in
      let seen_ids = Hashtbl.create 64 in
      let entries =
        List.map
          (fun cells ->
            let id =
              match List.hd cells with
              | Duck_db.Int i -> i
              | _ ->
                  bad
                    (Printf.sprintf
                       "sqlite export rtree table %s: id \
                        column %s holds a non-integer \
                        value"
                       name decl.rt_id_column)
            in
            if Hashtbl.mem seen_ids id then
              bad
                (Printf.sprintf
                   "sqlite export rtree table %s: \
                    duplicate id %Ld"
                   name id);
            Hashtbl.replace seen_ids id ();
            let coord_cells =
              List.filteri
                (fun i _ -> i >= 1 && i <= n_coords)
                cells
            in
            let aux_cells =
              List.filteri (fun i _ -> i > n_coords) cells
            in
            let values, numeric =
              if decl.rt_i32 then
                let coords =
                  List.map rtree_coord_i32 coord_cells
                in
                ( List.map (fun i -> Int i) coords,
                  List.map Int64.to_float coords )
              else
                let coords =
                  List.mapi
                    (fun k cell ->
                      rtree_float_coord
                        ~is_min:(k mod 2 = 0)
                        (rtree_coord_double cell))
                    coord_cells
                in
                ( List.map (fun f -> Float f) coords,
                  coords )
            in
            let rec check_pairs k = function
              | lo :: hi :: rest ->
                  if lo > hi then
                    bad
                      (Printf.sprintf
                         "sqlite export rtree table %s: \
                          constraint failed: %s.(%s<=%s)"
                         name name
                         (List.nth decl.rt_coord_columns
                            (2 * k))
                         (List.nth decl.rt_coord_columns
                            ((2 * k) + 1)));
                  check_pairs (k + 1) rest
              | _ -> ()
            in
            check_pairs 0 numeric;
            ( id, values, numeric,
              List.map (value_of_cell blob_cells)
                aux_cells ))
          rows
      in
      total_rows := !total_rows + List.length entries;
      rtree_shadow_tables :=
        !rtree_shadow_tables
        + rtree_emit ps add_schema_row name decl
            ~create_sql:(rtree_create_sql name decl) entries
    in
    let emit_geopoly_table name decl =
      check_name "table" name;
      if
        String.length name >= 7
        && lowercase (String.sub name 0 7) = "sqlite_"
      then
        bad
          ("sqlite export refuses reserved table name: "
           ^ name);
      List.iter (check_name "column") (geopoly_columns decl);
      let rows =
        match Duck_db.select_all_classified db name with
        | Ok rows -> rows
        | Error e -> bad_classified e
      in
      (* The _shape cell as sqlite's insert treats it:
         GeoJSON text (a duck Text whose first
         non-space byte is '[') converts to the blob
         form and must name a valid polygon; any other
         bytes are the blob form stored as-is, with the
         polygon's bounding box, or a zero box for a
         malformed blob, which sqlite accepts.  Duck
         Text cannot distinguish an invalid-JSON text
         from a malformed blob, so the '[' test is the
         boundary: '['-led text is JSON-checked, other
         bytes round-trip as the blob sqlite stored.
         NULL and integer shapes refuse with sqlite's
         own message.  Rowids are reassigned 1..n in
         row order (the logical rows carry none). *)
      let shape_of_cell = function
        | Duck_db.Text bytes ->
            let n = String.length bytes in
            let i = ref 0 in
            while
              !i < n
              && (bytes.[!i] = ' ' || bytes.[!i] = '\t'
                  || bytes.[!i] = '\n' || bytes.[!i] = '\r')
            do
              incr i
            done;
            if !i < n && bytes.[!i] = '[' then
              match Duck_geopoly.parse_json bytes with
              | Some polygon ->
                  ( WBlob (Duck_geopoly.to_blob polygon),
                    Duck_geopoly.bbox_coords polygon )
              | None ->
                  bad
                    (Printf.sprintf
                       "sqlite export geopoly table %s: \
                        _shape does not contain a valid \
                        polygon"
                       name)
            else
              ( WBlob bytes,
                match Duck_geopoly.parse_blob bytes with
                | Some polygon ->
                    Duck_geopoly.bbox_coords polygon
                | None -> (0.0, 0.0, 0.0, 0.0) )
        | Duck_db.Null | Duck_db.Int _ ->
            bad
              (Printf.sprintf
                 "sqlite export geopoly table %s: _shape \
                  does not contain a valid polygon"
                 name)
      in
      let entries =
        List.mapi
          (fun i cells ->
            match cells with
            | shape_cell :: aux_cells ->
                let shape, (mnx, mxx, mny, mxy) =
                  shape_of_cell shape_cell
                in
                let numeric = [ mnx; mxx; mny; mxy ] in
                ( Int64.of_int (i + 1),
                  List.map (fun f -> Float f) numeric,
                  numeric,
                  shape
                  :: List.map (value_of_cell blob_cells)
                       aux_cells )
            | [] ->
                bad
                  ("sqlite export geopoly table " ^ name
                   ^ ": row with no _shape cell"))
          rows
      in
      total_rows := !total_rows + List.length entries;
      geopoly_shadow_tables :=
        !geopoly_shadow_tables
        + rtree_emit ps add_schema_row name
            { rt_i32 = false;
              rt_id_column = "rowid";
              rt_coord_columns = [ "x0"; "x1"; "y0"; "y1" ];
              rt_aux_columns =
                "_shape" :: decl.gp_aux_columns }
            ~create_sql:(geopoly_create_sql name decl)
            entries
    in
    let emit_fts_table name spec =
      check_name "table" name;
      if
        String.length name >= 7
        && lowercase (String.sub name 0 7) = "sqlite_"
      then
        bad
          ("sqlite export refuses reserved table name: "
           ^ name);
      List.iter
        (fun (cname, _) -> check_name "column" cname)
        spec.wf_columns;
      let rows_of tname =
        match Duck_db.select_all_classified db tname with
        | Ok rows -> rows
        | Error e -> bad_classified e
      in
      let tokenize_value unindexed value =
        if unindexed then []
        else if spec.wf_pretokenized then
          match value with
          | WNull -> []
          | WInt i -> [ Int64.to_string i ]
          | WFloat f -> [ sqlite_float_text f ]
          | WText s | WBlob s ->
              List.filter
                (fun token -> token <> "")
                (String.split_on_char ' ' s)
        else
          match value with
          | WNull -> []
          | WInt i -> fts_tokenize spec (Int64.to_string i)
          | WFloat f ->
              fts_tokenize spec (sqlite_float_text f)
          | WText s | WBlob s -> fts_tokenize spec s
      in
      let docs, content_rows =
        match spec.wf_content with
        | Wfts_contentful | Wfts_contentless _ ->
            let rows = rows_of name in
            let docs =
              List.mapi
                (fun i cells ->
                  ( Int64.of_int (i + 1),
                    List.map2
                      (fun (_, unindexed) cell ->
                        tokenize_value unindexed
                          (value_of_cell (ref 0) cell))
                      spec.wf_columns cells ))
                rows
            in
            let content_rows =
              match spec.wf_content with
              | Wfts_contentful ->
                  Some
                    (List.map
                       (List.map
                          (value_of_cell blob_cells))
                       rows)
              | _ -> None
            in
            (docs, content_rows)
        | Wfts_external (content_table, rowid_column) ->
            let content_columns =
              columns_of content_table
            in
            let col_index cname =
              let rec go i = function
                | [] ->
                    bad
                      ("sqlite export fts5 column vanished: "
                       ^ cname)
                | c :: _
                  when lowercase c = lowercase cname ->
                    i
                | _ :: rest -> go (i + 1) rest
              in
              go 0 content_columns
            in
            (* case-insensitive lookup (phase 79): the
               FTS declaration may spell the content
               table or its columns in a different case
               than wo_column_types declares them, and
               an exact miss would export an index
               tokenized pre-affinity against a content
               table stored post-affinity *)
            let decls =
              Option.value
                (assoc_ci content_table
                   options.wo_column_types)
                ~default:[]
            in
            let rows = rows_of content_table in
            let docs =
              List.mapi
                (fun i cells ->
                  let rowid =
                    match rowid_column with
                    | None -> Int64.of_int (i + 1)
                    | Some cname ->
                        (* affinity first (the exported
                           content row stores that value),
                           then the rebuild coercion, so
                           the exported index matches what
                           sqlite rebuild would build over
                           the exported content table
                           (phase 80) *)
                        let stored, _converted =
                          apply_affinity
                            (affinity_of_decl
                               (assoc_ci cname decls))
                            (value_of_cell (ref 0)
                               (List.nth cells
                                  (col_index cname)))
                        in
                        fts_rowid_of_write_value stored
                  in
                  let columns =
                    List.map
                      (fun (cname, unindexed) ->
                        let cell =
                          List.nth cells (col_index cname)
                        in
                        (* tokenize the stored value, as
                           sqlite's rebuild does: column
                           affinity first *)
                        let stored, _converted =
                          apply_affinity
                            (affinity_of_decl
                               (assoc_ci cname decls))
                            (value_of_cell (ref 0) cell)
                        in
                        tokenize_value unindexed stored)
                      spec.wf_columns
                  in
                  (rowid, columns))
                rows
            in
            (* stable sort: documents sharing a coerced
               rowid keep duck row order and both stay
               in the index (phase 135) *)
            ( List.sort
                (fun (a, _) (b, _) -> Int64.compare a b)
                docs,
              None )
      in
      total_rows := !total_rows + List.length docs;
      fts_shadow_tables :=
        !fts_shadow_tables
        + fts_emit ps add_schema_row name spec docs
            content_rows
    in
    List.iter
      (fun name ->
        match
          ( fts_spec_of name, rtree_spec_of name,
            geopoly_spec_of name )
        with
        | Some spec, _, _ -> emit_fts_table name spec
        | None, Some decl, _ -> emit_rtree_table name decl
        | None, None, Some decl ->
            emit_geopoly_table name decl
        | None, None, None -> begin
        check_name "table" name;
        if String.length name >= 7
           && lowercase (String.sub name 0 7) = "sqlite_"
        then
          bad
            ("sqlite export refuses reserved table name: " ^ name);
        let columns = columns_of name in
        if columns = [] then
          bad ("sqlite export refuses zero-column table: " ^ name);
        List.iter (check_name "column") columns;
        let lowered = List.map lowercase columns in
        if List.length (List.sort_uniq compare lowered)
           <> List.length lowered
        then
          bad
            ("sqlite export refuses duplicate column names in "
             ^ name);
        let decls =
          match List.assoc_opt name options.wo_column_types with
          | None -> []
          | Some ds ->
              List.map
                (fun (c, decl) ->
                  (c, validate_declared_type name c decl))
                ds
        in
        let col_decls =
          List.map (fun c -> List.assoc_opt c decls) columns
        in
        let affinities = List.map affinity_of_decl col_decls in
        let rows =
          match Duck_db.select_all_classified db name with
          | Ok rows -> rows
          | Error e -> bad_classified e
        in
        total_rows := !total_rows + List.length rows;
        (* stored values: duck cells under column affinity *)
        let value_rows =
          List.map
            (fun cells ->
              List.map2
                (fun aff cell ->
                  let value, converted =
                    apply_affinity aff
                      (value_of_cell blob_cells cell)
                  in
                  if converted then incr affinity_conversions;
                  value)
                affinities cells)
            rows
        in
        let col_index_of cname =
          let rec go i = function
            | [] ->
                bad
                  ("sqlite export column vanished: " ^ cname)
            | c :: _ when c = cname -> i
            | _ :: rest -> go (i + 1) rest
          in
          go 0 columns
        in
        let wor_pk =
          List.assoc_opt name options.wo_without_rowid
        in
        let tc = constraints_of name in
        (* key orders (phase 59), expanded to parallel the
           key columns *)
        let wor_order =
          match wor_pk with
          | None -> []
          | Some pk_columns ->
              expand_key_order
                (Option.value
                   (List.assoc_opt name
                      options.wo_without_rowid_order)
                   ~default:[])
                (List.length pk_columns)
        in
        let pk_order =
          expand_key_order tc.wtc_primary_key_order
            (List.length tc.wtc_primary_key)
        in
        (* a single INTEGER primary key aliases the rowid
           (phase 57); every other rowid key is an
           autoindex, a WITHOUT ROWID key is the table
           btree itself *)
        let integer_pk_column =
          match (wor_pk, tc.wtc_primary_key) with
          | None, [ c ] -> (
              match
                List.assoc_opt c
                  (List.combine columns col_decls)
              with
              | Some (Some decl)
                when String.uppercase_ascii decl = "INTEGER" ->
                  Some c
              | _ -> None)
          | _ -> None
        in
        (* DESC on the single INTEGER key makes it not the
           rowid alias (phase 59, sqlite's quirk): it gets
           a real autoindex and NULLs are allowed *)
        let desc_pk_column =
          match (integer_pk_column, pk_order) with
          | Some c, [ o ] when o.wko_desc -> Some c
          | _ -> None
        in
        let alias_column =
          match desc_pk_column with
          | Some _ -> None
          | None -> integer_pk_column
        in
        (* rowids, effective rows (logical values, alias
           column resolved) and stored rows (record
           values, alias slot NULL) *)
        let rowids, effective_rows, stored_rows =
          match alias_column with
          | None ->
              ( List.mapi
                  (fun i _ -> Int64.of_int (i + 1))
                  value_rows,
                value_rows, value_rows )
          | Some alias ->
              let alias_index = col_index_of alias in
              let seen = Hashtbl.create 64 in
              let max_rowid = ref None in
              let assign values =
                let rowid =
                  match List.nth values alias_index with
                  | WInt i -> i
                  | WNull -> (
                      match !max_rowid with
                      | None -> 1L
                      | Some m ->
                          if m = Int64.max_int then
                            bad
                              (Printf.sprintf
                                 "sqlite export refuses \
                                  NULL primary key %s.%s: \
                                  no rowid left to assign"
                                 name alias)
                          else Int64.succ m)
                  | _ ->
                      bad
                        (Printf.sprintf
                           "sqlite export refuses primary \
                            key %s.%s: datatype mismatch \
                            (INTEGER PRIMARY KEY holds \
                            integers only)"
                           name alias)
                in
                if Hashtbl.mem seen rowid then
                  bad
                    (Printf.sprintf
                       "sqlite export refuses duplicate \
                        primary key in table %s (%s)"
                       name alias);
                Hashtbl.replace seen rowid ();
                (match !max_rowid with
                 | Some m when m >= rowid -> ()
                 | _ -> max_rowid := Some rowid);
                rowid
              in
              let replace_at i v values =
                List.mapi
                  (fun j old -> if j = i then v else old)
                  values
              in
              let triples =
                List.map
                  (fun values ->
                    let rowid = assign values in
                    ( rowid,
                      replace_at alias_index (WInt rowid)
                        values,
                      replace_at alias_index WNull values ))
                  value_rows
              in
              ( List.map (fun (r, _, _) -> r) triples,
                List.map (fun (_, e, _) -> e) triples,
                List.map (fun (_, _, s) -> s) triples )
        in
        (* NOT NULL and CHECK over effective rows *)
        List.iter
          (fun cname ->
            let idx = col_index_of cname in
            if
              List.exists
                (fun values -> List.nth values idx = WNull)
                effective_rows
            then
              bad
                (Printf.sprintf
                   "sqlite export refuses NULL in NOT NULL \
                    column %s.%s"
                   name cname))
          tc.wtc_not_null;
        List.iter
          (fun ck ->
            List.iter
              (fun values ->
                let env =
                  List.map2
                    (fun c (aff, v) -> (c, (aff, v)))
                    columns
                    (List.combine affinities values)
                in
                let result =
                  fst (eval_check_expr "CHECK" name env ck.wc_expr)
                in
                if value_truth result = Some false then
                  bad
                    (Printf.sprintf
                       "sqlite export refuses row violating \
                        CHECK constraint %s on table %s"
                       (Option.value ck.wc_name
                          ~default:"(unnamed)")
                       name))
              effective_rows)
          tc.wtc_checks;
        (* rowid primary key uniqueness; NULL components
           never conflict (sqlite's historical quirk),
           the alias key was checked while assigning *)
        (match (wor_pk, alias_column, tc.wtc_primary_key) with
         | None, None, (_ :: _ as pk_columns) ->
             let pk_indexes = List.map col_index_of pk_columns in
             let keys =
               List.sort (compare_key_parts pk_order)
                 (List.map
                    (fun values ->
                      List.map (List.nth values) pk_indexes)
                    effective_rows)
             in
             let rec check_unique = function
               | k1 :: (k2 :: _ as rest) ->
                   if
                     compare_key_parts pk_order k1 k2 = 0
                     && not
                          (List.exists
                             (function
                               | WNull -> true | _ -> false)
                             k1)
                   then
                     bad
                       (Printf.sprintf
                          "sqlite export refuses duplicate \
                           primary key in table %s (%s)"
                          name
                          (String.concat ", " pk_columns));
                   check_unique rest
               | _ -> ()
             in
             check_unique keys
         | _ -> ());
        if List.mem name fk_tables then
          Hashtbl.replace retained_rows name
            (columns, affinities, effective_rows);
        if tc.wtc_autoincrement then begin
          seq_declared := true;
          (* seq = max(0, largest alias rowid); an empty
             table gets no sqlite_sequence row, exactly
             the state sqlite reaches inserting the
             snapshot rows (phase 58) *)
          match rowids with
          | [] -> ()
          | _ ->
              let seq =
                List.fold_left
                  (fun acc r -> if r > acc then r else acc)
                  0L rowids
              in
              seq_rows := (name, seq) :: !seq_rows
        end;
        let rootpage =
          match wor_pk with
          | None ->
              let payloads =
                List.sort
                  (fun (r1, _) (r2, _) -> Int64.compare r1 r2)
                  (List.map2
                     (fun rowid values ->
                       (rowid, record_of_values values))
                     rowids stored_rows)
              in
              build_btree ps ~root:None payloads
          | Some pk_columns ->
              (* WITHOUT ROWID (phase 56): index btree,
                 record = key columns first (key order),
                 then the other columns in table order;
                 key NOT NULL and unique on the stored
                 (post-affinity) values, as sqlite
                 enforces on insert *)
              let pk_indexes =
                List.map col_index_of pk_columns
              in
              let rest_indexes =
                List.filter_map
                  (fun (i, _) ->
                    if List.mem i pk_indexes then None
                    else Some i)
                  (List.mapi (fun i c -> (i, c)) columns)
              in
              let keyed =
                List.map
                  (fun values ->
                    let key =
                      List.map (List.nth values) pk_indexes
                    in
                    List.iter2
                      (fun cname v ->
                        if v = WNull then
                          bad
                            (Printf.sprintf
                               "sqlite export refuses NULL \
                                primary key component %s.%s \
                                in WITHOUT ROWID table"
                               name cname))
                      pk_columns key;
                    ( key,
                      record_of_values
                        (key
                         @ List.map (List.nth values)
                             rest_indexes) ))
                  value_rows
              in
              let sorted =
                List.sort
                  (fun (k1, _) (k2, _) ->
                    compare_key_parts wor_order k1 k2)
                  keyed
              in
              let rec check_unique = function
                | (k1, _) :: ((k2, _) :: _ as rest) ->
                    if compare_key_parts wor_order k1 k2 = 0
                    then
                      bad
                        (Printf.sprintf
                           "sqlite export refuses duplicate \
                            primary key in WITHOUT ROWID \
                            table %s (%s)"
                           name
                           (String.concat ", " pk_columns));
                    check_unique rest
                | _ -> ()
              in
              check_unique sorted;
              build_index_btree ps (List.map snd sorted)
        in
        let sql =
          let col_defs =
            List.map2
              (fun c decl ->
                let def =
                  quote_ident c
                  ^
                  match decl with
                  | None -> ""
                  | Some decl -> " " ^ decl
                in
                let def =
                  if alias_column = Some c then
                    def ^ " PRIMARY KEY"
                    ^ if tc.wtc_autoincrement then
                        " AUTOINCREMENT"
                      else ""
                  else if desc_pk_column = Some c then
                    (* column-level, as sqlite requires for
                       the non-alias DESC key (phase 59):
                       INTEGER [COLLATE x] PRIMARY KEY DESC *)
                    def
                    ^ (match pk_order with
                       | [ o ] -> (
                           match o.wko_collate with
                           | Wcol_binary -> ""
                           | Wcol_nocase -> " COLLATE NOCASE"
                           | Wcol_rtrim -> " COLLATE RTRIM")
                       | _ -> "")
                    ^ " PRIMARY KEY DESC"
                  else def
                in
                let def =
                  if List.mem c tc.wtc_not_null then
                    def ^ " NOT NULL"
                  else def
                in
                let def =
                  match List.assoc_opt c tc.wtc_defaults with
                  | None -> def
                  | Some d ->
                      def ^ " DEFAULT " ^ sql_default_literal d
                in
                (* a non-alias definition must not read as
                   an INTEGER PRIMARY KEY to the reader *)
                if
                  alias_column <> Some c
                  && desc_pk_column <> Some c
                then begin
                  let low = lowercase def in
                  if
                    contains_sub low "integer"
                    && contains_sub low "primary key"
                  then
                    bad
                      (Printf.sprintf
                         "sqlite export refuses column \
                          definition for %s.%s containing \
                          a reader-reserved phrase"
                         name c)
                end;
                guard_constraint_text name def;
                def)
              columns col_decls
          in
          let table_clauses =
            (match (wor_pk, alias_column, tc.wtc_primary_key)
             with
             | None, None, (_ :: _ as pk_columns)
               when desc_pk_column = None ->
                 [ Printf.sprintf "PRIMARY KEY (%s)"
                     (String.concat ", "
                        (List.map2 render_key_part pk_columns
                           pk_order)) ]
             | _ -> [])
            @ List.map
                (fun ck ->
                  (match ck.wc_name with
                   | Some n ->
                       "CONSTRAINT " ^ quote_ident n ^ " "
                   | None -> "")
                  ^ "CHECK ("
                  ^ render_check_expr ck.wc_expr ^ ")")
                tc.wtc_checks
            @ List.map
                (fun fk ->
                  let clause =
                    Printf.sprintf
                      "FOREIGN KEY (%s) REFERENCES %s (%s)"
                      (String.concat ", "
                         (List.map quote_ident fk.wfk_columns))
                      (quote_ident fk.wfk_ref_table)
                      (String.concat ", "
                         (List.map quote_ident
                            (resolved_ref_columns fk)))
                  in
                  let clause =
                    match render_fk_action fk.wfk_on_delete with
                    | None -> clause
                    | Some a -> clause ^ " ON DELETE " ^ a
                  in
                  let clause =
                    match render_fk_action fk.wfk_on_update with
                    | None -> clause
                    | Some a -> clause ^ " ON UPDATE " ^ a
                  in
                  (* phase 62: MATCH before DEFERRABLE, as
                     sqlite's grammar requires *)
                  let clause =
                    match render_fk_match fk.wfk_match with
                    | None -> clause
                    | Some m -> clause ^ " " ^ m
                  in
                  let clause =
                    match
                      render_fk_deferrable fk.wfk_deferrable
                    with
                    | None -> clause
                    | Some d -> clause ^ " " ^ d
                  in
                  guard_constraint_text name clause;
                  clause)
                tc.wtc_foreign_keys
          in
          let body =
            String.concat ", " (col_defs @ table_clauses)
          in
          match wor_pk with
          | None ->
              Printf.sprintf "CREATE TABLE %s (%s)"
                (quote_ident name) body
          | Some pk_columns ->
              Printf.sprintf
                "CREATE TABLE %s (%s, PRIMARY KEY (%s)) \
                 WITHOUT ROWID"
                (quote_ident name) body
                (String.concat ", "
                   (List.map2 render_key_part pk_columns
                      wor_order))
        in
        add_schema_row "table" name name rootpage (Some sql);
        (* rowid primary key autoindex (phase 57): real
           index btree, schema sql NULL, as sqlite stores
           it; the INTEGER alias key has none *)
        (match (wor_pk, alias_column, tc.wtc_primary_key) with
         | None, None, (_ :: _ as pk_columns) ->
             let pk_indexes = List.map col_index_of pk_columns in
             let entries =
               List.sort
                 (fun (k1, r1) (k2, r2) ->
                   let c = compare_key_parts pk_order k1 k2 in
                   if c <> 0 then c else Int64.compare r1 r2)
                 (List.map2
                    (fun rowid values ->
                      ( List.map (List.nth values) pk_indexes,
                        rowid ))
                    rowids effective_rows)
             in
             let autoindex_root =
               build_index_btree ps
                 (List.map
                    (fun (key, rowid) ->
                      record_of_values (key @ [ WInt rowid ]))
                    entries)
             in
             add_schema_row "index"
               ("sqlite_autoindex_" ^ name ^ "_1")
               name autoindex_root None
         | _ -> ());
        (* indexes on this table, in declaration order *)
        List.iter
          (fun ix ->
            if ix.wi_table = name then begin
              let col_index cname =
                let rec go i = function
                  | [] ->
                      bad
                        ("sqlite export index column vanished: "
                         ^ cname)
                  | c :: _ when c = cname -> i
                  | _ :: rest -> go (i + 1) rest
                in
                go 0 columns
              in
              let keys = index_keys ix in
              (* plain key columns (bare-column expressions
                 count, phase 60): a WITHOUT ROWID suffix
                 holds the primary-key columns not already
                 present as plain key parts *)
              let plain_key_columns =
                List.filter_map
                  (function
                    | Wik_column cname -> Some cname
                    | Wik_expr (Wc_column cname) -> Some cname
                    | Wik_expr _ -> None)
                  keys
              in
              (* entry suffix: the rowid, or -- on a
                 WITHOUT ROWID table (phase 56) -- the
                 primary-key columns not already indexed,
                 in key order, as sqlite stores them *)
              let suffix_indexes =
                match wor_pk with
                | None -> None
                | Some pk_columns ->
                    Some
                      (List.filter_map
                         (fun cname ->
                           if List.mem cname plain_key_columns
                           then None
                           else Some (col_index cname))
                         pk_columns)
              in
              (* the suffix carries the WITHOUT ROWID key's
                 own order (phase 59), as sqlite stores it;
                 a rowid suffix is plain ASC *)
              let suffix_orders =
                match wor_pk with
                | None -> [ asc_binary_key_order ]
                | Some pk_columns ->
                    List.filter_map
                      (fun (cname, o) ->
                        if List.mem cname plain_key_columns
                        then None
                        else Some o)
                      (List.combine pk_columns wor_order)
              in
              let index_order =
                expand_key_order ix.wi_order
                  (List.length keys)
              in
              (* partial index (phase 58): only rows whose
                 predicate is true enter the btree (false
                 and NULL are excluded, sqlite three-valued
                 logic); uniqueness below therefore judges
                 included rows only *)
              let included =
                match ix.wi_where with
                | None ->
                    List.combine rowids effective_rows
                | Some pred ->
                    List.filter
                      (fun (_, values) ->
                        let env =
                          List.map2
                            (fun c (aff, v) -> (c, (aff, v)))
                            columns
                            (List.combine affinities values)
                        in
                        value_truth
                          (fst
                             (eval_check_expr
                                "partial index WHERE" name env
                                pred))
                        = Some true)
                      (List.combine rowids effective_rows)
              in
              (* key values (phase 60): plain columns read
                 the effective row; expression parts are
                 evaluated on it with the CHECK evaluator,
                 so affinity, the rowid alias and sqlite
                 three-valued semantics match CHECK and
                 partial-index predicates *)
              let entries =
                List.map
                  (fun (rowid, values) ->
                    let env =
                      lazy
                        (List.map2
                           (fun c (aff, v) -> (c, (aff, v)))
                           columns
                           (List.combine affinities values))
                    in
                    ( List.map
                        (function
                          | Wik_column cname ->
                              List.nth values
                                (col_index cname)
                          | Wik_expr expr ->
                              fst
                                (eval_check_expr
                                   "expression index" name
                                   (Lazy.force env) expr))
                        keys,
                      match suffix_indexes with
                      | None -> [ WInt rowid ]
                      | Some idxs ->
                          List.map (List.nth values) idxs ))
                  included
              in
              let sorted =
                List.sort
                  (fun (k1, s1) (k2, s2) ->
                    let c =
                      compare_key_parts index_order k1 k2
                    in
                    if c <> 0 then c
                    else compare_key_parts suffix_orders s1 s2)
                  entries
              in
              if ix.wi_unique then begin
                let rec check_unique = function
                  | (k1, _) :: ((k2, _) :: _ as rest) ->
                      (* NULL components never conflict *)
                      if
                        compare_key_parts index_order k1 k2
                        = 0
                        && not
                              (List.exists
                                 (function
                                   | WNull -> true | _ -> false)
                                 k1)
                      then
                        bad
                          (Printf.sprintf
                             "sqlite export refuses duplicate \
                              values for unique index %s on %s"
                             ix.wi_name name);
                      check_unique rest
                  | _ -> ()
                in
                check_unique sorted
              end;
              let index_payloads =
                List.map
                  (fun (key, suffix) ->
                    record_of_values (key @ suffix))
                  sorted
              in
              let index_root =
                build_index_btree ps index_payloads
              in
              let index_sql =
                Printf.sprintf "CREATE %sINDEX %s ON %s (%s)%s"
                  (if ix.wi_unique then "UNIQUE " else "")
                  (quote_ident ix.wi_name) (quote_ident name)
                  (String.concat ", "
                     (List.map2 render_index_key_part keys
                        index_order))
                  (match ix.wi_where with
                   | None -> ""
                   | Some pred ->
                       " WHERE " ^ render_check_expr pred)
              in
              add_schema_row "index" ix.wi_name name index_root
                (Some index_sql)
            end)
          options.wo_indexes
        end)
      table_names;
    (* sqlite_sequence (phase 58): one shared table for
       every AUTOINCREMENT table, produced when any table
       declared AUTOINCREMENT even if all are empty (no
       sequence rows then), with the exact sql text sqlite
       writes.  A user table of this name is already
       refused as sqlite_-prefixed above.  Not counted in
       wr_tables / wr_rows, which count user tables. *)
    if !seq_declared then begin
      let payloads =
        List.mapi
          (fun i (tname, seq) ->
            ( Int64.of_int (i + 1),
              record_of_values
                [ value_of_cell blob_cells
                    (Duck_db.Text tname);
                  WInt seq ] ))
          (List.rev !seq_rows)
      in
      let seq_root = build_btree ps ~root:None payloads in
      add_schema_row "table" "sqlite_sequence"
        "sqlite_sequence" seq_root
        (Some "CREATE TABLE sqlite_sequence(name,seq)")
    end;
    (* foreign-key row check (phase 57), like
       foreign_key_check: a NULL child component passes
       (MATCH SIMPLE); otherwise the tuple, after the
       parent column's affinity is applied to each child
       value as sqlite compares, must exist among the
       parent key tuples.  Phase 62: MATCH FULL is
       judged by its standard meaning -- all-NULL
       passes, partial-NULL refuses by name even though
       sqlite itself would accept it (it enforces SIMPLE
       for every MATCH name) -- and DEFERRABLE does not
       relax the check: the exported state must satisfy
       the key outright. *)
    let fk_value_key = function
      | WNull -> "n"
      | WInt i -> "i" ^ Int64.to_string i
      | WFloat f ->
          if
            f = Float.trunc f
            && f > -9223372036854775808.0
            && f < 9223372036854775808.0
          then "i" ^ Int64.to_string (Int64.of_float f)
          else
            "f"
            ^ Int64.to_string
                (Int64.bits_of_float
                   (if f = 0.0 then 0.0 else f))
      | WText s -> "t" ^ string_of_int (String.length s) ^ ":" ^ s
      | WBlob s -> "b" ^ string_of_int (String.length s) ^ ":" ^ s
    in
    List.iter
      (fun (tname, tc) ->
        List.iter
          (fun fk ->
            let child_cols, _, child_rows =
              Hashtbl.find retained_rows tname
            in
            let parent_cols, parent_affs, parent_rows =
              Hashtbl.find retained_rows fk.wfk_ref_table
            in
            let index_of cols cname =
              let rec go i = function
                | [] ->
                    bad
                      ("sqlite export foreign key column \
                        vanished: " ^ cname)
                | c :: _ when c = cname -> i
                | _ :: rest -> go (i + 1) rest
              in
              go 0 cols
            in
            let child_indexes =
              List.map (index_of child_cols) fk.wfk_columns
            in
            let ref_columns = resolved_ref_columns fk in
            let parent_indexes =
              List.map (index_of parent_cols) ref_columns
            in
            let parent_affinities =
              List.map (List.nth parent_affs) parent_indexes
            in
            let parent_keys = Hashtbl.create 64 in
            List.iter
              (fun values ->
                let tuple =
                  List.map (List.nth values) parent_indexes
                in
                if
                  not
                    (List.exists
                       (function WNull -> true | _ -> false)
                       tuple)
                then
                  Hashtbl.replace parent_keys
                    (String.concat "\000"
                       (List.map fk_value_key tuple))
                    ())
              parent_rows;
            List.iter
              (fun values ->
                let tuple =
                  List.map (List.nth values) child_indexes
                in
                let nulls =
                  List.length
                    (List.filter
                       (function WNull -> true | _ -> false)
                       tuple)
                in
                if
                  fk.wfk_match = Wfk_match_full
                  && nulls > 0
                  && nulls < List.length tuple
                then
                  bad
                    (Printf.sprintf
                       "sqlite export refuses MATCH FULL \
                        foreign key violation on %s (%s) \
                        referencing %s (%s): partial-NULL \
                        child tuple (all components must \
                        be NULL or all non-NULL)"
                       tname
                       (String.concat ", " fk.wfk_columns)
                       fk.wfk_ref_table
                       (String.concat ", " ref_columns));
                if nulls = 0 then begin
                  let converted =
                    List.map2
                      (fun aff v ->
                        apply_left_affinity (Some aff) v)
                      parent_affinities tuple
                  in
                  let key =
                    String.concat "\000"
                      (List.map fk_value_key converted)
                  in
                  if not (Hashtbl.mem parent_keys key) then
                    bad
                      (Printf.sprintf
                         "sqlite export refuses foreign key \
                          violation on %s (%s) referencing \
                          %s (%s): no parent row"
                         tname
                         (String.concat ", " fk.wfk_columns)
                         fk.wfk_ref_table
                         (String.concat ", " ref_columns))
                end)
              child_rows)
          tc.wtc_foreign_keys)
      options.wo_constraints;
    let _schema_root =
      build_btree ps ~root:(Some 1) (List.rev !schema_rows)
    in
    let n_pages = ps.ps_next - 1 in
    (* database header on page 1 *)
    let page1 = ps_page ps 1 in
    Bytes.blit_string "SQLite format 3\000" 0 page1 0 16;
    put_u16 page1 16 write_page_size;
    Bytes.set page1 18 '\001'; (* write version: legacy *)
    Bytes.set page1 19 '\001'; (* read version: legacy *)
    Bytes.set page1 20 '\000'; (* reserved space *)
    Bytes.set page1 21 '\064'; (* max embedded payload fraction *)
    Bytes.set page1 22 '\032'; (* min embedded payload fraction *)
    Bytes.set page1 23 '\032'; (* leaf payload fraction *)
    put_u32 page1 24 1; (* file change counter *)
    put_u32 page1 28 n_pages; (* database size in pages *)
    put_u32 page1 32 0; (* first freelist trunk page *)
    put_u32 page1 36 0; (* freelist pages *)
    put_u32 page1 40 1; (* schema cookie *)
    put_u32 page1 44 4; (* schema format *)
    put_u32 page1 48 0; (* default page cache size *)
    put_u32 page1 52 0; (* largest root (autovacuum) *)
    put_u32 page1 56 1; (* text encoding: UTF-8 *)
    put_u32 page1 60 0; (* user version *)
    put_u32 page1 64 0; (* incremental vacuum *)
    put_u32 page1 68 0; (* application id *)
    (* 72..92 reserved, already zero *)
    put_u32 page1 92 1; (* version-valid-for number *)
    put_u32 page1 96 0; (* SQLITE_VERSION_NUMBER: not sqlite *)
    (* assemble + atomic write *)
    let buf = Buffer.create (n_pages * write_page_size) in
    for pgno = 1 to n_pages do
      Buffer.add_bytes buf (ps_page ps pgno)
    done;
    (* phase 217: unique temp name -- the predictable
       [<path>.tmp-<pid>] could be pre-planted (symlink
       or plain file) to make every export fail EEXIST *)
    let tmp = ref None in
    (try
       let rec open_tmp attempt =
         if attempt <= 0 then
           raise
             (Unix.Unix_error (Unix.EEXIST, "export temp", path));
         let name =
           Printf.sprintf "%s.tmp.%d.%d.%d" path
             (Unix.getpid ()) attempt
             (int_of_float (Unix.gettimeofday () *. 1e6)
              land 0xffffff)
         in
         match
           Unix.openfile name
             [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ]
             0o600
         with
         | fd -> (name, fd)
         | exception Unix.Unix_error (Unix.EEXIST, _, _) ->
             open_tmp (attempt - 1)
       in
       let tmp_name, fd = open_tmp 100 in
       tmp := Some tmp_name;
       Fun.protect
         ~finally:(fun () -> Unix.close fd)
         (fun () ->
           let data = Buffer.contents buf in
           let rec write_all off =
             if off < String.length data then begin
               let w =
                 Unix.write_substring fd data off
                   (String.length data - off)
               in
               write_all (off + w)
             end
           in
           write_all 0;
           (try Unix.fchmod fd 0o600
            with Unix.Unix_error _ -> ());
           Unix.fsync fd);
       Unix.rename tmp_name path;
       tmp := None;
       (* phase 193 fsync audit: the file bytes were
          fsynced but the rename was not -- a power cut
          could resurrect the previous export (or none).
          Best-effort directory fsync, the Duck_db
          [fsync_dir] shape; platforms that cannot open
          a directory (Windows) skip it. *)
       (try
          let dfd =
            Unix.openfile (Filename.dirname path)
              [ Unix.O_RDONLY ] 0
          in
          Fun.protect
            ~finally:(fun () -> Unix.close dfd)
            (fun () -> Unix.fsync dfd)
        with Unix.Unix_error _ -> ())
     with e ->
       (match !tmp with
        | Some t ->
            (try Unix.unlink t with Unix.Unix_error _ -> ())
        | None -> ());
       raise e);
    Ok
      { wr_tables =
          List.length table_names + !fts_shadow_tables
          + !rtree_shadow_tables + !geopoly_shadow_tables;
        wr_rows = !total_rows;
        wr_pages = n_pages;
        wr_blob_cells = !blob_cells;
        wr_indexes = List.length options.wo_indexes;
        wr_affinity_conversions = !affinity_conversions;
        wr_without_rowid =
          List.length options.wo_without_rowid;
        wr_constraints =
          List.fold_left
            (fun acc (_, tc) ->
              acc
              + (if tc.wtc_primary_key = [] then 0 else 1)
              + List.length tc.wtc_not_null
              + List.length tc.wtc_defaults
              + List.length tc.wtc_checks
              + List.length tc.wtc_foreign_keys
              + if tc.wtc_autoincrement then 1 else 0)
            0 options.wo_constraints;
        wr_partial_indexes =
          List.length
            (List.filter
               (fun ix -> ix.wi_where <> None)
               options.wo_indexes);
        wr_key_order_parts =
          (let count orders =
            List.length
              (List.filter
                 (fun o -> not (key_order_is_default o))
                 orders)
          in
          List.fold_left
            (fun acc ix -> acc + count ix.wi_order)
            0 options.wo_indexes
          + List.fold_left
              (fun acc (_, tc) ->
                acc + count tc.wtc_primary_key_order)
              0 options.wo_constraints
          + List.fold_left
              (fun acc (_, orders) -> acc + count orders)
              0 options.wo_without_rowid_order);
        wr_expression_indexes =
          List.length
            (List.filter
               (fun ix ->
                 List.exists
                   (function
                     | Wik_expr _ -> true
                     | Wik_column _ -> false)
                   ix.wi_keys)
               options.wo_indexes);
        wr_expression_parts =
          List.fold_left
            (fun acc ix ->
              acc
              + List.length
                  (List.filter
                     (function
                       | Wik_expr _ -> true
                       | Wik_column _ -> false)
                     ix.wi_keys))
            0 options.wo_indexes;
        wr_match_full_fks =
          List.fold_left
            (fun acc (_, tc) ->
              acc
              + List.length
                  (List.filter
                     (fun fk ->
                       fk.wfk_match = Wfk_match_full)
                     tc.wtc_foreign_keys))
            0 options.wo_constraints;
        wr_deferrable_fks =
          List.fold_left
            (fun acc (_, tc) ->
              acc
              + List.length
                  (List.filter
                     (fun fk ->
                       fk.wfk_deferrable
                       <> Wfk_not_deferrable)
                     tc.wtc_foreign_keys))
            0 options.wo_constraints;
        wr_fts5_tables = List.length options.wo_fts5;
        wr_rtree_tables = List.length options.wo_rtree;
        wr_geopoly_tables =
          List.length options.wo_geopoly }
  with
  | Bad e -> Error e
  | Sys_error msg ->
      Error (Duck_db.classified Duck_db.Io_error msg)
  | Unix.Unix_error (e, _, _) ->
      Error
        (Duck_db.classified Duck_db.Io_error
           (Unix.error_message e))

let write_sqlite_file_with_options_classified db options
    path =
  match Duck_db.validate_write_path ~headroom:27 path with
  | Error _ as e -> e
  | Ok () ->
      Duck_db.with_lock db (fun () ->
          write_sqlite_file_with_options_classified_core db
            options path)

let write_sqlite_file_with_options db options path =
  Result.map_error Duck_db.classified_error_to_string
    (write_sqlite_file_with_options_classified db options
       path)

(* phase-54 entry point: no declared types, no indexes;
   output byte-for-byte as before phase 55 *)
let write_sqlite_file_classified db path =
  write_sqlite_file_with_options_classified db
    no_write_options path

let write_sqlite_file db path =
  Result.map_error Duck_db.classified_error_to_string
    (write_sqlite_file_classified db path)

(* ---- schema -> write_options derivation (phase 64) ----

   [import_to_duck] carries rows and column names into
   duck but no schema: declared types, indexes and
   constraints live only in the source file's
   sqlite_master text, and [write_sqlite_file_with_options]
   takes them from the caller.  For a stock-shaped
   database (33 tables / 38 indexes) hand-writing those
   options is not a round trip, so this derives them
   from the source schema: CREATE TABLE column types,
   PRIMARY KEY (column or table form, DESC / COLLATE
   key order), NOT NULL, literal DEFAULT, CHECK (the
   bounded expression AST the writer evaluates),
   FOREIGN KEY (actions, MATCH SIMPLE/FULL, DEFERRABLE
   forms), WITHOUT ROWID, AUTOINCREMENT, and CREATE
   [UNIQUE] INDEX (plain, expression, DESC / COLLATE
   and partial forms).  Column/table UNIQUE has no
   writer form (phase 57 bound), so it converts to a
   named unique index -- same uniqueness semantics,
   different schema shape -- and is listed in
   [sor_converted_uniques].  Autoindexes (sql NULL) are
   implied by the primary key / converted unique that
   created them and are not listed.

   Honest bounds, named in [sor_skipped] rather than
   silently dropped: virtual tables the writer does
   not produce, views and triggers (a skipped virtual
   table's shadow tables are ordinary tables and
   derive as such, while a rebuilt contentful/
   external FTS5 table's shadow tables are consumed
   by the import plan -- phase 65 shares
   [plan_virtual_tables] with [import_to_duck] -- and
   derive nothing, so the derived options never name a
   table the imported duck snapshot does not hold;
   phase 66 derives a writer FTS5 spec for the
   rebuilt table itself when its declaration is in
   the produced subset -- unicode61/ascii/trigram
   tokenizers, optional porter, prefix indexes,
   detail modes,
   columnsize, UNINDEXED columns -- so it exports as
   a virtual table again with a synthesized index,
   and names the unsupported option otherwise, when
   the logical table exports as an ordinary table as
   before.  Derivation is schema-level: an external
   plan [import_to_duck] later demotes over an
   unreadable content table keeps its shadows
   as ordinary duck tables, which then export plain,
   without derived types or constraints), sqlite-internal tables
   (sqlite_sequence is recreated by AUTOINCREMENT),
   column COLLATE outside a primary key, generated
   columns (exported as plain columns holding the
   imported values -- NULL for VIRTUAL), expression
   defaults, STRICT, MATCH PARTIAL and unknown MATCH
   names (the foreign key is dropped, not weakened),
   CHECK / partial-index / expression-index
   expressions outside the writer AST (subqueries,
   CASE, concatenation, other functions), indexes or
   foreign keys naming a table that did not derive,
   and any declaration this parser cannot read.  A
   table whose parsed columns disagree with the
   reader's [ti_columns] derives no options at all:
   the writer keys options by exact duck column name,
   so a misparse must not misalign. *)

type schema_options_report = {
  sor_tables : int;
  sor_indexes : int; (* including converted uniques *)
  sor_unique_indexes : int;
  sor_partial_indexes : int;
  sor_foreign_keys : int;
  sor_checks : int;
  sor_converted_uniques : string list;
  sor_skipped : (string * string) list; (* object, reason *)
  (* FTS5 virtual tables derived for export (phase 66) *)
  sor_fts5_tables : int;
  (* rtree virtual tables derived for export (phase 69) *)
  sor_rtree_tables : int;
  (* geopoly virtual tables derived for export
     (phase 216) *)
  sor_geopoly_tables : int;
}

type dtok =
  | DIdent of string * bool (* name, was quoted *)
  | DString of string
  | DNumber of string
  | DBlob of string
  | DOp of string

let dtok_name = function
  | DIdent (name, _) -> name
  | DString s -> "'" ^ s ^ "'"
  | DNumber s -> s
  | DBlob _ -> "blob literal"
  | DOp s -> s

let derive_tokenize sql =
  let n = String.length sql in
  let toks = ref [] in
  let i = ref 0 in
  let is_alpha c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    || c = '_' || Char.code c >= 0x80
  in
  let is_alnum c = is_alpha c || (c >= '0' && c <= '9') in
  while !i < n do
    let c = sql.[!i] in
    if c = ' ' || c = '\t' || c = '\n' || c = '\r' then
      incr i
    else if c = '-' && !i + 1 < n && sql.[!i + 1] = '-'
    then
      while !i < n && sql.[!i] <> '\n' do
        incr i
      done
    else if c = '/' && !i + 1 < n && sql.[!i + 1] = '*'
    then begin
      i := !i + 2;
      while
        !i + 1 < n
        && not (sql.[!i] = '*' && sql.[!i + 1] = '/')
      do
        incr i
      done;
      i := min n (!i + 2)
    end
    else if c = '"' || c = '`' then begin
      let buf = Buffer.create 16 in
      incr i;
      let closed = ref false in
      while !i < n && not !closed do
        if sql.[!i] = c then
          if !i + 1 < n && sql.[!i + 1] = c then begin
            Buffer.add_char buf c;
            i := !i + 2
          end
          else begin
            closed := true;
            incr i
          end
        else begin
          Buffer.add_char buf sql.[!i];
          incr i
        end
      done;
      if not !closed then bad "unterminated quoted name";
      toks := DIdent (Buffer.contents buf, true) :: !toks
    end
    else if c = '[' then begin
      match String.index_from_opt sql !i ']' with
      | Some j ->
          toks :=
            DIdent (String.sub sql (!i + 1) (j - !i - 1), true)
            :: !toks;
          i := j + 1
      | None -> bad "unterminated [name]"
    end
    else if c = '\'' then begin
      let buf = Buffer.create 16 in
      incr i;
      let closed = ref false in
      while !i < n && not !closed do
        if sql.[!i] = '\'' then
          if !i + 1 < n && sql.[!i + 1] = '\'' then begin
            Buffer.add_char buf '\'';
            i := !i + 2
          end
          else begin
            closed := true;
            incr i
          end
        else begin
          Buffer.add_char buf sql.[!i];
          incr i
        end
      done;
      if not !closed then bad "unterminated string literal";
      toks := DString (Buffer.contents buf) :: !toks
    end
    else if
      (c = 'x' || c = 'X')
      && !i + 1 < n
      && sql.[!i + 1] = '\''
    then begin
      match String.index_from_opt sql (!i + 2) '\'' with
      | Some j ->
          let hex = String.sub sql (!i + 2) (j - !i - 2) in
          if String.length hex mod 2 <> 0 then
            bad "odd-length blob literal";
          let bytes =
            String.init (String.length hex / 2) (fun k ->
                match
                  int_of_string_opt
                    ("0x" ^ String.sub hex (2 * k) 2)
                with
                | Some v -> Char.chr v
                | None -> bad "bad blob literal")
          in
          toks := DBlob bytes :: !toks;
          i := j + 1
      | None -> bad "unterminated blob literal"
    end
    else if
      (c >= '0' && c <= '9')
      || (c = '.' && !i + 1 < n
          && sql.[!i + 1] >= '0' && sql.[!i + 1] <= '9')
    then begin
      let start = !i in
      if
        c = '0' && !i + 1 < n
        && (sql.[!i + 1] = 'x' || sql.[!i + 1] = 'X')
      then begin
        i := !i + 2;
        while !i < n && is_alnum sql.[!i] do
          incr i
        done
      end
      else begin
        while
          !i < n
          && ((sql.[!i] >= '0' && sql.[!i] <= '9')
              || sql.[!i] = '.')
        do
          incr i
        done;
        if
          !i < n && (sql.[!i] = 'e' || sql.[!i] = 'E')
        then begin
          incr i;
          if
            !i < n && (sql.[!i] = '+' || sql.[!i] = '-')
          then incr i;
          while
            !i < n && sql.[!i] >= '0' && sql.[!i] <= '9'
          do
            incr i
          done
        end
      end;
      toks :=
        DNumber (String.sub sql start (!i - start)) :: !toks
    end
    else if is_alpha c then begin
      let start = !i in
      while !i < n && is_alnum sql.[!i] do
        incr i
      done;
      toks :=
        DIdent (String.sub sql start (!i - start), false)
        :: !toks
    end
    else if
      !i + 1 < n
      && List.mem
           (String.sub sql !i 2)
           [ "<="; ">="; "<>"; "!="; "||"; "==" ]
    then begin
      toks := DOp (String.sub sql !i 2) :: !toks;
      i := !i + 2
    end
    else begin
      toks := DOp (String.make 1 c) :: !toks;
      incr i
    end
  done;
  Array.of_list (List.rev !toks)

type dparser = { dtoks : dtok array; mutable dpos : int }

let dpeek p =
  if p.dpos < Array.length p.dtoks then Some p.dtoks.(p.dpos)
  else None

let dnext p =
  match dpeek p with
  | Some tok ->
      p.dpos <- p.dpos + 1;
      tok
  | None -> bad "unexpected end of declaration"

let dkeyword p word =
  match dpeek p with
  | Some (DIdent (name, false)) ->
      lowercase name = word
  | _ -> false

let deat_keyword p word =
  if dkeyword p word then begin
    p.dpos <- p.dpos + 1;
    true
  end
  else false

let dexpect_keyword p word =
  if not (deat_keyword p word) then
    bad ("expected " ^ word)

let dname p =
  match dnext p with
  | DIdent (name, _) -> name
  (* sqlite accepts single-quoted names in DDL (the
     FTS5 shadow tables are declared that way) *)
  | DString name -> name
  | tok -> bad ("expected a name, got " ^ dtok_name tok)

let d_op p op =
  match dpeek p with
  | Some (DOp o) -> o = op
  | _ -> false

let deat_op p op =
  if d_op p op then begin
    p.dpos <- p.dpos + 1;
    true
  end
  else false

let dexpect_op p op =
  if not (deat_op p op) then bad ("expected " ^ op)

(* tokens between the '(' at the cursor and its match,
   cursor left past the ')' *)
let dparen_group p =
  dexpect_op p "(";
  let start = p.dpos in
  let depth = ref 1 in
  while !depth > 0 do
    match dnext p with
    | DOp "(" -> incr depth
    | DOp ")" -> decr depth
    | _ -> ()
  done;
  Array.sub p.dtoks start (p.dpos - start - 1)

let dsplit_commas toks =
  let parts = ref [] in
  let depth = ref 0 in
  let start = ref 0 in
  Array.iteri
    (fun i tok ->
      match tok with
      | DOp "(" -> incr depth
      | DOp ")" -> decr depth
      | DOp "," when !depth = 0 ->
          parts :=
            Array.sub toks !start (i - !start) :: !parts;
          start := i + 1
      | _ -> ())
    toks;
  parts :=
    Array.sub toks !start (Array.length toks - !start)
    :: !parts;
  List.rev !parts
    |> List.filter (fun part -> Array.length part > 0)

let dsubparser toks = { dtoks = toks; dpos = 0 }

let dat_end p = p.dpos >= Array.length p.dtoks

(* literal token -> writer DEFAULT / CHECK literal;
   [None] for a non-literal *)
let dliteral_of_tok = function
  | DString s -> Some (`Text s)
  | DBlob s -> Some (`Blob s)
  | DNumber s -> (
      match Int64.of_string_opt s with
      | Some v -> Some (`Int v)
      | None -> (
          match float_of_string_opt s with
          | Some f -> Some (`Real f)
          | None -> None))
  | DIdent (name, false) -> (
      match lowercase name with
      | "null" -> Some `Null
      | "true" -> Some `True
      | "false" -> Some `False
      | "current_time" -> Some `Current_time
      | "current_date" -> Some `Current_date
      | "current_timestamp" -> Some `Current_timestamp
      | _ -> None)
  | _ -> None

let dcheck_literal = function
  | `Text s -> Wc_text s
  | `Blob s -> Wc_blob s
  | `Int v -> Wc_int v
  | `Real f -> Wc_real f
  | `Null -> Wc_null
  | `True -> Wc_true
  | `False -> Wc_false
  | `Current_time | `Current_date | `Current_timestamp ->
      bad "CURRENT_* literal outside DEFAULT"

let ddefault_literal = function
  | `Text s -> Wd_text s
  | `Blob s -> Wd_blob s
  | `Int v -> Wd_int v
  | `Real f -> Wd_real f
  | `Null -> Wd_null
  | `True -> Wd_true
  | `False -> Wd_false
  | `Current_time -> Wd_current_time
  | `Current_date -> Wd_current_date
  | `Current_timestamp -> Wd_current_timestamp

(* Bounded expression -> writer CHECK AST.  [table] and
   [columns] resolve (possibly qualified) column
   references; anything outside the AST raises [Bad]
   and the caller names the skipped constraint. *)
let rec dexpr p table columns = dexpr_or p table columns

and dexpr_or p table columns =
  let left = dexpr_and p table columns in
  if deat_keyword p "or" then
    Wc_or (left, dexpr_or p table columns)
  else left

and dexpr_and p table columns =
  let left = dexpr_not p table columns in
  if deat_keyword p "and" then
    Wc_and (left, dexpr_and p table columns)
  else left

and dexpr_not p table columns =
  if deat_keyword p "not" then
    Wc_not (dexpr_not p table columns)
  else dexpr_compare p table columns

and dexpr_compare p table columns =
  let left = dexpr_add p table columns in
  let negated =
    if dkeyword p "not" then begin
      (* NOT BETWEEN / NOT IN / NOT LIKE only *)
      let save = p.dpos in
      p.dpos <- p.dpos + 1;
      if
        dkeyword p "between" || dkeyword p "in"
        || dkeyword p "like"
      then true
      else begin
        p.dpos <- save;
        false
      end
    end
    else false
  in
  if deat_keyword p "is" then begin
    let is_not = deat_keyword p "not" in
    if deat_keyword p "null" then
      if is_not then Wc_is_not_null left
      else Wc_is_null left
    else
      Wc_compare
        ( (if is_not then Wc_is_not else Wc_is),
          left,
          dexpr_add p table columns )
  end
  else if deat_keyword p "between" then begin
    let lo = dexpr_add p table columns in
    dexpect_keyword p "and";
    let hi = dexpr_add p table columns in
    Wc_between (negated, left, lo, hi)
  end
  else if deat_keyword p "in" then begin
    let inner = dparen_group p in
    let items =
      List.map
        (fun part ->
          let sub = dsubparser part in
          let e = dexpr sub table columns in
          if not (dat_end sub) then
            bad "trailing tokens in IN list";
          e)
        (dsplit_commas inner)
    in
    Wc_in (negated, left, items)
  end
  else if deat_keyword p "like" then
    Wc_like (negated, left, dexpr_add p table columns)
  else
    match dpeek p with
    | Some (DOp op)
      when List.mem op
             [ "="; "=="; "!="; "<>"; "<"; "<="; ">"; ">=" ]
      ->
        p.dpos <- p.dpos + 1;
        let cmp =
          match op with
          | "=" | "==" -> Wc_eq
          | "!=" | "<>" -> Wc_ne
          | "<" -> Wc_lt
          | "<=" -> Wc_le
          | ">" -> Wc_gt
          | _ -> Wc_ge
        in
        Wc_compare (cmp, left, dexpr_add p table columns)
    | _ ->
        if negated then bad "NOT before non-comparison";
        left

and dexpr_add p table columns =
  let left = dexpr_mul p table columns in
  if deat_op p "+" then
    Wc_add (left, dexpr_add p table columns)
  else if deat_op p "-" then
    Wc_sub (left, dexpr_add p table columns)
  else left

and dexpr_mul p table columns =
  let left = dexpr_unary p table columns in
  if deat_op p "*" then
    Wc_mul (left, dexpr_mul p table columns)
  else if deat_op p "/" then
    Wc_div (left, dexpr_mul p table columns)
  else if deat_op p "%" then
    Wc_mod (left, dexpr_mul p table columns)
  else left

and dexpr_unary p table columns =
  if deat_op p "-" then
    match dpeek p with
    | Some (DNumber _) -> (
        match dliteral_of_tok (dnext p) with
        | Some (`Int v) -> Wc_int (Int64.neg v)
        | Some (`Real f) -> Wc_real (-.f)
        | _ -> bad "bad negated literal")
    | _ -> Wc_neg (dexpr_unary p table columns)
  else if deat_op p "+" then dexpr_unary p table columns
  else dexpr_primary p table columns

and dexpr_primary p table columns =
  match dpeek p with
  | Some (DOp "(") ->
      let inner = dparen_group p in
      let sub = dsubparser inner in
      let e = dexpr sub table columns in
      if not (dat_end sub) then
        bad "trailing tokens in parenthesized expression";
      e
  | Some (DIdent (name, quoted)) -> (
      let low = lowercase name in
      match
        if quoted then None
        else dliteral_of_tok (DIdent (name, false))
      with
      | Some lit ->
          p.dpos <- p.dpos + 1;
          dcheck_literal lit
      | None ->
          p.dpos <- p.dpos + 1;
          if deat_op p "(" then begin
            (* function call: rewind into the group *)
            p.dpos <- p.dpos - 1;
            let inner = dparen_group p in
            let args =
              if Array.length inner = 0 then []
              else
                List.map
                  (fun part ->
                    let sub = dsubparser part in
                    let e = dexpr sub table columns in
                    if not (dat_end sub) then
                      bad "trailing tokens in function argument";
                    e)
                  (dsplit_commas inner)
            in
            match (low, args) with
            | "abs", [ a ] -> Wc_abs a
            | "length", [ a ] -> Wc_length a
            | "lower", [ a ] -> Wc_lower a
            | "upper", [ a ] -> Wc_upper a
            | "typeof", [ a ] -> Wc_typeof a
            | "coalesce", _ :: _ -> Wc_coalesce args
            | "ifnull", [ a; b ] -> Wc_ifnull (a, b)
            | "nullif", [ a; b ] -> Wc_nullif (a, b)
            | _ ->
                bad
                  ("function outside writer AST: " ^ name)
          end
          else if deat_op p "." then begin
            let column = dname p in
            if lowercase name <> lowercase table then
              bad
                ("qualified column of another table: "
                 ^ name ^ "." ^ column);
            dcolumn_ref column columns
          end
          else dcolumn_ref name columns)
  | Some tok -> (
      match dliteral_of_tok tok with
      | Some lit ->
          p.dpos <- p.dpos + 1;
          dcheck_literal lit
      | None ->
          bad
            ("expression outside writer AST at "
             ^ dtok_name tok))
  | None -> bad "unexpected end of expression"

and dcolumn_ref name columns =
  match
    List.find_opt
      (fun c -> lowercase c = lowercase name)
      columns
  with
  | Some column -> Wc_column column
  | None -> bad ("unknown column in expression: " ^ name)

let dexpr_full toks table columns =
  let p = dsubparser toks in
  let e = dexpr p table columns in
  if not (dat_end p) then
    bad
      ("trailing tokens in expression at "
       ^ dtok_name p.dtoks.(p.dpos));
  e

(* one key part: column-or-expression [COLLATE x]
   [ASC|DESC]; returns key, order *)
let dkey_part toks table columns =
  let p = dsubparser toks in
  let key =
    match toks with
    | [| DIdent (name, _) |] -> (
        p.dpos <- 1;
        match dcolumn_ref name columns with
        | Wc_column column -> Wik_column column
        | _ -> assert false)
    | _ -> (
        (* try plain column with trailing order words by
           parsing an expression and checking its shape;
           COLLATE / DESC / ASC stop the expression *)
        match dexpr p table columns with
        | Wc_column column -> Wik_column column
        | e -> Wik_expr e)
  in
  let collate = ref Wcol_binary in
  let desc = ref false in
  let rec tail () =
    if deat_keyword p "collate" then begin
      let name = lowercase (dname p) in
      collate :=
        (match name with
         | "binary" -> Wcol_binary
         | "nocase" -> Wcol_nocase
         | "rtrim" -> Wcol_rtrim
         | _ -> bad ("unknown collation: " ^ name));
      tail ()
    end
    else if deat_keyword p "desc" then begin
      desc := true;
      tail ()
    end
    else if deat_keyword p "asc" then tail ()
    else if deat_keyword p "nulls" then
      bad "NULLS FIRST/LAST key order not produced"
  in
  tail ();
  if not (dat_end p) then
    bad
      ("trailing tokens in key part at "
       ^ dtok_name p.dtoks.(p.dpos));
  (key, { wko_desc = !desc; wko_collate = !collate })

let dkey_parts toks table columns =
  List.map
    (fun part -> dkey_part part table columns)
    (dsplit_commas toks)

let dplain_key_columns keys =
  List.map
    (function
      | Wik_column column -> column
      | Wik_expr _ ->
          bad "expression where plain columns required")
    keys

let dorder_list orders =
  if
    List.for_all
      (fun o -> o = asc_binary_key_order)
      orders
  then []
  else orders

(* REFERENCES tail shared by column and table foreign
   keys; cursor is just past REFERENCES <table> *)
let dfk_tail p columns ref_table =
  let ref_columns =
    if d_op p "(" then
      dparen_group p |> dsplit_commas
      |> List.map (fun part ->
             match part with
             | [| DIdent (name, _) |] -> name
             | _ -> bad "bad referenced column list")
    else []
  in
  let on_delete = ref Wfk_no_action in
  let on_update = ref Wfk_no_action in
  let match_ = ref Wfk_match_simple in
  let deferrable = ref Wfk_not_deferrable in
  let action () =
    if deat_keyword p "cascade" then Wfk_cascade
    else if deat_keyword p "restrict" then Wfk_restrict
    else if deat_keyword p "set" then
      if deat_keyword p "null" then Wfk_set_null
      else if deat_keyword p "default" then Wfk_set_default
      else bad "bad SET action"
    else if deat_keyword p "no" then begin
      dexpect_keyword p "action";
      Wfk_no_action
    end
    else bad "bad foreign key action"
  in
  let rec loop () =
    if deat_keyword p "on" then begin
      if deat_keyword p "delete" then
        on_delete := action ()
      else if deat_keyword p "update" then
        on_update := action ()
      else bad "ON without DELETE/UPDATE";
      loop ()
    end
    else if deat_keyword p "match" then begin
      let name = lowercase (dname p) in
      (match name with
       | "simple" -> match_ := Wfk_match_simple
       | "full" -> match_ := Wfk_match_full
       | _ ->
           bad
             ("MATCH " ^ name
              ^ " foreign key not produced"));
      loop ()
    end
    else if deat_keyword p "deferrable" then begin
      deferrable :=
        (if deat_keyword p "initially" then
           if deat_keyword p "deferred" then
             Wfk_deferrable_initially_deferred
           else if deat_keyword p "immediate" then
             Wfk_deferrable_initially_immediate
           else bad "bad INITIALLY clause"
         else Wfk_deferrable);
      loop ()
    end
    else if deat_keyword p "not" then begin
      dexpect_keyword p "deferrable";
      deferrable := Wfk_not_deferrable;
      loop ()
    end
  in
  loop ();
  { wfk_columns = columns;
    wfk_ref_table = ref_table;
    wfk_ref_columns = ref_columns;
    wfk_on_delete = !on_delete;
    wfk_on_update = !on_update;
    wfk_match = !match_;
    wfk_deferrable = !deferrable }

type dstate = {
  mutable ds_types :
    (string * (string * string) list) list;
  mutable ds_indexes : write_index list;
  mutable ds_wor : (string * string list) list;
  mutable ds_wor_order :
    (string * write_key_order list) list;
  mutable ds_constraints :
    (string * write_table_constraints) list;
  mutable ds_tables : string list;
  mutable ds_converted : string list;
  mutable ds_skipped : (string * string) list;
  mutable ds_index_names : string list;
  mutable ds_fts5 : (string * write_fts5) list;
  mutable ds_rtree : (string * write_rtree) list;
  mutable ds_geopoly : (string * geopoly_decl) list;
}

let dskip st object_ reason =
  st.ds_skipped <- (object_, reason) :: st.ds_skipped

let dunique_index_name st table columns =
  let base =
    table ^ "_" ^ String.concat "_" columns ^ "_unique_idx"
  in
  let rec fresh name k =
    if
      List.exists
        (fun other ->
          lowercase other = lowercase name)
        (st.ds_index_names @ st.ds_tables)
    then
      fresh (base ^ "_" ^ string_of_int k) (k + 1)
    else name
  in
  fresh base 2

let dadd_converted_unique st table keys orders =
  let columns = dplain_key_columns keys in
  let name = dunique_index_name st table columns in
  st.ds_index_names <- name :: st.ds_index_names;
  st.ds_indexes <-
    { wi_name = name;
      wi_table = table;
      wi_columns = columns;
      wi_unique = true;
      wi_where = None;
      wi_order = dorder_list orders;
      wi_keys = [] }
    :: st.ds_indexes;
  st.ds_converted <-
    (table ^ "(" ^ String.concat "," columns ^ ")")
    :: st.ds_converted

(* Derive one CREATE TABLE.  [ti] is the reader's view;
   parsed columns must agree with [ti.ti_columns]. *)
let dderive_table st ti =
  let table = ti.ti_name in
  let p = dsubparser (derive_tokenize ti.ti_sql) in
  dexpect_keyword p "create";
  ignore (deat_keyword p "temp");
  ignore (deat_keyword p "temporary");
  dexpect_keyword p "table";
  if deat_keyword p "if" then begin
    dexpect_keyword p "not";
    dexpect_keyword p "exists"
  end;
  let declared_name = dname p in
  if lowercase declared_name <> lowercase table then
    bad "declared table name disagrees with schema";
  let body = dparen_group p in
  let without_rowid = ref false in
  let strict = ref false in
  while not (dat_end p) do
    if deat_keyword p "without" then begin
      dexpect_keyword p "rowid";
      without_rowid := true
    end
    else if deat_keyword p "strict" then strict := true
    else if deat_op p "," then ()
    else
      bad
        ("unknown table tail at "
         ^ dtok_name (dnext p))
  done;
  if !strict then
    dskip st table
      "STRICT table exported without STRICT";
  let columns = ti.ti_columns in
  let types = ref [] in
  let parsed_columns = ref [] in
  let primary_key = ref [] in
  let primary_key_order = ref [] in
  let not_null = ref [] in
  let defaults = ref [] in
  let checks = ref [] in
  let foreign_keys = ref [] in
  let autoincrement = ref false in
  let column_collate = Hashtbl.create 4 in
  let constraint_keywords =
    [ "primary"; "not"; "null"; "unique"; "check";
      "default"; "collate"; "references"; "generated";
      "constraint"; "autoincrement"; "on"; "as" ]
  in
  let add_check name toks =
    try
      checks :=
        { wc_name = name;
          wc_expr = dexpr_full toks table columns }
        :: !checks
    with Bad { Duck_db.message = msg; _ } ->
      dskip st
        (table
         ^ (match name with
            | Some n -> "." ^ n
            | None -> ".check"))
        ("CHECK not derived: " ^ msg)
  in
  let add_fk fk_columns ref_table sub =
    try
      foreign_keys :=
        dfk_tail sub fk_columns ref_table :: !foreign_keys
    with Bad { Duck_db.message = msg; _ } ->
      dskip st table ("foreign key not derived: " ^ msg)
  in
  let derive_column item =
    let sub = dsubparser item in
    let column = dname sub in
    parsed_columns := column :: !parsed_columns;
    (* declared type: words and (n[,m]) up to the first
       constraint keyword *)
    let type_parts = ref [] in
    let rec read_type () =
      match dpeek sub with
      | Some (DIdent (word, false))
        when not
               (List.mem (lowercase word)
                  constraint_keywords) ->
          sub.dpos <- sub.dpos + 1;
          type_parts := word :: !type_parts;
          read_type ()
      | Some (DOp "(") ->
          let inner = dparen_group sub in
          let text =
            Array.to_list inner
            |> List.map dtok_name
            |> String.concat ""
          in
          type_parts := ("(" ^ text ^ ")") :: !type_parts;
          read_type ()
      | _ -> ()
    in
    read_type ();
    let declared_type =
      List.rev !type_parts
      |> List.fold_left
           (fun acc part ->
             if acc = "" then part
             else if part.[0] = '(' then acc ^ part
             else acc ^ " " ^ part)
           ""
    in
    if declared_type <> "" then
      types := (column, declared_type) :: !types;
    let rec constraints constraint_name =
      if dat_end sub then ()
      else if deat_keyword sub "constraint" then
        constraints (Some (dname sub))
      else if deat_keyword sub "primary" then begin
        dexpect_keyword sub "key";
        let desc = ref false in
        if deat_keyword sub "desc" then desc := true
        else ignore (deat_keyword sub "asc");
        if deat_keyword sub "on" then begin
          dexpect_keyword sub "conflict";
          ignore (dname sub)
        end;
        if deat_keyword sub "autoincrement" then
          autoincrement := true;
        primary_key := [ column ];
        primary_key_order :=
          [ { wko_desc = !desc;
              wko_collate =
                Option.value
                  (Hashtbl.find_opt column_collate column)
                  ~default:Wcol_binary } ];
        constraints None
      end
      else if deat_keyword sub "autoincrement" then begin
        autoincrement := true;
        constraints None
      end
      else if deat_keyword sub "not" then begin
        dexpect_keyword sub "null";
        if deat_keyword sub "on" then begin
          dexpect_keyword sub "conflict";
          ignore (dname sub)
        end;
        not_null := column :: !not_null;
        constraints None
      end
      else if deat_keyword sub "null" then
        constraints None
      else if deat_keyword sub "unique" then begin
        if deat_keyword sub "on" then begin
          dexpect_keyword sub "conflict";
          ignore (dname sub)
        end;
        dadd_converted_unique st table
          [ Wik_column column ]
          [ asc_binary_key_order ];
        constraints None
      end
      else if deat_keyword sub "default" then begin
        let literal =
          match dpeek sub with
          | Some (DOp "(") ->
              let inner = dparen_group sub in
              (match Array.to_list inner with
               | [ tok ] -> dliteral_of_tok tok
               | [ DOp "-"; DNumber _ as tok ] -> (
                   match dliteral_of_tok tok with
                   | Some (`Int v) -> Some (`Int (Int64.neg v))
                   | Some (`Real f) -> Some (`Real (-.f))
                   | other -> other)
               | [ DOp "+"; tok ] -> dliteral_of_tok tok
               | _ -> None)
          | Some (DOp "-") -> (
              sub.dpos <- sub.dpos + 1;
              match dpeek sub with
              | Some (DNumber _ as tok) ->
                  sub.dpos <- sub.dpos + 1;
                  (match dliteral_of_tok tok with
                   | Some (`Int v) ->
                       Some (`Int (Int64.neg v))
                   | Some (`Real f) -> Some (`Real (-.f))
                   | other -> other)
              | _ -> None)
          | Some tok ->
              sub.dpos <- sub.dpos + 1;
              dliteral_of_tok tok
          | None -> None
        in
        (match literal with
         | Some lit ->
             defaults :=
               (column, ddefault_literal lit) :: !defaults
         | None ->
             dskip st (table ^ "." ^ column)
               "expression DEFAULT not derived");
        constraints None
      end
      else if deat_keyword sub "references" then begin
        let ref_table = dname sub in
        add_fk [ column ] ref_table sub;
        constraints None
      end
      else if deat_keyword sub "check" then begin
        let inner = dparen_group sub in
        add_check constraint_name inner;
        constraints None
      end
      else if deat_keyword sub "collate" then begin
        let name = lowercase (dname sub) in
        (match name with
         | "binary" -> ()
         | "nocase" ->
             Hashtbl.replace column_collate column
               Wcol_nocase
         | "rtrim" ->
             Hashtbl.replace column_collate column
               Wcol_rtrim
         | _ ->
             dskip st (table ^ "." ^ column)
               ("unknown collation " ^ name));
        constraints None
      end
      else if
        deat_keyword sub "generated" || dkeyword sub "as"
      then begin
        ignore (deat_keyword sub "always");
        dexpect_keyword sub "as";
        ignore (dparen_group sub);
        let kind =
          if deat_keyword sub "stored" then "STORED"
          else if deat_keyword sub "virtual" then "VIRTUAL"
          else "VIRTUAL"
        in
        dskip st (table ^ "." ^ column)
          ("generated column (" ^ kind
           ^ ") exported as a plain column");
        constraints None
      end
      else if deat_keyword sub "on" then begin
        dexpect_keyword sub "conflict";
        ignore (dname sub);
        constraints None
      end
      else
        dskip st (table ^ "." ^ column)
          ("column constraint not derived at "
           ^ dtok_name (dnext sub))
    in
    constraints None;
    (* a column COLLATE only survives on a single-column
       primary key (as key order); anywhere else the
       writer has no column COLLATE *)
    (match Hashtbl.find_opt column_collate column with
     | Some collate when !primary_key = [ column ] ->
         (* COLLATE may follow PRIMARY KEY in the
            declaration; fold it into the key order *)
         primary_key_order :=
           List.map
             (fun o -> { o with wko_collate = collate })
             !primary_key_order
     | Some _ ->
         dskip st (table ^ "." ^ column)
           "column COLLATE not derived"
     | None -> ())
  in
  let derive_table_constraint item =
    let sub = dsubparser item in
    let constraint_name =
      if deat_keyword sub "constraint" then
        Some (dname sub)
      else None
    in
    if deat_keyword sub "primary" then begin
      dexpect_keyword sub "key";
      let parts =
        dkey_parts (dparen_group sub) table columns
      in
      primary_key := dplain_key_columns (List.map fst parts);
      primary_key_order := List.map snd parts
    end
    else if deat_keyword sub "unique" then begin
      let parts =
        dkey_parts (dparen_group sub) table columns
      in
      dadd_converted_unique st table (List.map fst parts)
        (List.map snd parts)
    end
    else if deat_keyword sub "foreign" then begin
      dexpect_keyword sub "key";
      let fk_columns =
        dparen_group sub |> dsplit_commas
        |> List.map (fun part ->
               match part with
               | [| DIdent (name, _) |] ->
                   (match dcolumn_ref name columns with
                    | Wc_column column -> column
                    | _ -> assert false)
               | _ -> bad "bad foreign key column list")
      in
      dexpect_keyword sub "references";
      let ref_table = dname sub in
      add_fk fk_columns ref_table sub
    end
    else if deat_keyword sub "check" then
      add_check constraint_name (dparen_group sub)
    else
      dskip st table
        ("table constraint not derived at "
         ^ dtok_name (dnext sub))
  in
  List.iter
    (fun item ->
      let first =
        match item.(0) with
        | DIdent (name, quoted) -> (lowercase name, quoted)
        | tok -> bad ("bad table body item at " ^ dtok_name tok)
      in
      match first with
      | ("constraint", false) | ("primary", false)
      | ("foreign", false) | ("unique", false)
      | ("check", false) | ("exclude", false) ->
          (* a quoted name is a column; an unquoted
             constraint keyword opens a table constraint
             only in constraint shape -- PRIMARY/FOREIGN
             need KEY, UNIQUE/CHECK need '(' *)
          let second =
            if Array.length item > 1 then
              match item.(1) with
              | DIdent (name, false) -> lowercase name
              | DOp "(" -> "("
              | _ -> ""
            else ""
          in
          let is_constraint =
            match (fst first, second) with
            | "constraint", _ -> true
            | "primary", "key" -> true
            | "foreign", "key" -> true
            | "unique", "(" -> true
            | "check", "(" -> true
            | "exclude", _ -> true
            | _ -> false
          in
          if is_constraint then
            derive_table_constraint item
          else derive_column item
      | _ -> derive_column item)
    (dsplit_commas body);
  let parsed = List.rev !parsed_columns in
  if
    List.map lowercase parsed <> List.map lowercase columns
  then
    bad
      "parsed columns disagree with reader columns";
  (* re-key parsed names to the reader's exact spelling *)
  let exact name =
    List.find
      (fun c -> lowercase c = lowercase name)
      columns
  in
  if !types <> [] then
    st.ds_types <-
      ( table,
        List.rev_map
          (fun (c, t) -> (exact c, t))
          !types )
      :: st.ds_types;
  let constraints =
    { wtc_primary_key =
        (if !without_rowid then []
         else List.map exact !primary_key);
      wtc_not_null =
        List.rev_map exact !not_null
        |> List.sort_uniq compare;
      wtc_defaults =
        List.rev_map
          (fun (c, d) -> (exact c, d))
          !defaults;
      wtc_checks = List.rev !checks;
      wtc_foreign_keys =
        List.rev_map
          (fun fk ->
            { fk with
              wfk_columns =
                List.map exact fk.wfk_columns })
          !foreign_keys;
      wtc_autoincrement = !autoincrement;
      wtc_primary_key_order =
        (if !without_rowid then []
         else dorder_list !primary_key_order) }
  in
  if !without_rowid then begin
    if !primary_key = [] then
      bad "WITHOUT ROWID table without a primary key";
    st.ds_wor <-
      (table, List.map exact !primary_key) :: st.ds_wor;
    let order = dorder_list !primary_key_order in
    if order <> [] then
      st.ds_wor_order <- (table, order) :: st.ds_wor_order
  end;
  if constraints <> no_write_table_constraints then
    st.ds_constraints <-
      (table, constraints) :: st.ds_constraints

let dderive_index st entry tables =
  let name = entry.se_name in
  let table = entry.se_table in
  match entry.se_sql with
  | None -> () (* autoindex: implied by PK / UNIQUE *)
  | Some sql ->
      if
        not
          (List.exists
             (fun (t, _) -> lowercase t = lowercase table)
             tables)
      then
        dskip st name
          ("index on table that did not derive: " ^ table)
      else begin
        let columns =
          List.assoc table tables
        in
        let p = dsubparser (derive_tokenize sql) in
        dexpect_keyword p "create";
        let unique = deat_keyword p "unique" in
        dexpect_keyword p "index";
        if deat_keyword p "if" then begin
          dexpect_keyword p "not";
          dexpect_keyword p "exists"
        end;
        let declared = dname p in
        if lowercase declared <> lowercase name then
          bad "declared index name disagrees with schema";
        dexpect_keyword p "on";
        let on_table = dname p in
        if lowercase on_table <> lowercase table then
          bad "index table disagrees with schema";
        let parts =
          dkey_parts (dparen_group p) table columns
        in
        let where =
          if deat_keyword p "where" then begin
            let rest =
              Array.sub p.dtoks p.dpos
                (Array.length p.dtoks - p.dpos)
            in
            p.dpos <- Array.length p.dtoks;
            Some (dexpr_full rest table columns)
          end
          else None
        in
        if not (dat_end p) then
          bad
            ("trailing tokens in index declaration at "
             ^ dtok_name p.dtoks.(p.dpos));
        let keys = List.map fst parts in
        let plain =
          List.for_all
            (function Wik_column _ -> true | _ -> false)
            keys
        in
        st.ds_index_names <- name :: st.ds_index_names;
        st.ds_indexes <-
          { wi_name = name;
            wi_table = table;
            wi_columns =
              (if plain then dplain_key_columns keys
               else []);
            wi_unique = unique;
            wi_where = where;
            wi_order = dorder_list (List.map snd parts);
            wi_keys = (if plain then [] else keys) }
          :: st.ds_indexes
      end

(* Phase 66: derive a writer FTS5 spec from a rebuilt
   virtual table's declaration.  Supported: unicode61
   (remove_diacritics 0/1/2, and phase 75
   categories/tokenchars/separators), ascii and
   (phase 68) trigram (case_sensitive 0/1,
   remove_diacritics 0/1/2, not case_sensitive 1 with
   diacritics removal) tokenizers, optionally
   porter-stemmed, prefix indexes, detail
   full/column/none, columnsize 0/1, UNINDEXED
   columns, contentful, external content and (phase
   67) contentless with or without
   contentless_delete -- the contentless spec is
   pretokenized, since the imported logical rows hold
   indexed terms.  Anything else (unknown or
   duplicate options, a categories entry or override
   character sqlite's constructor refuses) is named
   in the skip reason and the logical table exports
   as an ordinary table, as before phase 66. *)
let dderive_fts5_spec decl_columns options content =
  let unsupported reason = Error reason in
  let option_values name =
    List.filter_map
      (fun (k, v) -> if k = name then Some v else None)
      options
  in
  let known =
    [ "content"; "content_rowid"; "tokenize"; "prefix";
      "detail"; "columnsize"; "contentless_delete" ]
  in
  match
    List.find_opt
      (fun (k, _) -> not (List.mem k known))
      options
  with
  | Some (k, _) -> unsupported ("option " ^ k)
  | None -> (
      let single name =
        match option_values name with
        | [] -> Ok None
        | [ v ] -> Ok (Some v)
        | _ -> Error ("duplicate option " ^ name)
      in
      let ( let* ) = Result.bind in
      let* tokenize = single "tokenize" in
      let* prefix = single "prefix" in
      let* detail = single "detail" in
      let* columnsize = single "columnsize" in
      let* contentless_delete =
        single "contentless_delete"
      in
      let* () =
        match (content, contentless_delete) with
        | Wfts_contentless _, (None | Some ("0" | "1")) ->
            Ok ()
        | Wfts_contentless _, Some other ->
            unsupported
              ("contentless_delete=" ^ other)
        | _, Some _ ->
            unsupported
              "contentless_delete on a non-contentless \
               table"
        | _, None -> Ok ()
      in
      (* split a tokenize value into words, keeping
         quoted segments whole *)
      let split_words value =
        let n = String.length value in
        let words = ref [] in
        let i = ref 0 in
        while !i < n do
          while !i < n && is_ws value.[!i] do
            incr i
          done;
          if !i < n then begin
            let start = !i in
            (match value.[!i] with
             | ('\'' | '"') as q ->
                 incr i;
                 while !i < n && value.[!i] <> q do
                   incr i
                 done;
                 if !i < n then incr i
             | _ ->
                 while
                   !i < n && not (is_ws value.[!i])
                 do
                   incr i
                 done);
            words :=
              String.sub value start (!i - start) :: !words
          end
        done;
        List.rev !words
      in
      (* an argument value word: quoted segments lose
         their quotes (doubled quote unescaped), bare
         words stand; case is preserved, unlike the
         argument names, because categories entries
         and override characters are case-sensitive *)
      let unquote_word word =
        let n = String.length word in
        if
          n >= 2
          && (word.[0] = '\'' || word.[0] = '"')
          && word.[n - 1] = word.[0]
        then
          let q = word.[0] in
          let buf = Buffer.create n in
          let i = ref 1 in
          while !i < n - 1 do
            if
              word.[!i] = q
              && !i + 1 < n - 1
              && word.[!i + 1] = q
            then begin
              Buffer.add_char buf q;
              i := !i + 2
            end
            else begin
              Buffer.add_char buf word.[!i];
              incr i
            end
          done;
          Buffer.contents buf
        else word
      in
      (* categories argument value -> normalized
         entries: space/tab separated words, each
         contributing its first two characters and
         the rest of the word ignored, as sqlite's
         constructor parses it (probed: 'L*,N*' is
         just L*, 'Lu*' is Lu).  A one-character word
         or an entry the constructor refuses skips
         by name; a newline or carriage return in
         the value has parser behavior too exotic to
         mirror and also skips by name. *)
      let parse_categories value =
        if
          String.contains value '\n'
          || String.contains value '\r'
        then
          unsupported
            "tokenize categories newline whitespace"
        else
          let words =
            value
            |> String.split_on_char ' '
            |> List.concat_map (String.split_on_char '\t')
            |> List.filter (fun s -> s <> "")
          in
          let rec go acc = function
            | [] -> Ok (List.rev acc)
            | word :: rest ->
                if String.length word < 2 then
                  unsupported
                    ("tokenize categories entry " ^ word)
                else
                  let entry = String.sub word 0 2 in
                  if fts_categories_entry_ok entry then
                    go (entry :: acc) rest
                  else
                    unsupported
                      ("tokenize categories entry "
                       ^ entry)
          in
          go [] words
      in
      let parse_tokenizer = function
        | None -> Ok (Wfts_unicode61 1, false)
        | Some value -> (
            let words = split_words value in
            let porter, words =
              match words with
              | head :: rest
                when lowercase head = "porter" ->
                  (true, rest)
              | _ -> (false, words)
            in
            match words with
            | [ head ] when lowercase head = "ascii" ->
                Ok (Wfts_ascii, porter)
            | head :: args
              when lowercase head = "trigram" -> (
                let args =
                  List.map
                    (fun arg ->
                      let low = lowercase arg in
                      if
                        low = "case_sensitive"
                        || low = "remove_diacritics"
                      then low
                      else arg)
                    args
                in
                (* repeated arguments: last wins, as in
                   sqlite's constructor; case_sensitive 1
                   with remove_diacritics >= 1 is refused
                   there, so it skips by name here *)
                let rec go cs rd = function
                  | [] ->
                      if cs && rd >= 1 then
                        unsupported
                          "tokenize trigram \
                           case_sensitive 1 with \
                           remove_diacritics"
                      else
                        Ok (Wfts_trigram (cs, rd), porter)
                  | "case_sensitive" :: n :: rest -> (
                      match n with
                      | "0" -> go false rd rest
                      | "1" -> go true rd rest
                      | _ ->
                          unsupported
                            ("tokenize trigram \
                              case_sensitive " ^ n))
                  | "remove_diacritics" :: n :: rest -> (
                      match int_of_string_opt n with
                      | Some rd when rd >= 0 && rd <= 2 ->
                          go cs rd rest
                      | _ ->
                          unsupported
                            ("tokenize trigram \
                              remove_diacritics " ^ n))
                  | arg :: _ ->
                      unsupported
                        ("tokenize trigram argument "
                         ^ arg)
                in
                go false 0 args)
            | head :: args
              when lowercase head = "unicode61" -> (
                (* repeated remove_diacritics/categories:
                   last wins; tokenchars/separators
                   groups accumulate in argument order,
                   later groups winning per character --
                   sqlite's constructor, probed *)
                let rec go rd categories overrides =
                  function
                  | [] ->
                      if
                        categories = None
                        && overrides = []
                      then Ok (Wfts_unicode61 rd, porter)
                      else
                        Ok
                          ( Wfts_unicode61_opts
                              { u61_remove_diacritics =
                                  rd;
                                u61_categories = categories;
                                u61_overrides =
                                  List.rev overrides },
                            porter )
                  | arg :: n :: rest
                    when lowercase arg
                         = "remove_diacritics" -> (
                      match int_of_string_opt n with
                      | Some rd when rd >= 0 && rd <= 2 ->
                          go rd categories overrides rest
                      | _ ->
                          unsupported
                            ("tokenize remove_diacritics "
                             ^ n))
                  | arg :: value :: rest
                    when lowercase arg = "categories" -> (
                      match
                        parse_categories
                          (unquote_word value)
                      with
                      | Ok entries ->
                          go rd (Some entries) overrides
                            rest
                      | Error _ as e -> e)
                  | arg :: value :: rest
                    when lowercase arg = "tokenchars"
                         || lowercase arg = "separators"
                    ->
                      let chars = unquote_word value in
                      if fts_override_chars_ok chars then
                        go rd categories
                          ( ( lowercase arg = "tokenchars",
                              chars )
                            :: overrides )
                          rest
                      else
                        unsupported
                          ("tokenize " ^ lowercase arg
                           ^ " quote character")
                  | arg :: _ ->
                      unsupported ("tokenize argument " ^ arg)
                in
                go 1 None [] args)
            | name :: _ ->
                unsupported ("tokenizer " ^ lowercase name)
            | [] -> unsupported "empty tokenize option")
      in
      let* tokenizer, porter = parse_tokenizer tokenize in
      let* prefix_lengths =
        match prefix with
        | None -> Ok []
        | Some value ->
            let parts =
              List.filter
                (fun s -> s <> "")
                (String.split_on_char ' ' value)
            in
            let rec go acc = function
              | [] -> Ok (List.rev acc)
              | part :: rest -> (
                  match int_of_string_opt part with
                  | Some len when len >= 1 && len <= 64 ->
                      if List.mem len acc then
                        unsupported
                          ("duplicate prefix length " ^ part)
                      else go (len :: acc) rest
                  | _ ->
                      unsupported ("prefix length " ^ part))
            in
            go [] parts
      in
      let* detail =
        match detail with
        | None | Some "full" -> Ok Wfts_detail_full
        | Some "column" -> Ok Wfts_detail_column
        | Some "none" -> Ok Wfts_detail_none
        | Some other -> unsupported ("detail=" ^ other)
      in
      let* columnsize =
        match columnsize with
        | None | Some "1" -> Ok true
        | Some "0" -> Ok false
        | Some other ->
            unsupported ("columnsize=" ^ other)
      in
      Ok
        { wf_columns = decl_columns;
          wf_tokenizer = tokenizer;
          wf_porter = porter;
          wf_prefix = prefix_lengths;
          wf_detail = detail;
          wf_columnsize = columnsize;
          wf_content = content;
          wf_pretokenized =
            (match content with
             | Wfts_contentless _ -> true
             | _ -> false);
          wf_averages = None })


let write_options_of_sqlite_file_classified path =
  with_image_classified path (fun img ->
      let entries = schema_of_image img in
      let st =
        { ds_types = []; ds_indexes = []; ds_wor = [];
          ds_wor_order = []; ds_constraints = [];
          ds_tables = []; ds_converted = [];
          ds_skipped = []; ds_index_names = [];
          ds_fts5 = []; ds_rtree = []; ds_geopoly = [] }
      in
      (* index names first, so converted-unique naming
         cannot collide with a declared index *)
      List.iter
        (fun e ->
          if e.se_type = "index" && e.se_sql <> None then
            st.ds_index_names <-
              e.se_name :: st.ds_index_names)
        entries;
      (* all table names up front, so converted-unique
         naming cannot collide with a later table *)
      st.ds_tables <-
        List.filter_map
          (fun e ->
            if e.se_type = "table" then Some e.se_name
            else None)
          entries;
      (* phase 65: mirror the import plan, so options
         never name shadow tables a rebuilt virtual
         table consumes out of the duck snapshot *)
      let tis =
        entries
        |> List.filter (fun e -> e.se_type = "table")
        |> List.map table_info_of_entry
      in
      let plans, consumed =
        plan_virtual_tables img entries tis
      in
      let table_columns = ref [] in
      List.iter
        (fun e ->
          match e.se_type with
          | "table" ->
              let ti = table_info_of_entry e in
              if
                String.length ti.ti_name >= 7
                && String.sub ti.ti_name 0 7 = "sqlite_"
              then
                dskip st ti.ti_name
                  "sqlite internal table not derived"
              else if
                Hashtbl.mem consumed
                  (lowercase ti.ti_name)
              then
                dskip st ti.ti_name
                  "virtual-table shadow table consumed \
                   by rebuilt virtual table, not derived"
              else if ti.ti_virtual then
                (match
                   Hashtbl.find_opt plans
                     (lowercase ti.ti_name)
                 with
                 | Some (Ok (Rtree_rebuild (decl, _rows))) ->
                     (* phase 69: a rebuilt rtree table
                        derives a writer spec and exports
                        as a virtual table again *)
                     st.ds_rtree <-
                       (ti.ti_name, decl) :: st.ds_rtree
                 | Some (Ok (Geopoly_rebuild (decl, _rows))) ->
                     (* phase 216: same for geopoly *)
                     st.ds_geopoly <-
                       (ti.ti_name, decl) :: st.ds_geopoly
                 | Some (Ok rebuild) ->
                     (* phase 66: a rebuilt FTS5 table
                        derives a writer spec and exports
                        as a virtual table again, unless
                        its declaration uses an option the
                        writer does not produce *)
                     let decl_columns, decl_options, content =
                       match rebuild with
                       | Fts_contentful
                           (decl_columns, decl_options, _) ->
                           ( decl_columns, decl_options,
                             Wfts_contentful )
                       | Fts_contentless
                           ( decl_columns, decl_options,
                             delete_flag, _rows,
                             _averages ) ->
                           ( decl_columns, decl_options,
                             Wfts_contentless delete_flag )
                       | Fts_external
                           ( decl_columns, decl_options,
                             content_ti, _indices,
                             rowid_index ) ->
                           let rowid_column =
                             match rowid_index with
                             | Some i ->
                                 Some
                                   (List.nth
                                      content_ti.ti_columns
                                      i)
                             | None ->
                                 (* default rowid: name the
                                    INTEGER PRIMARY KEY alias
                                    when there is one, its
                                    values are the rowids *)
                                 content_ti.ti_rowid_alias
                           in
                           ( decl_columns, decl_options,
                             Wfts_external
                               ( content_ti.ti_name,
                                 rowid_column ) )
                       | Rtree_rebuild _ | Geopoly_rebuild _ ->
                           (* handled above *)
                           assert false
                     in
                     (* row-level check: non-integer
                        content_rowid values coerce as
                        sqlite's rebuild coerces them
                        (phase 80) and duplicate coerced
                        keys keep both index documents
                        under one rowid (phase 135), so
                        both derive; only an unreadable
                        content table skips the spec *)
                     let row_problem =
                       match rebuild with
                       | Fts_contentful _
                       | Fts_contentless _
                       | Rtree_rebuild _
                       | Geopoly_rebuild _ ->
                           None
                       | Fts_external
                           (_, _, content_ti, _, Some _) -> (
                           try
                             ignore
                               (scan_table_image img
                                  content_ti);
                             None
                           with Bad _ ->
                             Some
                               "content table not readable")
                       | Fts_external _ -> None
                     in
                     (match
                        ( row_problem,
                          dderive_fts5_spec decl_columns
                            decl_options content )
                      with
                      | None, Ok spec ->
                          let spec =
                            match rebuild with
                            | Fts_contentless
                                (_, _, _, _, averages) ->
                                { spec with
                                  wf_averages =
                                    Some averages }
                            | _ -> spec
                          in
                          st.ds_fts5 <-
                            (ti.ti_name, spec) :: st.ds_fts5
                      | Some reason, _ | _, Error reason ->
                          dskip st ti.ti_name
                            ("virtual table (module fts5) \
                              not derived: " ^ reason
                             ^ "; logical rows import as \
                                ordinary table, shadow \
                                tables consumed not \
                                derived"))
                 | _ ->
                     dskip st ti.ti_name
                       ("virtual table (module "
                        ^ Option.value
                            ti.ti_virtual_module
                            ~default:"unknown"
                        ^ ") not derived; shadow tables \
                           derive as ordinary tables"))
              else
                (try
                   dderive_table st ti;
                   table_columns :=
                     (ti.ti_name, ti.ti_columns)
                     :: !table_columns
                 with Bad { Duck_db.message = msg; _ } ->
                   dskip st ti.ti_name
                     ("table not derived: " ^ msg))
          | "view" ->
              dskip st e.se_name "view not derived"
          | "trigger" ->
              dskip st e.se_name "trigger not derived"
          | _ -> ())
        entries;
      let tables = List.rev !table_columns in
      List.iter
        (fun e ->
          if e.se_type = "index" then
            try dderive_index st e tables
            with Bad { Duck_db.message = msg; _ } ->
              dskip st e.se_name
                ("index not derived: " ^ msg))
        entries;
      (* foreign keys to a table that did not derive
         would refuse the whole export; drop them named *)
      let derived name =
        List.exists
          (fun (t, _) -> lowercase t = lowercase name)
          tables
      in
      let constraints =
        List.map
          (fun (table, tc) ->
            let fks =
              List.filter
                (fun fk ->
                  if derived fk.wfk_ref_table then true
                  else begin
                    dskip st table
                      ("foreign key to table that did not \
                        derive: "
                       ^ fk.wfk_ref_table);
                    false
                  end)
                tc.wtc_foreign_keys
            in
            (table, { tc with wtc_foreign_keys = fks }))
          (List.rev st.ds_constraints)
      in
      let indexes = List.rev st.ds_indexes in
      let options =
        { wo_column_types = List.rev st.ds_types;
          wo_indexes = indexes;
          wo_without_rowid = List.rev st.ds_wor;
          wo_constraints = constraints;
          wo_without_rowid_order =
            List.rev st.ds_wor_order;
          wo_fts5 = List.rev st.ds_fts5;
          wo_rtree = List.rev st.ds_rtree;
          wo_geopoly = List.rev st.ds_geopoly }
      in
      let report =
        { sor_tables = List.length tables;
          sor_indexes = List.length indexes;
          sor_unique_indexes =
            List.length
              (List.filter (fun ix -> ix.wi_unique) indexes);
          sor_partial_indexes =
            List.length
              (List.filter
                 (fun ix -> ix.wi_where <> None)
                 indexes);
          sor_foreign_keys =
            List.fold_left
              (fun acc (_, tc) ->
                acc + List.length tc.wtc_foreign_keys)
              0 constraints;
          sor_checks =
            List.fold_left
              (fun acc (_, tc) ->
                acc + List.length tc.wtc_checks)
              0 constraints;
          sor_converted_uniques =
            List.rev st.ds_converted;
          sor_skipped = List.rev st.ds_skipped;
          sor_fts5_tables = List.length st.ds_fts5;
          sor_rtree_tables = List.length st.ds_rtree;
          sor_geopoly_tables = List.length st.ds_geopoly }
      in
      (options, report))

let write_options_of_sqlite_file path =
  Result.map_error Duck_db.classified_error_to_string
    (write_options_of_sqlite_file_classified path)

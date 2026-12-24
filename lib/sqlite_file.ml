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
   contentless FTS5, rtree and other modules skip by
   name with their shadow tables imported as ordinary
   tables so no data is silently dropped -- the rebuilt
   table is logical rows, not an FTS index), VIRTUAL generated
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

exception Bad of string

let bad msg = raise (Bad msg)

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
    if pos + i >= String.length s then bad "truncated varint";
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
      bad "wal file too short";
    let magic = u32be data 0 in
    let big_endian =
      if magic = 0x377f0683L then true
      else if magic = 0x377f0682L then false
      else bad "bad wal magic"
    in
    let wal_page_size = Int64.to_int (u32be data 8) in
    if wal_page_size <> page_size then
      bad "wal page size mismatch";
    let salt1 = u32be data 16 and salt2 = u32be data 20 in
    let hdr_s1, hdr_s2 =
      wal_checksum ~big_endian (String.sub data 0 24) 0L 0L
    in
    if hdr_s1 <> u32be data 24 || hdr_s2 <> u32be data 28
    then bad "wal header checksum mismatch";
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
  if String.length base < 100 then bad "file too short";
  if String.sub base 0 16 <> "SQLite format 3\000" then
    bad "not a sqlite database file (bad magic)";
  let page_size =
    let v = u16be base 16 in
    if v = 1 then 65536 else v
  in
  if page_size < 512 || page_size > 65536
     || page_size land (page_size - 1) <> 0
  then bad "bad page size";
  if String.length base mod page_size <> 0 then
    bad "truncated file (not a whole number of pages)";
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
    bad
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
  if pgno < 1 then bad "bad page number";
  match Hashtbl.find_opt img.wal_pages pgno with
  | Some p -> p
  | None ->
      let off = (pgno - 1) * img.page_size in
      if off + img.page_size > String.length img.base then
        bad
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
  | 10L | 11L -> bad "reserved serial type"
  | n when n >= 12L ->
      Int64.to_int
        (Int64.div (Int64.sub n 12L) 2L)
  | _ -> bad "bad serial type"

(* Decode UTF-16 text (encoding 2 = le, 3 = be) to
   UTF-8.  Odd length and lone surrogates are corrupt
   text: refuse by name rather than guess a replacement
   character (no silent downgrade). *)
let decode_utf16 ~big_endian s =
  let n = String.length s in
  if n mod 2 <> 0 then bad "odd-length UTF-16 text";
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
        if !i >= n then bad "lone UTF-16 high surrogate";
        let u2 = unit !i in
        if u2 < 0xdc00 || u2 > 0xdfff then
          bad "lone UTF-16 high surrogate";
        i := !i + 2;
        0x10000 + ((u - 0xd800) lsl 10) + (u2 - 0xdc00)
      end
      else if u >= 0xdc00 && u <= 0xdfff then
        bad "lone UTF-16 low surrogate"
      else u
    in
    Buffer.add_utf_8_uchar buf (Uchar.of_int cp)
  done;
  Buffer.contents buf

let parse_record ~encoding payload =
  let header_len, pos = varint payload 0 in
  let header_len = Int64.to_int header_len in
  if header_len < 1 || header_len > String.length payload
  then bad "record header out of range";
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
        bad "record value out of range";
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
      if pgno < 1 then bad "overflow chain truncated";
      if List.mem pgno visited then
        bad "overflow chain cycle";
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
    if depth > 64 then bad "btree too deep";
    let p = page img pgno in
    let hdr = if pgno = 1 then 100 else 0 in
    if hdr + 8 > String.length p then bad "page too short";
    let page_type = Char.code p.[hdr] in
    let n_cells = u16be p (hdr + 3) in
    let ptr_array = hdr + if page_type = 0x05 then 12 else 8 in
    if ptr_array + (2 * n_cells) > String.length p then
      bad "cell pointer array out of range";
    let cell_ptr i = u16be p (ptr_array + (2 * i)) in
    match page_type with
    | 0x05 ->
        (* interior table page *)
        for i = 0 to n_cells - 1 do
          let off = cell_ptr i in
          if off + 4 > String.length p then
            bad "interior cell out of range";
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
          then bad "payload length out of range";
          let local = local_payload_len img payload_len in
          if pos + local > String.length p then
            bad "leaf cell out of range";
          let payload =
            if local = payload_len then
              String.sub p pos local
            else begin
              if pos + local + 4 > String.length p then
                bad "overflow pointer out of range";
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
        bad "index btree where table btree expected"
    | _ ->
        bad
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
    bad "payload length out of range";
  if pos + local > String.length p then
    bad "index cell out of range";
  if local = payload_len then String.sub p pos local
  else begin
    if pos + local + 4 > String.length p then
      bad "overflow pointer out of range";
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
    if depth > 64 then bad "btree too deep";
    let p = page img pgno in
    let hdr = if pgno = 1 then 100 else 0 in
    if hdr + 8 > String.length p then bad "page too short";
    let page_type = Char.code p.[hdr] in
    let n_cells = u16be p (hdr + 3) in
    let ptr_array = hdr + if page_type = 0x02 then 12 else 8 in
    if ptr_array + (2 * n_cells) > String.length p then
      bad "cell pointer array out of range";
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
            bad "interior cell out of range";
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
        bad "table btree where index btree expected"
    | _ ->
        bad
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

let with_image path f =
  try Ok (f (load_image path))
  with
  | Bad msg -> Error msg
  | Sys_error msg -> Error msg
  | Unix.Unix_error (e, _, _) ->
      Error (Unix.error_message e)

let read_schema path =
  with_image path (fun img -> schema_of_image img)

let read_tables path =
  with_image path (fun img ->
      schema_of_image img
      |> List.filter (fun e -> e.se_type = "table")
      |> List.map table_info_of_entry)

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
    bad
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
          bad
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
              bad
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
      bad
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
          bad
            ("WITHOUT ROWID table not read: " ^ ti.ti_name
             ^ " (record has more fields than stored \
                columns)");
        if n < List.length pk_defs then
          bad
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

let scan_table path ti =
  with_image path (fun img -> scan_table_image img ti)

(* Load the image once and hand [f] the table list plus
   a per-table scan over that same image (phase 53: the
   legacy stock import walks 33 tables and must not
   re-read the whole file per table).  A scan refusal
   (virtual table, unparseable WITHOUT ROWID key,
   corruption in that table's btree) comes back as
   [Error msg] for that table; a file-level refusal
   (bad magic, journal present, ...) is the outer
   [Error]. *)
let with_tables path f =
  with_image path (fun img ->
      let tables =
        schema_of_image img
        |> List.filter (fun e -> e.se_type = "table")
        |> List.map table_info_of_entry
      in
      f tables (fun ti ->
          try Ok (scan_table_image img ti)
          with Bad msg -> Error msg))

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
                            columns := name :: !columns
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
                                  name :: !columns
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
                      List.map lowercase columns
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
   as separate tables.  This rebuilds logical rows, not
   the FTS index: no MATCH/bm25 state is carried over,
   and a stale index (content rows inserted without
   the layout triggers) rebuilds to the content truth,
   not to what MATCH would have answered.  Every other
   virtual table (contentless FTS5 -- its text lives
   only in the index and is not recoverable as rows,
   the session_search Compact layout -- rtree, other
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
  | Fts_contentful of string list * table_info
  (* declared columns, content table, declared-column
     indices into the content table, content_rowid
     column index (None = the content table's rowid) *)
  | Fts_external of
      string list * table_info * int list * int option

let contentful_shadow_suffixes =
  [ "_data"; "_idx"; "_content"; "_docsize"; "_config" ]

let external_shadow_suffixes =
  [ "_data"; "_idx"; "_docsize"; "_config" ]

(* Plan per virtual table, keyed by lowercased name:
   rebuild or skip with this reason; plus the set of
   shadow table names (lowercased) the rebuilds
   consume.  Schema-level only: [import_to_duck]
   additionally validates external content_rowid
   values row by row and can demote a plan there. *)
let plan_virtual_tables entries tis =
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
        "virtual table (module fts5): shadow tables \
         already consumed by another rebuilt table"
    else begin
      List.iter
        (fun other ->
          Hashtbl.replace consumed
            (lowercase other.ti_name) ())
        shadows;
      Ok rebuild
    end
  in
  let external_plan ti columns options ext_name =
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
                               ( columns, content_ti,
                                 indices, None ))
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
                                    ( columns,
                                      content_ti,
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
                                      ( columns,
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
          if lowercase module_name <> "fts5" then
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
                | Some "" ->
                    Error
                      "virtual table (module fts5): \
                       contentless (content='') not \
                       rebuilt; shadow tables imported \
                       as ordinary tables"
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
                               (columns, content_ti))))
        in
        Hashtbl.replace plans (lowercase ti.ti_name) plan
      end)
    tis;
  (plans, consumed)

let import_to_duck path =
  with_image path (fun img ->
      let entries = schema_of_image img in
      let tis =
        entries
        |> List.filter (fun e -> e.se_type = "table")
        |> List.map table_info_of_entry
      in
      let plans, consumed =
        plan_virtual_tables entries tis
      in
      (* Phase 65 row-level validation of external
         plans: sqlite's own select drops content rows
         whose content_rowid value is NULL or text and
         truncates a float one, so a key that is not an
         integer has no faithful logical-row form here;
         demote such a plan to a named skip (shadows
         back to ordinary import) rather than guess.
         Logical rows are cached in content_rowid
         order, stable for duplicate keys (sqlite keeps
         duplicate-key rows).  A content table this
         reader cannot scan demotes the same way; its
         own ordinary import then skips by name too. *)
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
                      ( _columns, content_ti, indices,
                        rowid_index ))) ->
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
                           | None -> Some rowid
                           | Some i -> (
                               match
                                 List.nth_opt values i
                               with
                               | Some (Int k) -> Some k
                               | _ -> None)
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
                   if
                     List.exists
                       (fun (key, _) -> key = None)
                       keyed
                   then
                     demote
                       "content_rowid values are not \
                        all integers, not rebuilt"
                   else
                     Hashtbl.replace external_rows
                       (lowercase ti.ti_name)
                       (keyed
                        |> List.stable_sort
                             (fun (a, _) (b, _) ->
                               Int64.compare
                                 (Option.get a)
                                 (Option.get b))
                        |> List.map snd)
                 with Bad msg ->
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
        (match Duck_db.create_table db name columns with
         | Ok () -> ()
         | Error msg -> bad msg);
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
                  | Fts_contentful (columns, content_ti) ->
                      let rows =
                        scan_table_image img content_ti
                      in
                      ( columns,
                        List.map
                          (fun (_, values) ->
                            match values with
                            | _id :: rest -> rest
                            | [] -> [])
                          rows )
                  | Fts_external (columns, _, _, _) ->
                      ( columns,
                        Option.value
                          (Hashtbl.find_opt external_rows
                             (lowercase ti.ti_name))
                          ~default:[] )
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
                with Bad msg ->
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
}

let no_write_options =
  { wo_column_types = []; wo_indexes = [];
    wo_without_rowid = []; wo_constraints = [];
    wo_without_rowid_order = [] }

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

let write_sqlite_file_with_options db options path =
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
    List.iter
      (fun name ->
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
          match Duck_db.select_all db name with
          | Ok rows -> rows
          | Error msg -> bad msg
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
          options.wo_indexes)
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
    let tmp =
      Printf.sprintf "%s.tmp-%d" path (Unix.getpid ())
    in
    (try
       let fd =
         Unix.openfile tmp
           [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ]
           0o600
       in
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
           Unix.fsync fd);
       Unix.rename tmp path
     with e ->
       (try Unix.unlink tmp with Unix.Unix_error _ -> ());
       raise e);
    Ok
      { wr_tables = List.length table_names;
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
            0 options.wo_constraints }
  with
  | Bad msg -> Error msg
  | Sys_error msg -> Error msg
  | Unix.Unix_error (e, _, _) -> Error (Unix.error_message e)

(* phase-54 entry point: no declared types, no indexes;
   output byte-for-byte as before phase 55 *)
let write_sqlite_file db path =
  write_sqlite_file_with_options db no_write_options path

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
   silently dropped: virtual tables, views and
   triggers (the writer produces none of them; a
   skipped virtual table's shadow tables are ordinary
   tables and derive as such, while a rebuilt
   contentful/external FTS5 table's shadow tables are
   consumed by the import plan -- phase 65 shares
   [plan_virtual_tables] with [import_to_duck] -- and
   derive nothing, so the derived options never name a
   table the imported duck snapshot does not hold; the
   rebuilt logical table itself derives no options and
   exports as an ordinary table, its virtual shape not
   restored.  Derivation is schema-level: an external
   plan [import_to_duck] later demotes over
   non-integer content_rowid values keeps its shadows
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
    with Bad msg ->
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
    with Bad msg ->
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

let write_options_of_sqlite_file path =
  with_image path (fun img ->
      let entries = schema_of_image img in
      let st =
        { ds_types = []; ds_indexes = []; ds_wor = [];
          ds_wor_order = []; ds_constraints = [];
          ds_tables = []; ds_converted = [];
          ds_skipped = []; ds_index_names = [] }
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
        plan_virtual_tables entries tis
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
                  "fts5 shadow table consumed by \
                   rebuilt virtual table, not derived"
              else if ti.ti_virtual then
                dskip st ti.ti_name
                  (match
                     Hashtbl.find_opt plans
                       (lowercase ti.ti_name)
                   with
                   | Some (Ok _) ->
                       "virtual table (module fts5) not \
                        derived; logical rows import as \
                        ordinary table, shadow tables \
                        consumed not derived"
                   | _ ->
                       "virtual table (module "
                       ^ Option.value
                           ti.ti_virtual_module
                           ~default:"unknown"
                       ^ ") not derived; shadow tables \
                          derive as ordinary tables")
              else
                (try
                   dderive_table st ti;
                   table_columns :=
                     (ti.ti_name, ti.ti_columns)
                     :: !table_columns
                 with Bad msg ->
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
            with Bad msg ->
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
            List.rev st.ds_wor_order }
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
          sor_skipped = List.rev st.ds_skipped }
      in
      (options, report))

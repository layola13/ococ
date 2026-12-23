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
   tables (incl. FTS5 itself; the refusal names the
   module, its shadow tables are ordinary tables and
   do read), VIRTUAL generated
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
   fail the import honestly.  Nothing here writes a
   sqlite file: duck -> sqlite goes through [dump_sql]
   text, which sqlite loads; that is file interop, not
   same-file mutual write, and does not by itself
   satisfy a same-database merge gate. *)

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

let import_to_duck path =
  with_image path (fun img ->
      let entries =
        schema_of_image img
        |> List.filter (fun e -> e.se_type = "table")
      in
      let db = Duck_db.open_db () in
      let imported = ref [] in
      let skipped = ref [] in
      let float_cells = ref 0 in
      List.iter
        (fun entry ->
          let ti = table_info_of_entry entry in
          if String.length ti.ti_name >= 7
             && String.sub ti.ti_name 0 7 = "sqlite_"
          then
            skipped :=
              (ti.ti_name, "sqlite internal table") :: !skipped
          else if ti.ti_virtual then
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
                List.iter
                  (fun (_, values) ->
                    List.iter
                      (function
                        | Float _ -> incr float_cells
                        | _ -> ())
                      values)
                  rows;
                (match
                   Duck_db.create_table db ti.ti_name
                     ti.ti_columns
                 with
                 | Ok () -> ()
                 | Error msg -> bad msg);
                let duck_rows =
                  List.map
                    (fun (_, values) ->
                      List.map duck_cell_of_value values)
                    rows
                in
                (match
                   Duck_db.import_rows db ti.ti_name duck_rows
                 with
                 | Ok () -> ()
                 | Error msg -> bad msg);
                imported :=
                  (ti.ti_name, List.length rows) :: !imported
          end)
        entries;
      ( db,
        { ir_imported = List.rev !imported;
          ir_skipped = List.rev !skipped;
          ir_float_cells = !float_cells } ))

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

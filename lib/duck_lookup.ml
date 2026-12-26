(* Phase 196: batch existence / row-hash reads for
   definition-graph style sync (bear): checking万级
   keys for presence or change in one call instead of
   per-key [row_get] round trips or a whole-table
   [row_list].  This module is the shared core: the
   daemon ops [row_exists_many] / [lookup_many] /
   [list_key_hashes] (Duck_serve) and the embedded
   twins (Duck_client [*_embedded]) both call it, so
   daemon and off mode answer identically.

   Row hash: MD5 hex (32 lowercase hex chars) of the
   canonical cell encoding -- each cell as its frame
   field ([N] / [I<decimal>] / [T<text>], the
   Duck_serve cell codec) prefixed with its 4-byte
   big-endian length, in column order.  MD5 from the
   stdlib [Digest] is stable across processes,
   restarts and OCaml versions (unlike [Hashtbl.hash]
   or Marshal) and fast (C implementation); it is a
   change-detection hash for sync, not a security
   primitive -- a deliberate MD5 collision would read
   as "unchanged", so do not use it where an adversary
   controls row contents.  The hash covers the whole
   row including the key cells; two rows with equal
   cells hash equal, any cell change changes the hash
   (modulo the collision bound above).

   Semantics match the phase-194 keyed reads: absent
   keys are absent (never a fabricated row or hash),
   request order and duplicate tuples are preserved,
   the first row in row order matching every key pair
   wins, unknown table / column are classified
   [other] with the existing messages verbatim
   ([no such table: X] / [no such column: X]).

   Honest bounds: at most [max_tuples] key tuples per
   exists/lookup call and [max_page] rows per
   list_key_hashes page (callers page with
   offset/limit; the total row count is always
   returned so paging terminates).  Without a declared
   index on the first key column the server scans the
   table once and hashes by key tuple -- O(rows +
   tuples), never tuples x rows; with an index each
   tuple probes it.  [list_key_hashes] is O(rows) per
   page call (it materialises the table to count and
   slice), so paging a huge table re-scans per page. *)

module D = Duck_db

let max_tuples = 100_000
let max_page = 100_000

let other message = Error (D.classified D.Other_error message)

let cell_field = function
  | D.Null -> "N"
  | D.Int i -> "I" ^ Int64.to_string i
  | D.Text s -> "T" ^ s

let row_hash row =
  let buf = Buffer.create 128 in
  List.iter
    (fun cell ->
      let field = cell_field cell in
      let len = String.length field in
      Buffer.add_char buf (Char.chr ((len lsr 24) land 0xff));
      Buffer.add_char buf (Char.chr ((len lsr 16) land 0xff));
      Buffer.add_char buf (Char.chr ((len lsr 8) land 0xff));
      Buffer.add_char buf (Char.chr (len land 0xff));
      Buffer.add_string buf field)
    row;
  Digest.to_hex (Digest.string (Buffer.contents buf))

(* Validate table + key columns; returns key indexes. *)
let key_indexes db table key_cols =
  match D.table_columns db table with
  | None -> other ("no such table: " ^ table)
  | Some columns -> (
      let index_of col =
        let rec go i = function
          | [] -> None
          | c :: _ when c = col -> Some i
          | _ :: cs -> go (i + 1) cs
        in
        go 0 columns
      in
      match List.find_opt (fun c -> index_of c = None) key_cols with
      | Some col -> other ("no such column: " ^ col)
      | None -> Ok (List.map (fun c -> Option.get (index_of c)) key_cols))

let tuple_key_fields fields =
  let buf = Buffer.create 64 in
  List.iter
    (fun field ->
      let len = String.length field in
      Buffer.add_char buf (Char.chr ((len lsr 24) land 0xff));
      Buffer.add_char buf (Char.chr ((len lsr 16) land 0xff));
      Buffer.add_char buf (Char.chr ((len lsr 8) land 0xff));
      Buffer.add_char buf (Char.chr (len land 0xff));
      Buffer.add_string buf field)
    fields;
  Buffer.contents buf

let tuple_key cells = tuple_key_fields (List.map cell_field cells)

(* First matching row per tuple, request order and
   duplicates preserved. *)
let find_many db table key_cols tuples =
  if key_cols = [] then
    other "batch lookup needs at least one key column"
  else if List.length tuples > max_tuples then
    other
      (Printf.sprintf "batch lookup over tuple cap %d" max_tuples)
  else if
    List.exists
      (fun tuple -> List.length tuple <> List.length key_cols)
      tuples
  then other "batch lookup tuple arity mismatch"
  else
    match key_indexes db table key_cols with
    | Error _ as e -> e
    | Ok key_idx -> (
        match key_cols with
        | first_col :: _
          when D.find_index db table first_col = None -> (
            (* No declared index: one scan, hash by the
               full key tuple, first match wins.  Phase
               218: the scan streams segment by segment
               and retains only first matches for wanted
               tuples, never the whole table. *)
            let wanted = Hashtbl.create 256 in
            List.iter
              (fun tuple ->
                Hashtbl.replace wanted (tuple_key tuple) ())
              tuples;
            let tbl = Hashtbl.create 256 in
            match
              D.fold_rows_classified db table () (fun () row ->
                  let key =
                    tuple_key_fields
                      (List.map
                         (fun i ->
                           match List.nth_opt row i with
                           | Some cell -> cell_field cell
                           | None -> "\x00missing")
                         key_idx)
                  in
                  if
                    Hashtbl.mem wanted key
                    && not (Hashtbl.mem tbl key)
                  then Hashtbl.add tbl key row)
            with
            | Error _ as e -> e
            | Ok () ->
                Ok
                  (List.map
                     (fun tuple ->
                       Hashtbl.find_opt tbl (tuple_key tuple))
                     tuples))
        | first_col :: _ ->
            (* Declared index on the first key column:
               probe it per tuple, remaining pairs filter. *)
            let rec go acc = function
              | [] -> Ok (List.rev acc)
              | (first_cell :: _ as tuple) :: rest -> (
                  match
                    D.lookup_by_classified db table first_col
                      first_cell
                  with
                  | Error _ as e -> e
                  | Ok rows ->
                      let found =
                        List.find_opt
                          (fun row ->
                            List.for_all2
                              (fun i cell ->
                                List.nth_opt row i = Some cell)
                              key_idx tuple)
                          rows
                      in
                      go (found :: acc) rest)
              | [] :: _ -> other "batch lookup tuple arity mismatch"
            in
            go [] tuples
        | [] -> other "batch lookup needs at least one key column")

let exists_many db table key_cols tuples =
  Result.map
    (List.map Option.is_some)
    (find_many db table key_cols tuples)

let lookup_many db table key_cols tuples =
  Result.map
    (List.map (Option.map row_hash))
    (find_many db table key_cols tuples)

(* Whole-table key -> hash page in row order, duplicate
   keys kept as separate entries.  Returns the total
   row count alongside the page so callers can page
   until [offset + returned >= total]. *)
let list_key_hashes db table key_cols ~offset ~limit =
  if key_cols = [] then
    other "list_key_hashes needs at least one key column"
  else if offset < 0 then other "list_key_hashes offset must be >= 0"
  else if limit < 1 || limit > max_page then
    other
      (Printf.sprintf
         "list_key_hashes limit must be within 1..%d" max_page)
  else
    match key_indexes db table key_cols with
    | Error _ as e -> e
    | Ok key_idx -> (
        (* Phase 218: streamed page -- only the
           requested window is retained. *)
        let total = ref 0 in
        let page = ref [] in
        match
          D.fold_rows_classified db table () (fun () row ->
              let i = !total in
              incr total;
              if i >= offset && i < offset + limit then
                page := row :: !page)
        with
        | Error _ as e -> e
        | Ok () ->
            Ok
              ( !total,
                List.map
                  (fun row ->
                    ( List.map
                        (fun i ->
                          match List.nth_opt row i with
                          | Some cell -> cell
                          | None -> D.Null)
                        key_idx,
                      row_hash row ))
                  (List.rev !page) ))

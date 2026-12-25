(* Phase 195: persistent FTS posting index + FTS5
   bm25 ranking for the generic duck FTS (the
   phase-180 daemon domain ops and their embedded
   twin).  Before this phase daemon [fts_search]
   scanned the source table per query and scored
   tf-idf shaped.  Now each registered index
   ([_duck_fts] registry: name, src_table,
   src_column) has an in-memory posting index
   (term -> doc -> token positions) that is

   - persisted to a sidecar file [<db>.ftsidx] next
     to the duck file (atomic tmp+rename+fsync),
     carrying a fingerprint of the exact source rows
     it was built from;
   - loaded on first use only when the fingerprint
     still matches the live source rows -- a corrupt,
     truncated, stale or foreign sidecar is rebuilt
     from the source, never trusted into wrong
     results (the sidecar is a cache, the source
     table is the truth);
   - updated incrementally: every use diffs the
     live rows against the indexed doc keys and
     applies only the added/removed docs to the
     postings (insert/delete/update of one row is
     one doc add/remove, not a rebuild), then
     re-persists.  A rolled-back transaction or a
     crash between db save and sidecar save is
     healed by the same diff/fingerprint check on
     next use.

   Ranking is FTS5 bm25 for the single indexed
   column (weight 1.0): per-leaf df/idf floored at
   1e-6, column weight inside tf saturation
   (k1 1.2, b 0.75), document length in tokens,
   corpus statistics over every source row.
   Scores here are sqlite-signed (negative, lower
   is better, [ORDER BY bm25(ft)] order); ties keep
   source row order.  Query shape is the phase-180
   one: whitespace terms are implicit AND, [term*]
   is a prefix leaf, ["phrase"] a phrase leaf;
   each leaf (duplicates included) contributes its
   own df/idf/tf as FTS5 does.  Tokenization
   (phase 202) is unicode61 remove_diacritics 2
   classification/folding (the phase-66/74/75 tables
   in [Sqlite_file]: case folding plus Latin
   diacritic removal, combining marks dropped) plus
   a CJK layer sqlite does not have: a run of
   Han/kana/hangul codepoints emits interleaved
   unigrams and bigrams ([c1; c1c2; c2; c2c3; ...]),
   so substring, single-char and phrase queries hit
   inside a spaceless run.  The same [tokenize] runs
   on the index and query sides, so bm25 document
   lengths and df follow the widened tokens.  No
   stemming.  The sidecar magic is DUCKFTS2 and the
   fingerprint carries the tokenizer version, so a
   sidecar written by the old ASCII tokenizer is
   rebuilt, never trusted into wrong results.

   Sidecar persistence is best-effort: if the
   sidecar cannot be written (read-only directory)
   search still answers correctly from memory and
   the next process rebuilds; [stats] reports
   whether the last persist landed.  The sidecar
   payload is OCaml Marshal behind a magic +
   digest header, size-bounded and digest-checked
   before unmarshalling; it is a same-binary cache
   format, not an interchange format. *)

module D = Duck_db

let registry = "_duck_fts"
let sidecar_suffix = ".ftsidx"
(* Phase 202: bumped from DUCKFTS1 with the
   tokenizer widening; an old-magic sidecar is
   ignored and rebuilt. *)
let sidecar_magic = "DUCKFTS2\n"
let tokenizer_version = "tok2-unicode61rd2-cjkbigram"
let max_sidecar_bytes = 256 * 1024 * 1024

let other message = Error (D.classified D.Other_error message)

let defs db =
  if D.table_columns db registry = None then Ok []
  else
    Result.map
      (List.filter_map (function
        | [ D.Text name; D.Text table; D.Text column ] ->
            Some (name, table, column)
        | _ -> None))
      (D.select_all_classified db registry)

(* Phase 202 tokenizer: unicode61 remove_diacritics
   2 (classification [Sqlite_file.fts_is_token_cp],
   folding [fts_fold_cp 2], combining marks dropped
   as sqlite drops them) plus a CJK layer.  A run of
   CJK codepoints (Han, hiragana, katakana, hangul)
   emits interleaved unigrams and bigrams --
   [c1; c1c2; c2; c2c3; ...; cn] -- so a substring
   query (its own bigrams+unigrams, implicit AND), a
   single-char query (unigram) and a phrase query
   (the same interleaved sequence at consecutive
   positions) all match inside a spaceless run.
   A non-CJK token character ends the CJK run and
   vice versa, so mixed text tokenizes as alternating
   word/CJK segments.  Invalid UTF-8 bytes are
   separators, resynchronizing after one byte, as
   unicode61 does. *)
let is_cjk cp =
  (cp >= 0x1100 && cp <= 0x11ff) (* hangul jamo *)
  || (cp >= 0x2e80 && cp <= 0x303e) (* CJK radicals/kangxi *)
  || (cp >= 0x3040 && cp <= 0x30ff) (* hiragana/katakana *)
  || (cp >= 0x3105 && cp <= 0x312f) (* bopomofo *)
  || (cp >= 0x3130 && cp <= 0x318f) (* hangul compat jamo *)
  || (cp >= 0x31a0 && cp <= 0x31bf) (* bopomofo ext *)
  || (cp >= 0x31f0 && cp <= 0x31ff) (* katakana ext *)
  || (cp >= 0x3400 && cp <= 0x4dbf) (* han ext A *)
  || (cp >= 0x4e00 && cp <= 0x9fff) (* han *)
  || (cp >= 0xa960 && cp <= 0xa97f) (* hangul jamo ext A *)
  || (cp >= 0xac00 && cp <= 0xd7a3) (* hangul syllables *)
  || (cp >= 0xd7b0 && cp <= 0xd7fb) (* hangul jamo ext B *)
  || (cp >= 0xf900 && cp <= 0xfaff) (* han compat *)
  || (cp >= 0xff66 && cp <= 0xff9d) (* halfwidth katakana *)
  || (cp >= 0x20000 && cp <= 0x2a6df) (* han ext B *)
  || (cp >= 0x2a700 && cp <= 0x2ceaf) (* han ext C-E *)
  || (cp >= 0x2f800 && cp <= 0x2fa1f)
(* han compat supplement *)

let tokenize text =
  let tokens = ref [] in
  let emit token = tokens := token :: !tokens in
  let word = Buffer.create 16 in
  let flush_word () =
    if Buffer.length word > 0 then begin
      emit (Buffer.contents word);
      Buffer.clear word
    end
  in
  (* current CJK run, folded codepoints reversed *)
  let run = ref [] in
  let flush_run () =
    match !run with
    | [] -> ()
    | reversed ->
        run := [];
        let chars =
          List.map
            (fun cp ->
              let buf = Buffer.create 4 in
              Sqlite_file.fts_utf8_encode buf cp;
              Buffer.contents buf)
            (List.rev reversed)
        in
        let rec go = function
          | [] -> ()
          | [ last ] -> emit last
          | a :: (b :: _ as rest) ->
              emit a;
              emit (a ^ b);
              go rest
        in
        go chars
  in
  let flush_all () =
    flush_word ();
    flush_run ()
  in
  let n = String.length text in
  let i = ref 0 in
  while !i < n do
    let cp, len = Sqlite_file.fts_utf8_decode text !i in
    i := !i + len;
    if cp < 0 then flush_all ()
    else if Sqlite_file.fts_is_dropped_mark cp then begin
      (* combining mark: dropped under
         remove_diacritics 2; attaches to a token in
         progress, a separator standing alone (the
         unicode61 default-categories rule) *)
      if Buffer.length word = 0 && !run = [] then flush_all ()
    end
    else if Sqlite_file.fts_is_token_cp cp then begin
      let folded = Sqlite_file.fts_fold_cp 2 cp in
      if is_cjk folded then begin
        flush_word ();
        run := folded :: !run
      end
      else begin
        flush_run ();
        Sqlite_file.fts_utf8_encode word folded
      end
    end
    else flush_all ()
  done;
  flush_all ();
  List.rev !tokens

type term = Term of string | Prefix of string | Phrase of string list

let parse_query query =
  let n = String.length query in
  let rec go i acc =
    if i >= n then Ok (List.rev acc)
    else if query.[i] = ' ' || query.[i] = '\t' then go (i + 1) acc
    else if query.[i] = '"' then
      match String.index_from_opt query (i + 1) '"' with
      | None -> other "unterminated fts phrase"
      | Some j -> (
          match
            tokenize (String.sub query (i + 1) (j - i - 1))
          with
          | [] -> other "empty fts phrase"
          | tokens -> go (j + 1) (Phrase tokens :: acc))
    else
      let j =
        let rec scan k =
          if k < n && query.[k] <> ' ' && query.[k] <> '\t' then
            scan (k + 1)
          else k
        in
        scan i
      in
      let word = String.sub query i (j - i) in
      let prefix =
        String.length word > 1 && word.[String.length word - 1] = '*'
      in
      let word =
        if prefix then String.sub word 0 (String.length word - 1)
        else word
      in
      (match tokenize word with
       | [] -> go j acc
       | tokens ->
           let rec add acc = function
             | [ last ] ->
                 (if prefix then Prefix last else Term last) :: acc
             | t :: rest -> add (Term t :: acc) rest
             | [] -> acc
           in
           go j (add acc tokens))
  in
  match go 0 [] with
  | Ok [] -> other "empty fts query"
  | result -> result

(* ---- posting index ---- *)

type doc = {
  key : string;
  mutable row : D.cell list;
  mutable ord : int;
  len : int;
  terms : string list;
}

type index = {
  name : string;
  table : string;
  column : string;
  docs : (string, doc) Hashtbl.t;
  postings : (string, (string * int list) list ref) Hashtbl.t;
  mutable total_len : int;
  mutable fingerprint : string;
  mutable last_added : int;
  mutable last_removed : int;
  mutable source : string;
}

type saved_index = {
  s_table : string;
  s_column : string;
  s_fingerprint : string;
  s_docs : (string * int) list;
  s_postings : (string * (string * int list) list) list;
}

type manager = {
  db_path : string;
  indexes : (string, index) Hashtbl.t;
  saved : (string, saved_index) Hashtbl.t;
  mutable sidecar_loaded : bool;
  mutable persisted : bool;
  mutex : Mutex.t;
}

let create_manager db_path =
  { db_path; indexes = Hashtbl.create 4; saved = Hashtbl.create 4;
    sidecar_loaded = false; persisted = false;
    mutex = Mutex.create () }

let sidecar_path db_path = db_path ^ sidecar_suffix

let row_key_base row =
  let buf = Buffer.create 64 in
  List.iter
    (function
      | D.Null -> Buffer.add_string buf "N;"
      | D.Int i ->
          Buffer.add_string buf "I";
          Buffer.add_string buf (Int64.to_string i);
          Buffer.add_char buf ';'
      | D.Text s ->
          Buffer.add_string buf "T";
          Buffer.add_string buf (string_of_int (String.length s));
          Buffer.add_char buf ':';
          Buffer.add_string buf s;
          Buffer.add_char buf ';')
    row;
  Digest.to_hex (Digest.string (Buffer.contents buf))

(* Doc keys are row-content digests with an occurrence
   suffix, so identical duplicate rows are distinct
   docs and any cell change is a remove+add. *)
let keyed_rows rows =
  let seen = Hashtbl.create 64 in
  List.mapi
    (fun ord row ->
      let base = row_key_base row in
      let occ =
        match Hashtbl.find_opt seen base with
        | Some n -> n
        | None -> 0
      in
      Hashtbl.replace seen base (occ + 1);
      (base ^ "#" ^ string_of_int occ, ord, row))
    rows

let fingerprint_of table column keyed =
  let buf = Buffer.create 256 in
  (* tokenizer version in the fingerprint: a sidecar
     built by another tokenizer never matches, even
     if its magic were current *)
  Buffer.add_string buf tokenizer_version;
  Buffer.add_char buf '\x00';
  Buffer.add_string buf table;
  Buffer.add_char buf '\x00';
  Buffer.add_string buf column;
  List.iter
    (fun (key, _, _) ->
      Buffer.add_char buf '\x00';
      Buffer.add_string buf key)
    keyed;
  Digest.to_hex (Digest.string (Buffer.contents buf))

let cell_text row col_idx =
  match List.nth_opt row col_idx with
  | Some (D.Text s) -> s
  | Some (D.Int i) -> Int64.to_string i
  | _ -> ""

let add_doc idx key ord row col_idx =
  let tokens = tokenize (cell_text row col_idx) in
  let positions = Hashtbl.create 16 in
  List.iteri
    (fun pos token ->
      let cur =
        match Hashtbl.find_opt positions token with
        | Some ps -> ps
        | None -> []
      in
      Hashtbl.replace positions token (pos :: cur))
    tokens;
  let terms =
    Hashtbl.fold (fun token _ acc -> token :: acc) positions []
  in
  List.iter
    (fun token ->
      let ps = List.rev (Hashtbl.find positions token) in
      let cell =
        match Hashtbl.find_opt idx.postings token with
        | Some cell -> cell
        | None ->
            let cell = ref [] in
            Hashtbl.add idx.postings token cell;
            cell
      in
      cell := (key, ps) :: !cell)
    terms;
  let doc =
    { key; row; ord; len = List.length tokens; terms }
  in
  Hashtbl.replace idx.docs key doc;
  idx.total_len <- idx.total_len + doc.len

let remove_doc idx doc =
  List.iter
    (fun token ->
      match Hashtbl.find_opt idx.postings token with
      | None -> ()
      | Some cell ->
          cell :=
            List.filter (fun (key, _) -> key <> doc.key) !cell;
          if !cell = [] then Hashtbl.remove idx.postings token)
    doc.terms;
  Hashtbl.remove idx.docs doc.key;
  idx.total_len <- idx.total_len - doc.len

(* Diff live rows against indexed docs; apply only
   added/removed docs.  Returns true when postings
   changed. *)
let sync_index idx rows col_idx =
  let keyed = keyed_rows rows in
  let live = Hashtbl.create (max 16 (List.length keyed)) in
  List.iter (fun (key, _, _) -> Hashtbl.replace live key ()) keyed;
  let removed =
    Hashtbl.fold
      (fun key doc acc ->
        if Hashtbl.mem live key then acc else doc :: acc)
      idx.docs []
  in
  List.iter (remove_doc idx) removed;
  let added = ref 0 in
  List.iter
    (fun (key, ord, row) ->
      match Hashtbl.find_opt idx.docs key with
      | Some doc ->
          doc.row <- row;
          doc.ord <- ord
      | None ->
          incr added;
          add_doc idx key ord row col_idx)
    keyed;
  (* last_* describe the most recent change, so a
     no-change sync (e.g. stats right after search)
     does not erase them *)
  if !added > 0 || removed <> [] then begin
    idx.last_added <- !added;
    idx.last_removed <- List.length removed
  end;
  idx.fingerprint <- fingerprint_of idx.table idx.column keyed;
  !added > 0 || removed <> []

let empty_index name table column =
  { name; table; column; docs = Hashtbl.create 64;
    postings = Hashtbl.create 64; total_len = 0;
    fingerprint = ""; last_added = 0; last_removed = 0;
    source = "build" }

let saved_of_index idx =
  { s_table = idx.table; s_column = idx.column;
    s_fingerprint = idx.fingerprint;
    s_docs =
      Hashtbl.fold
        (fun key doc acc -> (key, doc.len) :: acc)
        idx.docs [];
    s_postings =
      Hashtbl.fold
        (fun token cell acc -> (token, !cell) :: acc)
        idx.postings [] }

let index_of_saved name saved =
  let idx = empty_index name saved.s_table saved.s_column in
  let terms_of = Hashtbl.create 64 in
  List.iter
    (fun (token, entries) ->
      Hashtbl.replace idx.postings token (ref entries);
      List.iter
        (fun (key, _) ->
          let cur =
            match Hashtbl.find_opt terms_of key with
            | Some ts -> ts
            | None -> []
          in
          Hashtbl.replace terms_of key (token :: cur))
        entries)
    saved.s_postings;
  List.iter
    (fun (key, len) ->
      let terms =
        match Hashtbl.find_opt terms_of key with
        | Some ts -> ts
        | None -> []
      in
      Hashtbl.replace idx.docs key
        { key; row = []; ord = 0; len; terms };
      idx.total_len <- idx.total_len + len)
    saved.s_docs;
  idx.fingerprint <- saved.s_fingerprint;
  idx.source <- "sidecar";
  idx

(* ---- sidecar persistence (best-effort cache) ---- *)

let load_sidecar mgr =
  if not mgr.sidecar_loaded then begin
    mgr.sidecar_loaded <- true;
    let path = sidecar_path mgr.db_path in
    (try
       let ic = open_in_bin path in
       Fun.protect
         ~finally:(fun () -> close_in_noerr ic)
         (fun () ->
           let len = in_channel_length ic in
           if len <= max_sidecar_bytes then begin
             let raw = really_input_string ic len in
             let header_len =
               String.length sidecar_magic + 32 + 1
             in
             if
               String.length raw > header_len
               && String.sub raw 0 (String.length sidecar_magic)
                  = sidecar_magic
             then begin
               let digest =
                 String.sub raw (String.length sidecar_magic) 32
               in
               let payload =
                 String.sub raw header_len
                   (String.length raw - header_len)
               in
               if Digest.to_hex (Digest.string payload) = digest
               then
                 let entries :
                     (string * saved_index) list =
                   Marshal.from_string payload 0
                 in
                 List.iter
                   (fun (name, saved) ->
                     Hashtbl.replace mgr.saved name saved)
                   entries
             end
           end)
     with _ -> ())
  end

let persist mgr =
  load_sidecar mgr;
  Hashtbl.iter
    (fun name idx ->
      Hashtbl.replace mgr.saved name (saved_of_index idx))
    mgr.indexes;
  let entries =
    Hashtbl.fold (fun name saved acc -> (name, saved) :: acc)
      mgr.saved []
  in
  let payload = Marshal.to_string entries [] in
  let path = sidecar_path mgr.db_path in
  let tmp =
    Printf.sprintf "%s.tmp-%d" path (Unix.getpid ())
  in
  mgr.persisted <-
    (try
       let oc = open_out_bin tmp in
       (try
          output_string oc sidecar_magic;
          output_string oc
            (Digest.to_hex (Digest.string payload));
          output_char oc '\n';
          output_string oc payload;
          flush oc;
          Unix.fsync (Unix.descr_of_out_channel oc);
          close_out oc
        with exn ->
          close_out_noerr oc;
          raise exn);
       Unix.rename tmp path;
       (try
          let dir = Filename.dirname path in
          let fd = Unix.openfile dir [ Unix.O_RDONLY ] 0 in
          Fun.protect
            ~finally:(fun () -> Unix.close fd)
            (fun () -> Unix.fsync fd)
        with _ -> ());
       true
     with _ ->
       (try Unix.unlink tmp with _ -> ());
       false)

(* ---- ensure / search / stats ---- *)

let column_index columns column =
  let rec go i = function
    | [] -> None
    | c :: _ when c = column -> Some i
    | _ :: rest -> go (i + 1) rest
  in
  go 0 columns

(* Caller holds mgr.mutex. *)
let ensure_index mgr db name =
  match defs db with
  | Error _ as e -> e
  | Ok all -> (
      match List.find_opt (fun (n, _, _) -> n = name) all with
      | None -> other ("unknown fts index: " ^ name)
      | Some (_, table, column) -> (
          match D.table_columns db table with
          | None -> other ("no such table: " ^ table)
          | Some columns -> (
              match column_index columns column with
              | None -> other ("no such column: " ^ column)
              | Some col_idx -> (
                  match D.select_all_classified db table with
                  | Error _ as e -> e
                  | Ok rows ->
                      let ncols = List.length columns in
                      (match Hashtbl.find_opt mgr.indexes name with
                       | Some idx
                         when idx.table = table
                              && idx.column = column ->
                           if sync_index idx rows col_idx then begin
                             idx.source <- "sync";
                             persist mgr
                           end
                           else if idx.source = "sync" then
                             idx.source <- "cache";
                           Ok (idx, ncols)
                       | _ ->
                           load_sidecar mgr;
                           let keyed = keyed_rows rows in
                           let fp =
                             fingerprint_of table column keyed
                           in
                           let idx =
                             match
                               Hashtbl.find_opt mgr.saved name
                             with
                             | Some saved
                               when saved.s_table = table
                                    && saved.s_column = column
                                    && saved.s_fingerprint = fp ->
                                 let idx =
                                   index_of_saved name saved
                                 in
                                 ignore
                                   (sync_index idx rows col_idx);
                                 idx.last_added <- 0;
                                 idx.last_removed <- 0;
                                 idx
                             | _ ->
                                 let idx =
                                   empty_index name table column
                                 in
                                 ignore
                                   (sync_index idx rows col_idx);
                                 idx
                           in
                           Hashtbl.replace mgr.indexes name idx;
                           if idx.source = "build" then
                             persist mgr
                           else mgr.persisted <- true;
                           Ok (idx, ncols))))))

let leaf_tf_map idx = function
  | Term token -> (
      let map = Hashtbl.create 16 in
      (match Hashtbl.find_opt idx.postings token with
       | None -> ()
       | Some cell ->
           List.iter
             (fun (key, ps) ->
               Hashtbl.replace map key (List.length ps))
             !cell);
      map)
  | Prefix prefix ->
      let map = Hashtbl.create 16 in
      let plen = String.length prefix in
      Hashtbl.iter
        (fun token cell ->
          if
            String.length token >= plen
            && String.sub token 0 plen = prefix
          then
            List.iter
              (fun (key, ps) ->
                let cur =
                  match Hashtbl.find_opt map key with
                  | Some n -> n
                  | None -> 0
                in
                Hashtbl.replace map key (cur + List.length ps))
              !cell)
        idx.postings;
      map
  | Phrase tokens ->
      let map = Hashtbl.create 16 in
      (match tokens with
       | [] -> ()
       | first :: rest ->
           let entries token =
             match Hashtbl.find_opt idx.postings token with
             | None -> []
             | Some cell -> !cell
           in
           let rest_maps =
             List.map
               (fun token ->
                 let m = Hashtbl.create 16 in
                 List.iter
                   (fun (key, ps) -> Hashtbl.replace m key ps)
                   (entries token);
                 m)
               rest
           in
           List.iter
             (fun (key, starts) ->
               let rest_positions =
                 List.map
                   (fun m -> Hashtbl.find_opt m key)
                   rest_maps
               in
               if List.for_all Option.is_some rest_positions then begin
                 let sets =
                   List.map
                     (fun ps ->
                       let s = Hashtbl.create 8 in
                       List.iter
                         (fun p -> Hashtbl.replace s p ())
                         (Option.get ps);
                       s)
                     rest_positions
                 in
                 let count =
                   List.fold_left
                     (fun acc start ->
                       let rec matches offset = function
                         | [] -> true
                         | set :: sets ->
                             Hashtbl.mem set (start + offset)
                             && matches (offset + 1) sets
                       in
                       if matches 1 sets then acc + 1 else acc)
                     0 starts
                 in
                 if count > 0 then Hashtbl.replace map key count
               end)
             (entries first));
      map

(* bm25 hits: (sqlite-signed score, row) ascending
   score, ties in source row order. *)
let search_index idx query limit =
  match parse_query query with
  | Error _ as e -> e
  | Ok terms ->
      let n_docs = Hashtbl.length idx.docs in
      if n_docs = 0 then Ok []
      else begin
        let avg_len =
          let avg =
            float_of_int idx.total_len /. float_of_int n_docs
          in
          if avg <= 0.0 then 1.0 else avg
        in
        let leaves =
          List.map
            (fun term ->
              let tf_map = leaf_tf_map idx term in
              let df = float_of_int (Hashtbl.length tf_map) in
              let idf =
                max 1e-6
                  (log
                     ((float_of_int n_docs -. df +. 0.5)
                      /. (df +. 0.5)))
              in
              (tf_map, idf))
            terms
        in
        let candidates =
          match leaves with
          | [] -> []
          | (first, _) :: rest ->
              Hashtbl.fold
                (fun key _ acc ->
                  if
                    List.for_all
                      (fun (map, _) -> Hashtbl.mem map key)
                      rest
                  then key :: acc
                  else acc)
                first []
        in
        let hits =
          List.filter_map
            (fun key ->
              match Hashtbl.find_opt idx.docs key with
              | None -> None
              | Some doc ->
                  let score =
                    List.fold_left
                      (fun acc (tf_map, idf) ->
                        let tf =
                          float_of_int (Hashtbl.find tf_map key)
                        in
                        acc
                        +. idf *. tf *. 2.2
                           /. (tf
                               +. 1.2
                                  *. (0.25
                                      +. 0.75
                                         *. float_of_int doc.len
                                         /. avg_len)))
                      0.0 leaves
                  in
                  Some (-.score, doc.ord, doc.row))
            candidates
        in
        let hits =
          List.sort
            (fun (a, ord_a, _) (b, ord_b, _) ->
              match compare a b with
              | 0 -> compare ord_a ord_b
              | order -> order)
            hits
        in
        let rec take n acc = function
          | [] -> List.rev acc
          | _ when n <= 0 -> List.rev acc
          | x :: rest -> take (n - 1) (x :: acc) rest
        in
        Ok
          (List.map
             (fun (score, _, row) -> (score, row))
             (take (max 0 limit) [] hits))
      end

let with_manager mgr f =
  Mutex.lock mgr.mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock mgr.mutex) f

let search mgr db name query limit =
  with_manager mgr (fun () ->
      match ensure_index mgr db name with
      | Error _ as e -> e
      | Ok (idx, ncols) ->
          Result.map
            (fun hits -> (ncols, hits))
            (search_index idx query limit))

type stats = {
  docs : int;
  terms : int;
  last_added : int;
  last_removed : int;
  source : string;
  persisted : bool;
}

let stats mgr db name =
  with_manager mgr (fun () ->
      match ensure_index mgr db name with
      | Error _ as e -> e
      | Ok (idx, _) ->
          Ok
            { docs = Hashtbl.length idx.docs;
              terms = Hashtbl.length idx.postings;
              last_added = idx.last_added;
              last_removed = idx.last_removed;
              source = idx.source; persisted = mgr.persisted })

(* Build/persist now (fts_create path). *)
let refresh mgr db name =
  with_manager mgr (fun () ->
      Result.map (fun _ -> ()) (ensure_index mgr db name))

let forget mgr name =
  with_manager mgr (fun () ->
      load_sidecar mgr;
      Hashtbl.remove mgr.indexes name;
      Hashtbl.remove mgr.saved name;
      persist mgr)

(* ---- registry create/drop (shared daemon/embedded) ---- *)

(* Returns [Ok changed]: false when the same
   definition already exists (idempotent). *)
let create db name table column =
  match D.table_columns db table with
  | None -> other ("no such table: " ^ table)
  | Some columns when not (List.mem column columns) ->
      other ("no such column: " ^ column)
  | Some _ -> (
      match defs db with
      | Error _ as e -> e
      | Ok all -> (
          match List.find_opt (fun (n, _, _) -> n = name) all with
          | Some (_, t, c) when t = table && c = column -> Ok false
          | Some _ ->
              other
                ("fts index exists with different definition: "
                 ^ name)
          | None ->
              let ensure =
                if D.table_columns db registry <> None then Ok ()
                else
                  D.create_table_classified db registry
                    [ "name"; "src_table"; "src_column" ]
              in
              (match ensure with
               | Error _ as e -> e
               | Ok () ->
                   Result.map
                     (fun () -> true)
                     (D.insert_classified db registry
                        [ D.Text name; D.Text table;
                          D.Text column ]))))

let drop db name =
  if D.table_columns db registry = None then Ok 0
  else
    D.delete_where_classified db registry (function
      | D.Text n :: _ -> n = name
      | _ -> false)

(* ---- embedded convenience (fresh manager: sidecar
   load or rebuild; hold a manager for incremental
   embedded use) ---- *)

let search_embedded ~db_path db name query limit =
  search (create_manager db_path) db name query limit

let stats_embedded ~db_path db name =
  stats (create_manager db_path) db name

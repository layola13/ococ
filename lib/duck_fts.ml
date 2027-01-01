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
     to the duck file (atomic tmp+rename; no fsync
     since phase 259 -- it is a checksum-verified
     cache, see [persist]),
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
   (phase 202; bare rd2 then, bare rd1 since
   phase 215) is unicode61
   classification/folding (the phase-66/74/75 tables
   in [Duck_tokenizer]: case folding plus Latin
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

   Phase 203 widens the query syntax to FTS5 shape
   and the index to multiple columns.  Grammar:
   uppercase AND/OR/NOT (binary NOT only -- a
   leading NOT is an error, as in FTS5), parentheses
   (a parenthesized group joins only via an explicit
   operator), [NEAR(leaf leaf ..., n)] (default
   distance 10; distance is the token count between
   the end of the earliest-starting leaf and the
   start of the latest-starting leaf, same column),
   prefix phrases (["alpha bet"*]), plus the old
   implicit-AND / [term*] / ["phrase"] shapes.
   Lowercase and/or/not/near stay ordinary terms.
   Scoring is structural as in FTS5 bm25: a leaf
   contributes only when the subexpression holding
   it matches (the right side of NOT never
   contributes; a non-matching OR branch does not
   contribute leaves that happen to be present),
   and a NEAR leaf's tf counts only occurrences
   participating in a matching combination (its
   idf still uses plain leaf df).
   Registration takes a comma-separated column list
   ([title,body] in the registry [src_column]);
   postings carry per-column positions, phrase and
   NEAR never cross a column boundary, document
   length is over all indexed columns, and bm25
   column weights (missing = 1.0, extra ignored)
   scale each column's tf inside the saturation,
   exactly the [bm25(ft, w1, w2, ...)] shape.
   Sidecar magic DUCKFTS3 (per-column postings); an
   older sidecar is rebuilt, never trusted.

   Phase 204 adds FTS5 column-filter syntax:
   [title: alpha] and [{title body}: alpha]
   restrict every leaf under the filter to
   occurrences in the named columns -- hit set,
   weighted tf and leaf df/idf alike, as FTS5
   bm25 does.  The target may be a term, prefix,
   phrase, NEAR group or parenthesized group;
   filters nest through parentheses by
   intersection, never directly.  Column names
   are case-insensitive and may be quoted; a
   table column that is not indexed matches
   nothing (FTS5 UNINDEXED shape), a name that is
   not a table column is a [no such column]
   error.  Per-column postings already carry what
   filters need, so the sidecar format is
   unchanged.

   Phase 205 adds the FTS5 initial-token shape
   [^term] / [^"phrase"] (only occurrences
   starting at position 0 of a column count --
   hit set, weighted tf and df alike; composes
   with column filters, [title: ^alpha]) and the
   [snippet] / [highlight] auxiliary functions:
   marks are the occurrences of leaves under
   matching subexpressions (NOT's right side
   never marks, a non-matching OR branch does
   not mark, NEAR marks only participating
   occurrences, a phrase marks its whole span),
   [highlight] of an out-of-range column is the
   empty string, [snippet] windows at most
   [tokens] tokens (clamped 1..64) with ellipsis
   on truncation, a negative column picks the
   column whose best window covers the most
   distinct leaves, and a column past the last
   indexed column is a [column index out of
   range] error.  Column indexes are indexed-
   column indexes (the bm25 weight order).  The
   sidecar format is unchanged.

   Phase 206 adds an optional porter stemming
   tokenizer, selectable at registration
   ([create_with_tokenizer], daemon [fts_create]
   fourth argument); the default then stayed
   the phase-202 unicode61 rd2 + CJK tokenizer
   (bare rd1 since phase 215).
   Accepted specs are [unicode61] / [unicode61
   remove_diacritics 2] / [porter] / [porter
   unicode61] / [porter unicode61
   remove_diacritics 2], the FTS5
   [tokenize='porter unicode61
   remove_diacritics 2'] shape; other tokenizers
   and rd values are refused.  Stemming is the
   classic Porter algorithm as sqlite's porter
   tokenizer applies it ([Duck_tokenizer.fts_porter_stem],
   differentially exact against sqlite 3.45.1
   since phase 66), byte-wise on the folded
   token, identically on index and query sides,
   prefix leaves included (sqlite stems the
   prefix token too).  Folding runs first; porter
   applies only to non-CJK word tokens, CJK
   unigram/bigram tokens pass through unchanged.
   The choice lives in a side registry table
   [_duck_fts_tok] (absent row then meant the
   bare default; since phase 215 it is the
   legacy rd2 form -- see below -- and the
   [fts_list] triple keeps its shape);
   re-registering with a different
   tokenizer is a different-definition error, the
   tokenizer-less [create] keeps an existing
   index's tokenizer, and [drop] removes the
   tokenizer row.  Sidecar magic DUCKFTS4, each
   saved index carries its tokenizer and the
   fingerprint includes it, so a sidecar built
   under another tokenizer (or an old-magic
   sidecar) is rebuilt, never trusted.

   Phase 207 adds the ascii and trigram
   tokenizers, selectable the same way.  [ascii]
   is sqlite's: a token byte is an ASCII
   letter/digit or any byte >= 0x80 (non-ASCII
   runs join adjacent ASCII letters into one
   token), only ASCII A-Z folds, every other
   byte separates -- no diacritic folding, no
   non-ASCII case folding.  [trigram] is
   sqlite's: every character counts, separators
   included, tokens are the overlapping
   3-character windows of the folded character
   stream (rd0 case fold; [remove_diacritics
   1/2] drops combining marks and folds rd2;
   [case_sensitive 1] keeps case and refuses
   remove_diacritics >= 1).  Query words and
   phrases tokenize identically, so a trigram
   term is a phrase of its trigrams (substring
   matching), a term under 3 characters
   tokenizes to nothing and matches nothing
   (zero-token NEAR leaves are dropped), and a
   trailing [*] prefixes the last trigram.
   A bare word tokenizing to several tokens is
   a phrase under ascii/trigram ([foo_bar] =
   ["foo bar"], as in sqlite); a zero-token
   word/phrase/[^term] is a never-matching leaf
   under every tokenizer.  [porter ascii] /
   [porter trigram] are refused unsupported.
   The sidecar format is unchanged (DUCKFTS4);
   the fingerprint and saved tokenizer string
   distinguish the new tokenizers.

   Phase 208 adds the unicode61 options:
   [remove_diacritics 0/1] (the duck default
   then stayed rd2, where sqlite's bare
   [unicode61] defaults to rd1; phase 215
   aligns the bare default to rd1),
   [categories '...'], [tokenchars '...'] and
   [separators '...'], in any order, repeated
   remove_diacritics/categories last-wins,
   tokenchars/separators groups accumulating in
   argument order (later groups win per exact
   codepoint), with or without [porter]
   ([porter unicode61 remove_diacritics 0]).
   Classification and folding reuse the
   phase-66/75 tables in [Duck_tokenizer]
   ([fts_unicode61_is_token], [fts_fold_cp]):
   rd0 keeps diacritics and combining marks in
   the token with case folding still on, rd1
   folds the Latin range sqlite's table covers
   ([ā] folds, [ế] does not); a listed
   codepoint is a token character iff its
   category matches an entry, an unlisted one
   (Han included) iff the entry list is
   non-empty, so [categories ''] separates
   everything; entries naming no listed
   category ([XX], [l*]) are accepted and match
   nothing listed, a bad subcategory ([Lx]) is
   a constructor error, values must be
   single-quoted as in sqlite's tokenize
   directive.  A standalone combining mark
   starts a token only when Mn is in the
   categories set -- under rd >= 1 that token
   is the empty term sqlite indexes (a
   zero-token query still matches nothing, via
   a NUL sentinel term no index can hold).
   The CJK layer applies to CJK codepoints the
   options classify as token characters, so
   [categories 'L* N*'] keeps substring search
   (sqlite holds one whole-run token there),
   [categories ''] and [separators] naming a
   CJK character cut the run, and
   [tokenchars '-'] does not join CJK segments
   into one token.  The canonical spec string
   in [_duck_fts_tok] and the sidecar
   fingerprint distinguish every option set;
   the sidecar format is unchanged (DUCKFTS4).

   Phase 215 aligns the bare unicode61 (and bare
   porter / porter unicode61) remove_diacritics
   default with sqlite: rd1, where phases 202-214
   used rd2.  Categories/tokenchars/separators
   without an explicit rd likewise default to
   rd1.  Explicit rd0/1/2, ascii and trigram are
   unchanged.  Migration is keep-old: a pre-215
   index keeps rd2, because the pre-215 registry
   forms are unambiguous under the new grammar
   and new code never writes them -- an absent
   [_duck_fts_tok] row reads as explicit
   [unicode61 remove_diacritics 2] and a [porter]
   row as [porter unicode61 remove_diacritics
   2].  New bare registrations store an explicit
   rd1 row ([unicode61 remove_diacritics 1] /
   [porter unicode61 remove_diacritics 1]) so
   they cannot be confused with the legacy forms;
   the canonical/stats strings still read
   [unicode61] / [porter], while a legacy index
   reports its explicit rd2 canonical string.
   Re-registering a legacy index with a bare
   (rd1) spec is a different-definition error,
   with explicit rd2 it is idempotent, the
   tokenizer-less [create] keeps rd2, and drop +
   recreate is the explicit migration to rd1.
   Sidecar magic DUCKFTS5 and a new fingerprint
   tokenizer version, so a pre-215 sidecar
   (whose saved [unicode61]/[porter] strings
   meant rd2) is ignored and rebuilt under the
   registry-resolved semantics, never trusted.

   Sidecar persistence is best-effort: if the
   sidecar cannot be written (read-only directory)
   search still answers correctly from memory and
   the next process rebuilds; [stats] reports
   whether the last persist landed.  Phase 254:
   the sidecar payload is a compact binary encoding
   (DUCKFTS6) behind a magic + digest header,
   size-bounded and digest-checked before decoding,
   decoded straight into the live index (the
   Marshal graph of DUCKFTS5 cost ~90ms and ~36MB
   of major heap on the 20k-doc shape before
   [index_of_saved] even ran); it is a same-binary
   cache format, not an interchange format. *)

module D = Duck_db

let registry = "_duck_fts"
let tok_registry = "_duck_fts_tok"
let sidecar_suffix = ".ftsidx"
(* Phase 202: bumped from DUCKFTS1 with the
   tokenizer widening.  Phase 203: DUCKFTS3 for
   per-column postings.  Phase 206: DUCKFTS4,
   saved indexes carry their tokenizer.
   Phase 215: DUCKFTS5, the bare unicode61 /
   porter default moved rd2 -> rd1, so a
   pre-215 sidecar's saved [unicode61] /
   [porter] strings meant rd2 and must not be
   trusted under the new reading.  Phase 254:
   DUCKFTS6, compact binary payload with doc
   ordinals and a source-file stat for the
   trust fast path.  An old-magic sidecar is
   ignored and rebuilt. *)
let sidecar_magic = "DUCKFTS6\n"
(* phase 264: lane128 doc keys -- the version
   bump makes a pre-264 sidecar's fingerprint
   mismatch by construction, so it re-diffs
   (remove+add under the new keys) instead of
   being trusted with MD5-era keys *)
(* phase 278: lenq4 -- doc lengths are quarter-token
   units (see [doc_len_units]); the bump makes a
   pre-278 sidecar's fingerprint mismatch so its
   token-count lengths are rebuilt, never mixed
   with quarter units in one avg_len *)
let tokenizer_version = "tok5-unicode61rd1-cjkbigram-lane128-lenq4"
let max_sidecar_bytes = 256 * 1024 * 1024

let other message = Error (D.classified D.Other_error message)

(* Phase 206: selectable tokenizer.  [Unicode61]
   is the bare default (unicode61
   remove_diacritics 1 folding since phase 215,
   sqlite's bare default; phases 202-214 used
   rd2 -- see the legacy forms below -- plus CJK
   bigrams); [Porter] is bare porter (porter
   unicode61 rd1, also sqlite's default) and
   stems non-CJK word tokens with the classic
   Porter algorithm after folding.
   Phase 207: [Ascii] is sqlite's ascii
   tokenizer; [Trigram (case_sensitive,
   remove_diacritics)] is sqlite's trigram
   tokenizer with its two options.
   Phase 208: [Unicode61_opts (porter, opts)]
   is unicode61 with explicit options
   (remove_diacritics 0/1/2, categories,
   tokenchars/separators overrides -- the
   phase-75 [Duck_tokenizer.unicode61_options]
   record); the plain rd1/no-options form
   normalizes to [Unicode61] / [Porter], and an
   explicit rd2 plain form stays
   [Unicode61_opts] so its canonical string
   carries the rd2. *)
type unicode61_options = Duck_tokenizer.unicode61_options

type tokenizer =
  | Unicode61
  | Porter
  | Unicode61_opts of bool * unicode61_options
  | Ascii
  | Trigram of bool * int

let default_u61_options : unicode61_options =
  { Duck_tokenizer.u61_remove_diacritics = 1;
    u61_categories = None;
    u61_overrides = [] }

(* Phase 215 keep-old migration: the pre-215
   bare defaults were rd2.  An absent
   [_duck_fts_tok] row and a bare [porter] row
   are the only registry forms that meant rd2
   without saying so; new registrations never
   write either form (bare registrations store
   an explicit rd1 row), so both read back as
   these explicit-rd2 tokenizers forever. *)
let legacy_u61_options : unicode61_options =
  { Duck_tokenizer.u61_remove_diacritics = 2;
    u61_categories = None;
    u61_overrides = [] }

let legacy_unicode61 =
  Unicode61_opts (false, legacy_u61_options)

let legacy_porter = Unicode61_opts (true, legacy_u61_options)

(* (porter, options) for the unicode61 family;
   [None] for ascii/trigram *)
let u61_of_tokenizer = function
  | Unicode61 -> Some (false, default_u61_options)
  | Porter -> Some (true, default_u61_options)
  | Unicode61_opts (porter, opts) -> Some (porter, opts)
  | Ascii | Trigram _ -> None

let string_of_tokenizer = function
  | Unicode61 -> "unicode61"
  | Porter -> "porter"
  | Unicode61_opts (porter, opts) ->
      (if porter then "porter unicode61" else "unicode61")
      ^ " remove_diacritics "
      ^ string_of_int opts.Duck_tokenizer.u61_remove_diacritics
      ^ (match opts.Duck_tokenizer.u61_categories with
         | None -> ""
         | Some entries ->
             " categories '" ^ String.concat " " entries ^ "'")
      ^ String.concat ""
          (List.map
             (fun (is_tokenchars, chars) ->
               (if is_tokenchars then " tokenchars '"
                else " separators '")
               ^ chars ^ "'")
             opts.Duck_tokenizer.u61_overrides)
  | Ascii -> "ascii"
  | Trigram (case_sensitive, rd) ->
      "trigram"
      ^ (if case_sensitive then " case_sensitive 1" else "")
      ^ if rd > 0 then
          " remove_diacritics " ^ string_of_int rd
        else ""

(* Registry storage string: bare forms store an
   explicit rd1 pin so a new bare registration
   can never be confused with a legacy absent
   row / [porter] row; every other tokenizer
   stores its canonical string (which already
   carries its rd / options). *)
let registry_string_of_tokenizer = function
  | Unicode61 -> "unicode61 remove_diacritics 1"
  | Porter -> "porter unicode61 remove_diacritics 1"
  | tokenizer -> string_of_tokenizer tokenizer

(* Spec words: bare words and single-quoted
   values ([categories 'L* N*'], [tokenchars
   '-_']), as in sqlite's tokenize directive.
   A quoted value must close and be followed by
   whitespace or the end; a quote inside a bare
   word is a constructor error.  Returns
   [(word, was_quoted)] pairs. *)
let spec_words spec =
  let n = String.length spec in
  let is_ws c = c = ' ' || c = '\t' in
  let rec go i acc =
    if i >= n then Ok (List.rev acc)
    else if is_ws spec.[i] then go (i + 1) acc
    else if spec.[i] = '\'' then
      match String.index_from_opt spec (i + 1) '\'' with
      | None -> other "error in tokenizer constructor"
      | Some j ->
          if j + 1 < n && not (is_ws spec.[j + 1]) then
            other "error in tokenizer constructor"
          else
            go (j + 1)
              ((String.sub spec (i + 1) (j - i - 1), true)
               :: acc)
    else
      let rec scan k =
        if k < n && not (is_ws spec.[k]) then scan (k + 1)
        else k
      in
      let j = scan i in
      let word = String.sub spec i (j - i) in
      if String.contains word '\'' || String.contains word '"'
      then other "error in tokenizer constructor"
      else go j ((word, false) :: acc)
  in
  go 0 []

let tokenizer_of_string spec =
  let constructor_error =
    other "error in tokenizer constructor"
  in
  (* categories value: whitespace-separated
     entries, each truncated to two characters
     and validated as sqlite's constructor does
     ([Duck_tokenizer.fts_categories_entry_ok]) *)
  let parse_categories value =
    if
      String.contains value '\n' || String.contains value '\r'
    then constructor_error
    else
      let words =
        value |> String.split_on_char ' '
        |> List.concat_map (String.split_on_char '\t')
        |> List.filter (fun word -> word <> "")
      in
      let rec go acc = function
        | [] -> Ok (List.rev acc)
        | word :: rest ->
            if String.length word < 2 then constructor_error
            else
              let entry = String.sub word 0 2 in
              if Duck_tokenizer.fts_categories_entry_ok entry
              then go (entry :: acc) rest
              else constructor_error
      in
      go [] words
  in
  (* unicode61 options in any order: repeated
     remove_diacritics/categories last-wins,
     tokenchars/separators groups accumulate in
     argument order, as sqlite's constructor
     takes them (phase 75 probes).  The default
     remove_diacritics is 1, sqlite's bare
     unicode61 / porter default (phase 215;
     phases 202-214 defaulted to 2). *)
  let parse_u61 porter options =
    let rec go rd categories overrides = function
      | [] ->
          let overrides =
            List.filter
              (fun (_, chars) -> chars <> "")
              (List.rev overrides)
          in
          if
            rd = 1 && categories = None && overrides = []
          then Ok (if porter then Porter else Unicode61)
          else
            Ok
              (Unicode61_opts
                 ( porter,
                   { Duck_tokenizer.u61_remove_diacritics = rd;
                     u61_categories = categories;
                     u61_overrides = overrides } ))
      | (name, false) :: (value, quoted) :: rest -> (
          match String.lowercase_ascii name with
          | "remove_diacritics" when not quoted -> (
              match value with
              | "0" -> go 0 categories overrides rest
              | "1" -> go 1 categories overrides rest
              | "2" -> go 2 categories overrides rest
              | _ -> constructor_error)
          | "categories" when quoted -> (
              match parse_categories value with
              | Ok entries ->
                  go rd (Some entries) overrides rest
              | Error _ as e -> e)
          | ("tokenchars" | "separators") as kind
            when quoted ->
              if Duck_tokenizer.fts_override_chars_ok value
              then
                go rd categories
                  ((kind = "tokenchars", value) :: overrides)
                  rest
              else constructor_error
          | _ -> constructor_error)
      | _ -> constructor_error
    in
    go 1 None [] options
  in
  match spec_words spec with
  | Error _ as e -> e
  | Ok words -> (
      let lower (word, quoted) =
        if quoted then word else String.lowercase_ascii word
      in
      match words with
      | [ (name, false) ] when lower (name, false) = "porter" ->
          Ok Porter
      | (name, false) :: rest
        when lower (name, false) = "porter" -> (
          match rest with
          | (base, false) :: options
            when lower (base, false) = "unicode61" ->
              parse_u61 true options
          | (base, false) :: _
            when lower (base, false) = "ascii"
                 || lower (base, false) = "trigram" ->
              other
                ("unsupported fts tokenizer: porter "
                 ^ lower (base, false))
          | _ -> constructor_error)
      | (name, false) :: options
        when lower (name, false) = "unicode61" ->
          parse_u61 false options
      | [ (name, false) ] when lower (name, false) = "ascii" ->
          Ok Ascii
      | (name, false) :: options
        when lower (name, false) = "trigram" ->
          (* [case_sensitive 0/1] and
             [remove_diacritics 0/1/2] pairs in
             either order, repeated options
             last-wins, as sqlite's constructor
             takes them; case_sensitive 1 with
             remove_diacritics >= 1 is a
             constructor error there *)
          let rec parse case_sensitive rd = function
            | [] ->
                if case_sensitive && rd >= 1 then
                  constructor_error
                else Ok (Trigram (case_sensitive, rd))
            | (name, false) :: (value, false) :: rest -> (
                match String.lowercase_ascii name with
                | "case_sensitive" -> (
                    match value with
                    | "0" -> parse false rd rest
                    | "1" -> parse true rd rest
                    | _ -> constructor_error)
                | "remove_diacritics" -> (
                    match value with
                    | "0" -> parse case_sensitive 0 rest
                    | "1" -> parse case_sensitive 1 rest
                    | "2" -> parse case_sensitive 2 rest
                    | _ -> constructor_error)
                | _ -> constructor_error)
            | _ -> constructor_error
          in
          parse false 0 options
      | (name, false) :: _
        when lower (name, false) = "ascii" ->
          constructor_error
      | (word, _) :: _ -> other ("no such tokenizer: " ^ word)
      | [] -> constructor_error)

(* Classic Porter stemmer as sqlite's FTS5 porter
   tokenizer applies it (see Duck_tokenizer). *)
let porter_stem = Duck_tokenizer.fts_porter_stem

let defs db =
  if D.table_columns db registry = None then Ok []
  else
    Result.map
      (List.filter_map (function
        | [ D.Text name; D.Text table; D.Text column ] ->
            Some (name, table, column)
        | _ -> None))
      (D.select_all_classified db registry)

(* Tokenizer registered for [name].  Phase 215
   keep-old migration: an absent side registry
   (or row) is a pre-215 bare registration and
   reads as explicit rd2 ([legacy_unicode61]),
   and a bare [porter] row -- which only pre-215
   code wrote -- reads as explicit porter rd2
   ([legacy_porter]).  New registrations always
   store a row carrying their rd (bare forms
   store the explicit rd1 pin), so no new index
   can be misread as legacy.  A stored
   [unicode61] row was never written by pre-215
   code and reads as the bare rd1 spec. *)
let tokenizer_of db name =
  if D.table_columns db tok_registry = None then
    Ok legacy_unicode61
  else
    match D.select_all_classified db tok_registry with
    | Error _ as e -> e
    | Ok rows -> (
        match
          List.find_map
            (function
              | [ D.Text n; D.Text spec ] when n = name ->
                  Some spec
              | _ -> None)
            rows
        with
        | None -> Ok legacy_unicode61
        | Some "porter" -> Ok legacy_porter
        | Some spec -> tokenizer_of_string spec)

let defs_with_tokenizer db =
  match defs db with
  | Error _ as e -> e
  | Ok all ->
      let rec go acc = function
        | [] -> Ok (List.rev acc)
        | (name, table, column) :: rest -> (
            match tokenizer_of db name with
            | Error _ as e -> e
            | Ok tokenizer ->
                go ((name, table, column, tokenizer) :: acc) rest)
      in
      go [] all

(* Phase 202 tokenizer: unicode61 (classification
   [Duck_tokenizer.fts_is_token_cp], folding
   [fts_fold_cp] at the registered
   remove_diacritics -- bare rd1 since phase 215,
   rd2 before -- combining marks dropped as
   sqlite drops them) plus a CJK layer.  A run of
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

(* Phase 205: tokens carry byte spans in the
   original text, for snippet/highlight rendering.
   A word token spans its first to last token
   character (combining marks inside or trailing
   the word are inside the span); a CJK unigram
   spans its character, a bigram spans both
   characters.

   Phase 208: the unicode61 options parameterize
   classification ([Duck_tokenizer.
   fts_unicode61_is_token]: categories plus
   tokenchars/separators overrides) and folding
   ([fts_fold_cp] at the option's
   remove_diacritics).  A combining mark
   attaches to a token in progress whatever the
   options say -- kept in the token under rd0,
   dropped under rd >= 1 -- and standing alone
   starts a token only when its category (Mn)
   is in the categories set (the empty term
   under rd >= 1, as sqlite indexes it); it is
   a separator otherwise.  The CJK layer applies
   to CJK codepoints classified as token
   characters. *)
(* Phase 258: emit-callback core so the index
   build path ([tokenize_with]) collects bare
   token strings instead of (token, lo, hi)
   tuples plus a mapping pass -- about 125
   transient words per doc on the 20k shape.
   Emission order and spans are unchanged. *)
(* Phase 260: FNV-1a over folded token bytes,
   computed during the ASCII scan so the index
   build's distinct-token grouping probes its
   slot table without re-hashing (or even
   materializing) each token string.  Internal
   only: slot placement, never persisted. *)
(* Phase 265: cheap grouping hash -- length,
   first four folded bytes and last folded byte.
   The FNV form paid a serial multiply per byte
   of every token on the build scan; grouping
   only needs same-token equality (probe compares
   resolve collisions) and the hash is internal
   (slot placement / cell cache, never
   persisted).  Every path that hashes a token
   (span scans, materialized tokens, the C
   grouping) computes this exact function of the
   folded bytes, so span and materialized forms
   of one token still group together. *)
let token_hash_of_span text lo len =
  let b0 =
    if len > 0 then begin
      let c = Char.code (String.unsafe_get text lo) in
      if c >= 0x41 && c <= 0x5a then c + 32 else c
    end
    else 0
  in
  let b1 =
    if len > 1 then begin
      let c = Char.code (String.unsafe_get text (lo + 1)) in
      if c >= 0x41 && c <= 0x5a then c + 32 else c
    end
    else 0
  in
  let b2 =
    if len > 2 then begin
      let c = Char.code (String.unsafe_get text (lo + 2)) in
      if c >= 0x41 && c <= 0x5a then c + 32 else c
    end
    else 0
  in
  let b3 =
    if len > 3 then begin
      let c = Char.code (String.unsafe_get text (lo + 3)) in
      if c >= 0x41 && c <= 0x5a then c + 32 else c
    end
    else 0
  in
  let pack =
    if len >= 4 then (b0 lsl 24) lor (b1 lsl 16) lor (b2 lsl 8) lor b3
    else if len = 3 then (b0 lsl 16) lor (b1 lsl 8) lor b2
    else if len = 2 then (b0 lsl 8) lor b1
    else b0
  in
  let last =
    if len > 0 then begin
      let c =
        Char.code (String.unsafe_get text (lo + len - 1))
      in
      (if c >= 0x41 && c <= 0x5a then c + 32 else c) lsl 16
    end
    else 0
  in
  (len * 2654435761) lxor pack lxor last

(* Phase 265: A/B / rollback knob for the C
   grouping path in [add_doc_single_col]. *)
let build_group_c_enabled = ref true

let token_hash_of_string s =
  token_hash_of_span s 0 (String.length s)

(* Phase 265: C ASCII scan + distinct grouping
   into a reusable int scratch ([nt; fallback;
   nd; per-distinct lo/len/hash/has_upper/count])
   plus the token->distinct sequence; emission
   identical to [tokenize_ascii_span_fast]
   below, including the non-ASCII fallback
   point.  See duck_stubs.c. *)
external ascii_group :
  string -> int array -> int array -> unit
  = "ocaml_duck_ascii_group"

(* Phase 265: C single-column posting-entry
   encode; returns the new position, -1 on a
   shape mismatch, -2 when the writer must grow.
   Byte-identical to the general encode loop.
   See duck_stubs.c. *)
external encode_entries :
  int array -> int -> int -> Bytes.t -> int -> int -> int
  = "ocaml_duck_encode_entries_bc"
    "ocaml_duck_encode_entries"

(* [emit_span text lo hi hash has_upper] receives
   a standalone ASCII run in place (phase 260):
   the build path groups by span and materializes
   only distinct tokens.  Callers that need token
   strings pass a materializing [emit_span]. *)
let tokenize_u61_gen emit emit_span
    (opts : unicode61_options) text =
  let rd = opts.Duck_tokenizer.u61_remove_diacritics in
  let word = Buffer.create 16 in
  (* a token started by a standalone mark under
     rd >= 1 emits nothing yet but is a token
     (the empty term) until a token character
     joins it or a separator flushes it *)
  let word_started = ref false in
  let word_lo = ref 0 in
  let word_hi = ref 0 in
  let flush_word () =
    if !word_started || Buffer.length word > 0 then begin
      emit (Buffer.contents word) !word_lo !word_hi;
      Buffer.clear word;
      word_started := false
    end
  in
  (* current CJK run, (encoded chunk, lo, hi)
     reversed; a chunk is the folded character
     plus any rd0 combining marks that attached *)
  let run = ref [] in
  let flush_run () =
    match !run with
    | [] -> ()
    | reversed ->
        run := [];
        let chars = List.rev reversed in
        let rec go = function
          | [] -> ()
          | [ (last, lo, hi) ] -> emit last lo hi
          | (a, alo, ahi) :: ((b, _, bhi) :: _ as rest) ->
              emit a alo ahi;
              emit (a ^ b) alo bhi;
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
  (* Phase 258: ASCII run fast path for the plain
     options shape (default categories, no
     tokenchars/separators overrides -- the
     registered default and every bare unicode61 /
     porter index).  For cp < 128 the general path
     below reduces to exactly this: never a dropped
     mark (marks start at 0x300), token character
     iff [0-9A-Za-z] (the first probed ranges),
     fold A-Z by +32 at every remove_diacritics,
     never CJK.  A maximal ASCII alnum run joins
     any word in progress (including one started
     by a standalone mark) after flushing a CJK
     run; a maximal ASCII separator run flushes
     both.  Spans and emission order are the
     general path's.  This was about 1.0s of the
     1.3s full build on the 20k-doc shape: three
     table searches plus a decode tuple per
     character. *)
  let plain =
    opts.Duck_tokenizer.u61_categories = None
    && opts.Duck_tokenizer.u61_overrides = []
  in
  let is_ascii_alnum b =
    (b >= 0x30 && b <= 0x39)
    || (b >= 0x41 && b <= 0x5a)
    || (b >= 0x61 && b <= 0x7a)
  in
  while !i < n do
    let lo = !i in
    let byte = Char.code text.[lo] in
    if plain && byte < 128 then begin
      if is_ascii_alnum byte then begin
        (* Phase 260: one pass over the run with
           unsafe reads, folding into the token
           hash as it goes; the standalone shape
           emits the span in place. *)
        let rec scan j has_upper =
          if j < n then begin
            let b = Char.code (String.unsafe_get text j) in
            if
              (b >= 0x30 && b <= 0x39)
              || (b >= 0x41 && b <= 0x5a)
              || (b >= 0x61 && b <= 0x7a)
            then
              scan (j + 1)
                (has_upper || (b >= 0x41 && b <= 0x5a))
            else (j, has_upper)
          end
          else (j, has_upper)
        in
        let j, has_upper = scan lo false in
        let hash = token_hash_of_span text lo (j - lo) in
        flush_run ();
        (* Phase 259: a standalone ASCII run closed
           by an ASCII separator or end of text is
           the whole token: emit it directly instead
           of copying through [word] and back out
           with [Buffer.contents].  A following
           non-ASCII byte could be a combining mark
           joining the word, so that shape keeps the
           buffer path; spans and emission are
           unchanged.  Phase 260: the direct emit
           is a span; string callers materialize in
           their [emit_span]. *)
        if
          (not !word_started)
          && Buffer.length word = 0
          && (j >= n
              || (let b = Char.code text.[j] in
                  b < 128 && not (is_ascii_alnum b)))
        then begin
          emit_span text lo j hash has_upper;
          i := j
        end
        else begin
          if not !word_started && Buffer.length word = 0 then
            word_lo := lo;
          word_started := true;
          word_hi := j;
          if has_upper then
            for k = lo to j - 1 do
              let b = Char.code text.[k] in
              Buffer.add_char word
                (Char.chr
                   (if b >= 0x41 && b <= 0x5a then b + 32
                    else b))
            done
          else Buffer.add_substring word text lo (j - lo);
          i := j
        end
      end
      else begin
        flush_all ();
        let rec skip j =
          if j < n then begin
            let b = Char.code (String.unsafe_get text j) in
            if b < 128 && not (is_ascii_alnum b) then
              skip (j + 1)
            else j
          end
          else j
        in
        i := skip lo
      end
    end
    else
    let cp, len = Duck_tokenizer.fts_utf8_decode text !i in
    i := !i + len;
    if cp < 0 then flush_all ()
    else if Duck_tokenizer.fts_is_dropped_mark cp then begin
      if !word_started || Buffer.length word > 0 then begin
        if rd = 0 then Duck_tokenizer.fts_utf8_encode word cp;
        word_hi := !i
      end
      else if !run <> [] then begin
        match !run with
        | (chunk, clo, _) :: rest ->
            let chunk =
              if rd = 0 then begin
                let buf = Buffer.create 8 in
                Buffer.add_string buf chunk;
                Duck_tokenizer.fts_utf8_encode buf cp;
                Buffer.contents buf
              end
              else chunk
            in
            run := (chunk, clo, !i) :: rest
        | [] -> ()
      end
      else if
        match opts.Duck_tokenizer.u61_categories with
        | None -> false
        | Some _ ->
            Duck_tokenizer.fts_unicode61_is_token
              { opts with Duck_tokenizer.u61_overrides = [] }
              cp
      then begin
        word_started := true;
        word_lo := lo;
        word_hi := !i;
        if rd = 0 then Duck_tokenizer.fts_utf8_encode word cp
      end
      else flush_all ()
    end
    else if Duck_tokenizer.fts_unicode61_is_token opts cp then begin
      let folded = Duck_tokenizer.fts_fold_cp rd cp in
      if is_cjk folded then begin
        flush_word ();
        let buf = Buffer.create 4 in
        Duck_tokenizer.fts_utf8_encode buf folded;
        run := (Buffer.contents buf, lo, !i) :: !run
      end
      else begin
        flush_run ();
        if not !word_started && Buffer.length word = 0 then
          word_lo := lo;
        word_started := true;
        word_hi := !i;
        Duck_tokenizer.fts_utf8_encode word folded
      end
    end
    else flush_all ()
  done;
  flush_all ()

(* Materialize a phase-260 span emit: the folded
   token string, exactly the phase-259 direct
   emit. *)
let materialize_span text lo hi has_upper =
  if has_upper then
    String.init (hi - lo) (fun k ->
        let b = Char.code text.[lo + k] in
        Char.chr
          (if b >= 0x41 && b <= 0x5a then b + 32 else b))
  else String.sub text lo (hi - lo)

let tokenize_spans_u61 opts text =
  let tokens = ref [] in
  tokenize_u61_gen
    (fun token lo hi -> tokens := (token, lo, hi) :: !tokens)
    (fun text lo hi _hash has_upper ->
      tokens :=
        (materialize_span text lo hi has_upper, lo, hi)
        :: !tokens)
    opts text;
  List.rev !tokens

let tokenize_spans text =
  tokenize_spans_u61 default_u61_options text

let tokenize text =
  List.map (fun (token, _, _) -> token) (tokenize_spans text)

(* Phase 206: porter stems non-CJK word tokens
   only; CJK unigram/bigram tokens (all-CJK by
   construction in [tokenize_spans_u61]) pass
   through unchanged.  Phase 208: the same for
   porter with unicode61 options; stemming is
   byte-wise on the folded token, tokenchars
   punctuation included, as sqlite's porter
   tokenizer applies it. *)
let stem_token tokenizer token =
  match u61_of_tokenizer tokenizer with
  | Some (true, _) ->
      let n = String.length token in
      let rec has_cjk i =
        if i >= n then false
        else
          let cp, len = Duck_tokenizer.fts_utf8_decode token i in
          (cp >= 0 && is_cjk cp) || has_cjk (i + len)
      in
      if
        has_cjk 0
        && (match tokenizer with
            | Ascii | Trigram _ -> false
            | Unicode61 | Porter | Unicode61_opts _ -> true)
      then token else porter_stem token
  | _ -> token

(* Phase 207 ascii tokenizer, byte-wise as
   sqlite's: a token byte is an ASCII letter or
   digit or any byte >= 0x80, ASCII A-Z folds to
   lowercase, every other byte separates. *)
let tokenize_spans_ascii text =
  let tokens = ref [] in
  let buf = Buffer.create 16 in
  let lo = ref 0 in
  let flush hi =
    if Buffer.length buf > 0 then begin
      tokens := (Buffer.contents buf, !lo, hi) :: !tokens;
      Buffer.clear buf
    end
  in
  String.iteri
    (fun i c ->
      let code = Char.code c in
      if
        (code >= 0x30 && code <= 0x39)
        || (code >= 0x41 && code <= 0x5a)
        || (code >= 0x61 && code <= 0x7a)
        || code >= 0x80
      then begin
        if Buffer.length buf = 0 then lo := i;
        Buffer.add_char buf
          (if code >= 0x41 && code <= 0x5a then
             Char.chr (code + 32)
           else c)
      end
      else flush i)
    text;
  flush (String.length text);
  List.rev !tokens

(* Phase 207 trigram tokenizer: overlapping
   3-character windows over the folded character
   stream, separators included, decoded and
   re-encoded with sqlite's trigram character
   model ([Duck_tokenizer.fts_trigram_decode] /
   [fts_trigram_encode], phase 68).  A token
   spans its first character's start to its
   third character's end; a combining mark
   dropped under remove_diacritics >= 1 extends
   the previous character's span, so a mark
   inside a window is inside the highlight. *)
let tokenize_spans_trigram case_sensitive rd text =
  let n = String.length text in
  let chars = ref [] in
  let i = ref 0 in
  while !i < n do
    let lo = !i in
    let cp, len = Duck_tokenizer.fts_trigram_decode text !i in
    i := !i + len;
    if rd >= 1 && Duck_tokenizer.fts_is_dropped_mark cp then begin
      match !chars with
      | (encoded, clo, _) :: rest ->
          chars := (encoded, clo, !i) :: rest
      | [] -> ()
    end
    else begin
      let cp =
        if case_sensitive then cp
        else if rd >= 1 then Duck_tokenizer.fts_fold_cp 2 cp
        else Duck_tokenizer.fts_fold_cp 0 cp
      in
      let one = Buffer.create 4 in
      Duck_tokenizer.fts_trigram_encode one cp;
      chars := (Buffer.contents one, lo, !i) :: !chars
    end
  done;
  let rec windows acc = function
    | (a, alo, _) :: ((b, _, _) :: (c, _, chi) :: _ as rest) ->
        windows ((a ^ b ^ c, alo, chi) :: acc) rest
    | _ -> List.rev acc
  in
  windows [] (List.rev !chars)

let tokenize_spans_with tokenizer text =
  match tokenizer with
  | Ascii -> tokenize_spans_ascii text
  | Trigram (case_sensitive, rd) ->
      tokenize_spans_trigram case_sensitive rd text
  | Unicode61 | Porter | Unicode61_opts _ ->
      let opts =
        match u61_of_tokenizer tokenizer with
        | Some (_, opts) -> opts
        | None -> default_u61_options
      in
      List.map
        (fun (token, lo, hi) ->
          (stem_token tokenizer token, lo, hi))
        (tokenize_spans_u61 opts text)

(* Phase 259: emit form for the index build path
   ([add_doc] groups tokens as they arrive, no
   token list).  Emission order and stemming are
   [tokenize_with]'s exactly; the porter check is
   resolved once per text instead of allocating a
   [u61_of_tokenizer] option per token. *)
let tokenize_emit tokenizer text emit =
  match tokenizer with
  | Ascii | Trigram _ ->
      List.iter
        (fun (token, _, _) -> emit token)
        (tokenize_spans_with tokenizer text)
  | Unicode61 | Porter | Unicode61_opts _ ->
      let porter, opts =
        match u61_of_tokenizer tokenizer with
        | Some (porter, opts) -> (porter, opts)
        | None -> (false, default_u61_options)
      in
      if porter then
        tokenize_u61_gen
          (fun token _lo _hi ->
            emit (stem_token tokenizer token))
          (fun text lo hi _hash has_upper ->
            emit
              (stem_token tokenizer
                 (materialize_span text lo hi has_upper)))
          opts text
      else
        tokenize_u61_gen
          (fun token _lo _hi -> emit token)
          (fun text lo hi _hash has_upper ->
            emit (materialize_span text lo hi has_upper))
          opts text

(* Phase 261: plain-unicode61 ASCII fast scan
   for the build path.  [tokenize_u61_gen]
   allocates a word Buffer, four refs and the
   flush closures per doc even when the text is
   pure ASCII (the build shape); this loop
   emits standalone ASCII runs as spans with
   the same folded hash and allocates nothing.
   The first non-ASCII byte hands the remainder
   to the general path: at a separator position
   the previous token is already closed, and
   at a run end the fallback starts at the run
   start, so a combining mark or non-ASCII
   token character joining that run is handled
   exactly as the general path handles it.
   Emission order and token identity are
   [tokenize_u61_gen]'s for plain options
   (ASCII token iff [0-9A-Za-z], fold A-Z). *)
(* Phase 262: one tail-recursive state machine
   ([start] < 0 between tokens) instead of a
   per-token [scan] closure returning a
   [(j, hash, has_upper)] tuple -- memprof put
   about 2M minor words of the 20k-doc build in
   that tuple alone.  Fallback points are the
   phase-261 ones: a non-ASCII byte between
   tokens hands over from that byte, and one
   ending a run hands over from the run start. *)
let tokenize_ascii_span_fast emit emit_span opts text =
  let n = String.length text in
  let rec loop i start has_upper =
    if i >= n then begin
      if start >= 0 then
        emit_span text start n
          (token_hash_of_span text start (n - start))
          has_upper
    end
    else begin
      let b = Char.code (String.unsafe_get text i) in
      if b >= 128 then
        tokenize_u61_gen emit emit_span opts
          (String.sub text
             (if start >= 0 then start else i)
             (n - if start >= 0 then start else i))
      else if
        (b >= 0x30 && b <= 0x39)
        || (b >= 0x41 && b <= 0x5a)
        || (b >= 0x61 && b <= 0x7a)
      then
        loop (i + 1)
          (if start >= 0 then start else i)
          (has_upper || (b >= 0x41 && b <= 0x5a))
      else begin
        if start >= 0 then
          emit_span text start i
            (token_hash_of_span text start (i - start))
            has_upper;
        loop (i + 1) (-1) false
      end
    end
  in
  loop 0 (-1) false

(* Phase 260: span emit for the index build.
   Standalone ASCII runs of a plain unicode61
   tokenizer arrive as spans with their folded
   hash; every other token (porter, ascii,
   trigram, non-plain options, joined words, CJK)
   arrives materialized through [emit].  Emission
   order and token identity are [tokenize_emit]'s
   exactly. *)
(* Phase 264: [emit] in the (token, lo, hi) shape
   the ASCII fast scan already produces, so the
   build path passes its callback directly instead
   of allocating a wrapper closure per doc. *)
let tokenize_emit_span3 tokenizer text emit emit_span =
  match tokenizer with
  | Unicode61 ->
      tokenize_ascii_span_fast emit emit_span
        default_u61_options text
  | Unicode61_opts _ -> (
      match u61_of_tokenizer tokenizer with
      | Some (false, opts)
        when opts.Duck_tokenizer.u61_categories = None
             && opts.Duck_tokenizer.u61_overrides = [] ->
          tokenize_ascii_span_fast emit emit_span opts text
      | _ ->
          tokenize_emit tokenizer text (fun token ->
              emit token 0 0))
  | Ascii | Trigram _ | Porter ->
      tokenize_emit tokenizer text (fun token ->
          emit token 0 0)

let tokenize_emit_span tokenizer text emit emit_span =
  tokenize_emit_span3 tokenizer text
    (fun token _lo _hi -> emit token)
    emit_span

let tokenize_with tokenizer text =
  let tokens = ref [] in
  tokenize_emit tokenizer text (fun token ->
      tokens := token :: !tokens);
  List.rev !tokens

(* Phase 278: bm25 document length in quarter-token
   units.  The CJK layer emits 2n-1 tokens for an
   n-char run where sqlite unicode61 emits one, so
   counting index tokens inflated mixed CJK/Latin
   docs ~3x and flipped bm25 order against sqlite
   on non-CJK queries (phase 277 corpus: doc17
   "database <3 CJK> database <3 CJK>" len 12 vs
   sqlite 4, order flipped).  Length now counts:
   a word token = 4 units (one sqlite token); a
   maximal CJK token segment (unigrams+bigrams,
   bigrams auxiliary and uncounted) = 4 units,
   the one token sqlite sees for the run however
   long it is.  (A chars/4 long-run term was
   measured first and rejected: it flipped
   long-run mixed docs against sqlite on plain
   Latin queries, phase-278 corpus docs 19/20.)
   So doc length in units/4 equals sqlite's token
   count for every doc, avg_len matches, and a
   query with no CJK leaf scores and ranks
   exactly as sqlite FTS5 unicode61 does, mixed
   docs included; a corpus with no CJK is
   bit-identical to before (uniform x4).
   Adjacent CJK runs separated
   only by a separator merge into one segment in
   the token stream and count as one segment
   (stated approximation).  Ascii/trigram indexes
   keep uniform 4/token (sqlite counts their
   tokens as-is).  CJK queries themselves remain a
   superset deviation: sqlite unicode61 cannot
   match inside a spaceless run at all. *)
let cjk_len_applies tokenizer =
  match tokenizer with
  | Unicode61 | Porter | Unicode61_opts _ -> true
  | Ascii | Trigram _ -> false

(* [`Word] | [`Cjk_uni] | [`Cjk_bi] for one index
   token of a unicode61-family tokenizer *)
let token_len_class token =
  let n = String.length token in
  if n = 0 || Char.code token.[0] < 128 then `Word
  else
    let rec go i count =
      if i >= n then count
      else
        let cp, len = Duck_tokenizer.fts_utf8_decode token i in
        if cp < 0 || not (is_cjk cp) then -1
        else go (i + len) (count + 1)
    in
    match go 0 0 with
    | 1 -> `Cjk_uni
    | 2 -> `Cjk_bi
    | _ -> `Word

let doc_len_units tokenizer tokens =
  if not (cjk_len_applies tokenizer) then
    4 * List.length tokens
  else
    let units = ref 0 in
    let seg = ref 0 in
    let flush () =
      if !seg > 0 then begin
        units := !units + 4;
        seg := 0
      end
    in
    List.iter
      (fun token ->
        match token_len_class token with
        | `Word ->
            flush ();
            units := !units + 4
        | `Cjk_uni -> incr seg
        | `Cjk_bi -> ())
      tokens;
    flush ();
    !units

(* Phase 203 query grammar (FTS5 shape).  A [leaf]
   is a term, a prefix, or a phrase (optionally a
   prefix phrase: the last token matches by
   prefix).  [Near (leaves, n)] matches when one
   occurrence of each leaf in a single column has
   FTS5 distance <= n. *)
type leaf =
  | Term of string
  | Prefix of string
  | Phrase of string list * bool

type query =
  | Leaf of leaf * bool (* initial-token [^] *)
  | And of query list
  | Or of query list
  | Not of query * query
  | Near of leaf list * int
  | Filtered of bool * string list * query

let syntax_error message = other ("fts syntax error: " ^ message)

(* Phase 208: the never-matching term.  A
   zero-token word/phrase is this leaf (sqlite
   [MATCH '_'] is empty, not an error); NUL is
   always a separator and cannot be named by
   tokenchars, so no index holds it -- unlike
   the empty term, which a categories 'Mn'
   index really holds (phase 208). *)
let never_term = "\000"

(* Leaves for one bare word: tokenize, trailing
   [*] makes the last token a prefix.  A word
   tokenizing to several tokens is one phrase
   leaf, as in sqlite ([foo_bar] is ["foo bar"],
   phase 207 for ascii/trigram, phase 213 for
   unicode61/porter: the large-corpus differential
   showed the old implicit-AND shape matching
   [session_search] wherever both words occurred
   and double-counting bm25 where they were
   adjacent).  The one exception is a word
   containing CJK: its unigram/bigram expansion
   stays implicit AND (the phase-202 substring
   shape, a documented divergence from sqlite's
   spaceless-run token).  A zero-token word is a
   never-matching [Term never_term] leaf under
   every tokenizer. *)
let leaves_of_word tokenizer word =
  let prefix =
    String.length word > 1 && word.[String.length word - 1] = '*'
  in
  let word =
    if prefix then String.sub word 0 (String.length word - 1)
    else word
  in
  match tokenize_with tokenizer word with
  | [] -> [ Term never_term ]
  | [ single ] -> [ if prefix then Prefix single else Term single ]
  | tokens ->
      let n = String.length word in
      let rec has_cjk i =
        if i >= n then false
        else
          let cp, len = Duck_tokenizer.fts_utf8_decode word i in
          (cp >= 0 && is_cjk cp) || has_cjk (i + len)
      in
      if
        has_cjk 0
        && (match tokenizer with
            | Ascii | Trigram _ -> false
            | Unicode61 | Porter | Unicode61_opts _ -> true)
      then
        let rec go = function
          | [ last ] ->
              [ if prefix then Prefix last else Term last ]
          | t :: rest -> Term t :: go rest
          | [] -> []
        in
        go tokens
      else [ Phrase (tokens, prefix) ]

type token =
  | TPrimary of query (* phrase-ish: implicit-ANDable *)
  | TFilter of bool * string list (* column filter prefix; bool = exclude *)
  | TAnd
  | TOr
  | TNot
  | TLParen
  | TRParen

let is_space c = c = ' ' || c = '\t' || c = '\n' || c = '\r'

(* Lexer.  [NEAR] immediately (modulo whitespace)
   before [(] opens a NEAR group, lexed by the
   sub-scanner below; a bare [NEAR] is an ordinary
   term, as in FTS5. *)
let lex tokenizer query =
  let n = String.length query in
  let skip_ws i =
    let rec go i =
      if i < n && is_space query.[i] then go (i + 1) else i
    in
    go i
  in
  (* phrase starting at the quote at [i]; returns the
     leaf, the raw inner text (a quoted column name
     when a colon follows, phase 204), whether a
     prefix [*] followed, and the index just past it *)
  let lex_phrase i =
    match String.index_from_opt query (i + 1) '"' with
    | None -> Error "unterminated fts phrase"
    | Some j -> (
        let inner = String.sub query (i + 1) (j - i - 1) in
        (* a zero-token phrase matches nothing, as
           in sqlite (["!!!"], trigram ["qu"]) *)
        let leaf_of tokens prefix =
          match tokens with
          | [] -> Term never_term
          | _ -> Phrase (tokens, prefix)
        in
        match tokenize_with tokenizer inner with
        | tokens ->
            if j + 1 < n && query.[j + 1] = '*' then
              Ok (leaf_of tokens true, inner, true, j + 2)
            else
              Ok (leaf_of tokens false, inner, false, j + 1))
  in
  (* NEAR group: [i] is just past the opening paren.
     A zero-token leaf ([Term never_term]) is
     dropped, as
     in sqlite (trigram [NEAR(qu quick)] is
     [quick]); a group of only zero-token leaves
     matches nothing, an empty group is an error *)
  let lex_near i =
    let rec leaves i acc dropped =
      let i = skip_ws i in
      if i >= n then Error "unterminated NEAR group"
      else if query.[i] = ')' then
        if acc = [] && not dropped then
          Error "empty NEAR group"
        else
          Ok
            ( Near
                ( (if acc = [] then [ Term never_term ]
                   else List.rev acc),
                  10 ),
              i + 1 )
      else if query.[i] = ',' then distance (i + 1) acc dropped
      else if query.[i] = '"' then
        match lex_phrase i with
        | Error _ as e -> e
        | Ok (Term term, _, _, j) when term = never_term ->
            leaves j acc true
        | Ok (leaf, _, _, j) -> leaves j (leaf :: acc) dropped
      else
        let j =
          let rec scan k =
            if
              k < n
              && (not (is_space query.[k]))
              && query.[k] <> ')' && query.[k] <> ','
              && query.[k] <> '(' && query.[k] <> '"'
              && query.[k] <> ':' && query.[k] <> '{'
              && query.[k] <> '}' && query.[k] <> '^'
            then scan (k + 1)
            else k
          in
          scan i
        in
        if j = i then Error "bad NEAR group"
        else
          let word = String.sub query i (j - i) in
          if word = "AND" || word = "OR" || word = "NOT"
             || word = "NEAR"
          then Error ("operator in NEAR group: " ^ word)
          else
            match leaves_of_word tokenizer word with
            | [ Term term ] when term = never_term ->
                leaves j acc true
            | word_leaves ->
                leaves j
                  (List.rev_append word_leaves acc)
                  dropped
    and distance i acc dropped =
      let i = skip_ws i in
      let j =
        let rec scan k =
          if k < n && query.[k] >= '0' && query.[k] <= '9' then
            scan (k + 1)
          else k
        in
        scan i
      in
      if j = i then Error "NEAR distance must be an integer"
      else
        match int_of_string_opt (String.sub query i (j - i)) with
        | None -> Error "NEAR distance out of range"
        | Some d ->
            let j = skip_ws j in
            if j < n && query.[j] = ')' then
              if acc = [] && not dropped then
                Error "empty NEAR group"
              else
                Ok
                  ( Near
                      ( (if acc = [] then [ Term never_term ]
                         else List.rev acc),
                        d ),
                    j + 1 )
            else Error "expected ) after NEAR distance"
    in
    leaves i [] false
  in
  (* column set [{title body}:] starting at the [{]
     at [i]; returns the names and the index just
     past the colon *)
  let lex_column_set i =
    let rec names i acc =
      let i = skip_ws i in
      if i >= n then Error "unterminated column set"
      else if query.[i] = '}' then
        if acc = [] then Error "empty column set"
        else
          let j = skip_ws (i + 1) in
          if j < n && query.[j] = ':' then
            Ok (List.rev acc, j + 1)
          else Error "expected : after column set"
      else if query.[i] = '"' then
        match String.index_from_opt query (i + 1) '"' with
        | None -> Error "unterminated quoted column name"
        | Some j ->
            let name = String.sub query (i + 1) (j - i - 1) in
            if name = "" then Error "empty column name"
            else names (j + 1) (name :: acc)
      else
        let j =
          let rec scan k =
            if
              k < n
              && (not (is_space query.[k]))
              && query.[k] <> '}' && query.[k] <> '{'
              && query.[k] <> ':' && query.[k] <> '"'
              && query.[k] <> '(' && query.[k] <> ')'
              && query.[k] <> ',' && query.[k] <> '^'
            then scan (k + 1)
            else k
          in
          scan i
        in
        if j = i then Error "bad column set"
        else names j (String.sub query i (j - i) :: acc)
    in
    names (i + 1) []
  in
  (* [after_filter]: the previous token was a column
     filter, so this primary is its target; a colon
     after the target word/phrase ([title: alpha:
     beta]) is a syntax error, as in FTS5, not a
     second filter *)
  let rec go after_filter i acc =
    let i = skip_ws i in
    if i >= n then Ok (List.rev acc)
    else if query.[i] = '(' then
      go false (i + 1) (TLParen :: acc)
    else if query.[i] = ')' then
      go false (i + 1) (TRParen :: acc)
    else if query.[i] = '{' then
      match lex_column_set i with
      | Error _ as e -> e
      | Ok (names, j) -> go true j (TFilter (false, names) :: acc)
    else if query.[i] = '-' then begin
      (* phase 213: exclusion column filter
         [-title: alpha], [-{title body}: alpha],
         [-"title": alpha]; whitespace may follow
         the dash.  A dash not starting one of
         these shapes is a syntax error (sqlite
         validates the column name first for
         [-word] without a colon; both reject) *)
      let j = skip_ws (i + 1) in
      if j < n && query.[j] = '{' then
        match lex_column_set j with
        | Error _ as e -> e
        | Ok (names, k) -> go true k (TFilter (true, names) :: acc)
      else if j < n && query.[j] = '"' then
        match String.index_from_opt query (j + 1) '"' with
        | None -> Error "unterminated quoted column name"
        | Some k ->
            let name = String.sub query (j + 1) (k - j - 1) in
            let m = skip_ws (k + 1) in
            if name = "" then Error "empty column name"
            else if m < n && query.[m] = ':' then
              go true (m + 1) (TFilter (true, [ name ]) :: acc)
            else Error "expected : after -column"
      else
        let k =
          let rec scan k =
            if
              k < n
              && (not (is_space query.[k]))
              && query.[k] <> '(' && query.[k] <> ')'
              && query.[k] <> '"' && query.[k] <> ':'
              && query.[k] <> '{' && query.[k] <> '}'
              && query.[k] <> '^'
            then scan (k + 1)
            else k
          in
          scan j
        in
        let word = String.sub query j (k - j) in
        let m = skip_ws k in
        if word = "" then Error "unexpected -"
        else if word = "AND" || word = "OR" || word = "NOT" then
          Error ("unexpected " ^ word)
        else if m < n && query.[m] = ':' then
          go true (m + 1) (TFilter (true, [ word ]) :: acc)
        else Error "expected : after -column"
    end
    else if query.[i] = '}' || query.[i] = ':' then
      Error "unexpected column filter punctuation"
    else if query.[i] = '^' then begin
      (* phase 205 initial-token shape: [^term],
         [^term*], [^"phrase"], [^"phrase"*], with
         optional whitespace after the caret.  A
         caret before an operator, a parenthesis, a
         column filter or another caret is a syntax
         error, as in FTS5.  A word tokenizing to
         several tokens is a phrase under the caret
         (FTS5 [^foo_bar] shape; a CJK word likewise),
         where the plain shape is implicit AND. *)
      let j = skip_ws (i + 1) in
      if j >= n then Error "unexpected end after ^"
      else if query.[j] = '"' then
        match lex_phrase j with
        | Error _ as e -> e
        | Ok (leaf, _, _, k) ->
            let m = skip_ws k in
            if m < n && query.[m] = ':' then
              Error "unexpected : after ^phrase"
            else go false k (TPrimary (Leaf (leaf, true)) :: acc)
      else if
        query.[j] = '(' || query.[j] = ')' || query.[j] = '{'
        || query.[j] = '}' || query.[j] = ':' || query.[j] = '^'
      then Error "unexpected punctuation after ^"
      else
        let k =
          let rec scan k =
            if
              k < n
              && (not (is_space query.[k]))
              && query.[k] <> '(' && query.[k] <> ')'
              && query.[k] <> '"' && query.[k] <> ':'
              && query.[k] <> '{' && query.[k] <> '}'
              && query.[k] <> '^'
            then scan (k + 1)
            else k
          in
          scan j
        in
        let word = String.sub query j (k - j) in
        let m = skip_ws k in
        if word = "AND" || word = "OR" || word = "NOT" then
          Error ("unexpected " ^ word ^ " after ^")
        else if m < n && query.[m] = ':' then
          Error "unexpected : after ^term"
        else if
          word = "NEAR" && m < n && query.[m] = '('
        then Error "unexpected ( after ^NEAR"
        else
          let prefix =
            String.length word > 1
            && word.[String.length word - 1] = '*'
          in
          let bare =
            if prefix then
              String.sub word 0 (String.length word - 1)
            else word
          in
          match tokenize_with tokenizer bare with
          | [] ->
              (* zero-token ^term matches nothing *)
              go false k
                (TPrimary (Leaf (Term never_term, true)) :: acc)
          | [ token ] ->
              go false k
                (TPrimary
                   (Leaf
                      ( (if prefix then Prefix token
                         else Term token),
                        true ))
                 :: acc)
          | tokens ->
              go false k
                (TPrimary (Leaf (Phrase (tokens, prefix), true))
                 :: acc)
    end
    else if query.[i] = '"' then
      match lex_phrase i with
      | Error _ as e -> e
      | Ok (leaf, inner, star, j) ->
          let k = skip_ws j in
          if (not star) && k < n && query.[k] = ':' then
            if after_filter then
              Error "column filter target cannot be filtered"
            else go true (k + 1) (TFilter (false, [ inner ]) :: acc)
          else go false j (TPrimary (Leaf (leaf, false)) :: acc)
    else
      let j =
        let rec scan k =
          if
            k < n
            && (not (is_space query.[k]))
            && query.[k] <> '(' && query.[k] <> ')'
            && query.[k] <> '"' && query.[k] <> ':'
            && query.[k] <> '{' && query.[k] <> '}'
            && query.[k] <> '^'
          then scan (k + 1)
          else k
        in
        scan i
      in
      let word = String.sub query i (j - i) in
      let k = skip_ws j in
      if k < n && query.[k] = ':' then
        (* [name:] column filter; operators cannot be
           column names unquoted, as in FTS5 *)
        if word = "AND" || word = "OR" || word = "NOT" then
          Error ("unexpected " ^ word)
        else if after_filter then
          Error "column filter target cannot be filtered"
        else go true (k + 1) (TFilter (false, [ word ]) :: acc)
      else
        match word with
        | "AND" -> go false j (TAnd :: acc)
        | "OR" -> go false j (TOr :: acc)
        | "NOT" -> go false j (TNot :: acc)
        | "NEAR" ->
            let k = skip_ws j in
            if k < n && query.[k] = '(' then
              match lex_near (k + 1) with
              | Error _ as e -> e
              | Ok (near, j) -> go false j (TPrimary near :: acc)
            else
              (* bare NEAR is an ordinary word:
                 tokenized like one (porter stems
                 it, trigram phrases its trigrams) *)
              let leaf =
                match tokenize_with tokenizer "near" with
                | [] -> Term never_term
                | [ token ] -> Term token
                | tokens -> Phrase (tokens, false)
              in
              go false j
                (TPrimary (Leaf (leaf, false)) :: acc)
        | _ -> (
            match leaves_of_word tokenizer word with
            | [] -> go false j acc
            | [ leaf ] -> go false j (TPrimary (Leaf (leaf, false)) :: acc)
            | leaves ->
                go false j
                  (TPrimary
                     (And (List.map (fun l -> Leaf (l, false)) leaves))
                   :: acc))
  in
  go false 0 []

(* Recursive descent with FTS5 precedence:
   OR < AND < NOT (left-associative), implicit AND
   only between phrase-ish primaries (a
   parenthesized group must join via an explicit
   operator, as in FTS5). *)
let parse_query tokenizer query =
  match lex tokenizer query with
  | Error message -> syntax_error message
  | Ok [] -> other "empty fts query"
  | Ok tokens -> (
      let rest = ref tokens in
      (* Phase 312: parenthesized-group / column-filter
         nesting recursed without bound, so a query of
         deep parentheses (frame field bound is 16MiB)
         overflowed the stack in the helper/embedded
         parser instead of a classified syntax error.
         Cap nesting like the lease parser (512); the
         boundary stack-overflow catch remains the
         backstop for other shapes (long NOT chains
         build left-nested trees evaluation recurses
         over). *)
      let depth = ref 0 in
      let peek () =
        match !rest with t :: _ -> Some t | [] -> None
      in
      let bump () =
        match !rest with _ :: tl -> rest := tl | [] -> ()
      in
      let rec parse_or () =
        match parse_and () with
        | Error _ as e -> e
        | Ok first ->
            let rec collect acc =
              match peek () with
              | Some TOr -> (
                  bump ();
                  match parse_and () with
                  | Error _ as e -> e
                  | Ok q -> collect (q :: acc))
              | _ -> Ok (List.rev acc)
            in
            (match collect [ first ] with
             | Error _ as e -> e
             | Ok [ single ] -> Ok single
             | Ok parts -> Ok (Or parts))
      and parse_and () =
        match parse_not () with
        | Error _ as e -> e
        | Ok first ->
            let rec collect acc =
              match peek () with
              | Some TAnd -> (
                  bump ();
                  match parse_not () with
                  | Error _ as e -> e
                  | Ok q -> collect (q :: acc))
              | _ -> Ok (List.rev acc)
            in
            (match collect [ first ] with
             | Error _ as e -> e
             | Ok [ single ] -> Ok single
             | Ok parts -> Ok (And parts))
      and parse_not () =
        match parse_unary () with
        | Error _ as e -> e
        | Ok first ->
            let rec collect lhs =
              match peek () with
              | Some TNot -> (
                  bump ();
                  match parse_unary () with
                  | Error _ as e -> e
                  | Ok rhs -> collect (Not (lhs, rhs)))
              | _ -> Ok lhs
            in
            collect first
      and parse_unary () =
        match parse_primary () with
        | Error _ as e -> e
        | Ok (q, phraseish) ->
            if not phraseish then Ok q
            else
              let rec collect acc =
                match peek () with
                | Some (TPrimary _) | Some (TFilter _) -> (
                    match parse_primary () with
                    | Error _ as e -> e
                    (* a filtered parenthesized group, like
                       a plain group, joins only via an
                       explicit operator *)
                    | Ok (_, false) ->
                        syntax_error
                          "parenthesized group needs an operator"
                    | Ok (next, _) -> collect (next :: acc))
                | _ -> Ok (List.rev acc)
              in
              (match collect [ q ] with
               | Error _ as e -> e
               | Ok [ single ] -> Ok single
               | Ok parts -> Ok (And parts))
      and parse_primary () =
        match peek () with
        | Some (TPrimary q) ->
            bump ();
            Ok (q, true)
        | Some (TFilter (exclude, names)) -> (
            bump ();
            incr depth;
            if !depth > 512 then
              syntax_error "fts query nesting too deep"
            else
              match peek () with
              | Some (TFilter _) ->
                  syntax_error
                    "column filter target cannot be filtered"
              | _ -> (
                  let result = parse_primary () in
                  decr depth;
                  match result with
                  | Error _ as e -> e
                  | Ok (q, phraseish) ->
                      Ok
                        (Filtered (exclude, names, q), phraseish)))
        | Some TLParen -> (
            bump ();
            incr depth;
            if !depth > 512 then
              syntax_error "fts query nesting too deep"
            else
              let result = parse_or () in
              decr depth;
              match result with
              | Error _ as e -> e
              | Ok q -> (
                  match peek () with
                  | Some TRParen ->
                      bump ();
                      Ok (q, false)
                  | _ -> syntax_error "expected )"))
        | Some TAnd -> syntax_error "unexpected AND"
        | Some TOr -> syntax_error "unexpected OR"
        | Some TNot -> syntax_error "unexpected NOT"
        | Some TRParen -> syntax_error "unexpected )"
        | None -> syntax_error "unexpected end of query"
      in
      match parse_or () with
      | Error _ as e -> e
      | Ok q -> (
          match !rest with
          | [] -> Ok q
          | _ -> syntax_error "unexpected trailing input"))

(* ---- posting index ---- *)

type doc = {
  key : string;
  (* Phase 260: [key] is known digest-hex
     [base#occ] form (sync/incremental add, or
     compact sidecar decode), so sidecar encode
     skips re-validating 32 hex chars per doc.
     Raw-form decoded keys carry [false] and
     encode through the validating [bw_key]. *)
  key_compact : bool;
  (* Phase 250: dense integer doc id.  Query
     evaluation indexes tf/occurrence/candidate
     arrays by [did] instead of hashing the
     34-char content-digest key into several
     fresh hashtables per leaf per query (the
     phase-249 FTS lag: 67.7ms vs sqlite 31.5ms
     on a 20k-doc phrase query).  [did] is an
     in-memory identity only: the sidecar
     [saved_index] shape is unchanged and dids
     are reassigned on load.  Renumbered by
     [compact_dids] when churn leaves the id
     space sparse. *)
  mutable did : int;
  mutable row : D.cell list;
  mutable ord : int;
  len : int;
  (* Phase 257: an array of interned token
     strings (1 word per term, one canonical
     string per token) instead of a list of per-doc
     token string copies (3-word cons + a fresh
     string block per term -- about 8.8MB live
     on the 20k-doc shape). *)
  mutable terms : string array;
}

(* Phase 253: reusable per-leaf evaluation scratch.
   A phrase query on 20k docs allocated ~1.57M
   minor words (term ~0.88M, AND/OR ~2.28M): the
   tf/present/doc_ids/candidate/rest arrays are
   did-sized, so each query pushed several
   major-heap arrays plus per-posting closures,
   refs and tuples through the GC -- under the
   daemon's memory-tuned GC that allocation, not
   the scoring arithmetic, was the FTS cost
   (daemon ~14.8ms vs embedded ~8.2ms per phrase
   query).  Scratch buffers live on the index and
   are lent to one leaf evaluation at a time;
   every entry point that evaluates holds the
   manager mutex, and [scratch_busy] makes a
   re-entrant evaluation fall back to fresh
   buffers rather than share.  Buffers are
   cleared by touched did on release, never by
   whole-array memset, and retained size is
   proportional to the did space the index
   already pays for in [docs_by_id]. *)
type leaf_scratch = {
  mutable s_tf : float array;
  mutable s_present : Bytes.t;
  mutable s_doc_ids : int array;
  mutable s_occ : (int * int * int) list array;
  (* phrase rest-token arrays, lent by count *)
  mutable s_rests : (int array array * int array) list;
  mutable s_touched : int array;
}

(* Phase 254 sidecar blob: one index's compact
   encoding, kept as a slice of the verified raw
   payload until [ensure_index] decodes it (a
   manager serving one index never materializes
   the others). *)
type saved_blob = { sb_raw : string; sb_off : int; sb_len : int }

(* Phase 254 lazy postings: a sidecar-decoded index
   starts with docs + a token directory only; each
   token's entries decode on first use (a phrase
   query touches two tokens, not all 20k), and any
   mutation sync / persist materializes the rest.
   [lz_dir] maps token -> entries offset in the
   blob; decoded tokens move into [postings] and
   leave the directory. *)
(* Phase 255: the lazy directory is a sorted array
   of (token offset/length, entries offset/length)
   slices into the blob when the encoder wrote
   tokens in sorted order (it now does): decoding
   allocates no token strings and no hashtable --
   20k tokens of hashtable inserts cost ~9ms of the
   embedded-first search -- and lookup is a binary
   search comparing blob slices in place.  A
   pre-255 sidecar (unsorted directory) decodes to
   the hashtable form exactly as before; the layout
   and magic are unchanged.  Consumed entries
   (decoded into [postings]) are marked with a
   negative entries length and counted out of
   [d_remaining]. *)
type lazy_sorted = {
  d_tok_off : int array;
  d_tok_len : int array;
  d_ent_off : int array;
  d_ent_len : int array;
  mutable d_remaining : int;
}

type lazy_dir =
  | Dir_hash of (string, int * int) Hashtbl.t
  | Dir_sorted of lazy_sorted

type lazy_state = {
  lz_blob : saved_blob;
  lz_dir : lazy_dir;
  lz_stamp : int array;
  mutable lz_epoch : int;
  lz_slots : int;
  lz_ncols : int;
}

(* Phase 271: packed sidecar form.  The sidecar
   file is mmap'ed and a single-leaf search
   (term / prefix / phrase, no column filter,
   no marks) evaluates directly over the packed
   varint entries: no heap copy of the blob, no
   decoded docs graph, no decoded posting cells
   retained.  Retained heap state is the token
   directory offset arrays plus per-slot doc
   len/ord as int32 bytes and one evaluation
   scratch set; the mapped pages fault on
   demand (directory binary search + the touched
   tokens' entry ranges) and stay counted as
   clean file pages while resident.  Creation
   verifies the sidecar checksum over the
   mapping, scans docs/token headers into the
   offset arrays, then madvise-drops the faulted
   pages so residency returns to on-demand.
   Any doubt -- trust stat mismatch, definition
   mismatch, unsorted directory, malformed
   packed bytes, a query shape outside the
   single-leaf form -- falls back to the
   ordinary ensure/decode path exactly; the
   packed form is a residency/latency trade,
   never a second semantics. *)
type packed_map =
  (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout)
  Bigarray.Array1.t

type packed_index = {
  pk_name : string;
  pk_table : string;
  pk_columns : string list;
  pk_tokenizer : tokenizer;
  pk_map : packed_map;
  pk_map_len : int;
  pk_blob_off : int;
  pk_blob_len : int;
  pk_trust_stat : (int * int * float * float) option;
  pk_sidecar_stat : int * int * float * float;
  pk_n_slots : int;
  pk_n_docs : int;
  pk_total_len : int;
  (* int32 per slot; doc len -1 = absent slot *)
  pk_doc_len : Bytes.t;
  pk_doc_ord : Bytes.t;
  pk_tok_off : int array;
  pk_tok_len : int array;
  pk_ent_off : int array;
  pk_ent_len : int array;
  (* retained evaluation scratch, cleared by
     touched did after every packed search *)
  pk_tf : float array;
  pk_present : Bytes.t;
  pk_doc_ids : int array;
  pk_stamp : int array;
  mutable pk_epoch : int;
  pk_rest_off : int array;
  (* Phase 272: bounded hot cache of evaluated
     leaves, newest first: (query, weights) ->
     (doc ids, tf per doc id).  The packed form
     is immutable and [packed_search] re-proves
     trust stat, sidecar stat, definition and
     row count before consulting it, and winner
     rows are still fetched fresh by ordinal, so
     a hit can only skip the entry-stream decode
     of a query whose answer this exact packed
     index already computed.  Bounded by entry
     count and total cached docs (FIFO eviction);
     OPENCODE_DUCK_FTS_PACKED_HOT=off disables,
     =N sets the entry cap. *)
  mutable pk_hot :
    ((string * float list) * (int array * float array)) list;
}

let lazy_dir_count lz =
  match lz.lz_dir with
  | Dir_hash h -> Hashtbl.length h
  | Dir_sorted d -> d.d_remaining

(* Compare [token] with the blob slice at
   [off, off+len): negative/zero/positive as
   [String.compare token slice]. *)
(* Phase 256: memcmp in C (Duck_db stubs); the
   OCaml char loops paid a step per byte over the
   20k-token directory scan at sidecar decode.
   Ordering is [String.compare] on the slices,
   pinned against it in the phase-256 test. *)
let compare_token_slice raw off len token =
  D.token_slice_compare token raw off len

(* Compare two blob slices as strings. *)
let compare_slices raw off1 len1 off2 len2 =
  D.slice_compare raw off1 len1 off2 len2

(* Index of [token] in a sorted directory, or
   [None].  Consumed entries still occupy their
   slot (the search must not skip them), so this
   finds the slot regardless of consumption. *)
let lazy_dir_index lz (d : lazy_sorted) token =
  let raw = lz.lz_blob.sb_raw in
  let lo = ref 0 in
  let hi = ref (Array.length d.d_tok_off - 1) in
  let found = ref None in
  while !found = None && !lo <= !hi do
    let mid = (!lo + !hi) / 2 in
    let c =
      compare_token_slice raw d.d_tok_off.(mid)
        d.d_tok_len.(mid) token
    in
    if c = 0 then found := Some mid
    else if c < 0 then hi := mid - 1
    else lo := mid + 1
  done;
  !found

let lazy_dir_find lz token =
  match lz.lz_dir with
  | Dir_hash h -> Hashtbl.find_opt h token
  | Dir_sorted d -> (
      match lazy_dir_index lz d token with
      | Some i when d.d_ent_len.(i) >= 0 ->
          Some (d.d_ent_off.(i), d.d_ent_len.(i))
      | _ -> None)

let lazy_dir_consume lz token =
  match lz.lz_dir with
  | Dir_hash h -> Hashtbl.remove h token
  | Dir_sorted d -> (
      match lazy_dir_index lz d token with
      | Some i when d.d_ent_len.(i) >= 0 ->
          d.d_ent_len.(i) <- -1;
          d.d_remaining <- d.d_remaining - 1
      | _ -> ())

(* Every unconsumed (token, entries offset, length);
   token strings materialize here, at
   materialize/persist time, not at decode. *)
let lazy_dir_entries lz =
  match lz.lz_dir with
  | Dir_hash h ->
      Hashtbl.fold
        (fun token (off, len) acc -> (token, off, len) :: acc)
        h []
  | Dir_sorted d ->
      let raw = lz.lz_blob.sb_raw in
      let acc = ref [] in
      for i = Array.length d.d_tok_off - 1 downto 0 do
        if d.d_ent_len.(i) >= 0 then
          acc :=
            ( String.sub raw d.d_tok_off.(i) d.d_tok_len.(i),
              d.d_ent_off.(i), d.d_ent_len.(i) )
            :: !acc
      done;
      !acc

(* Phase 257 flat postings: one growable int
   buffer per token holding every entry back
   to back, [did; entry_len; col; npos; pos...;
   col; npos; pos...] with only the columns
   where the token occurs, positions ascending,
   entries in insertion (oldest-first) order.
   The old (key, did, (col, positions) list)
   triple cost about 20 words per entry in
   conses/tuples (about 35MB live on the
   20k-doc shape); the flat buffer is the raw
   ints alone, about 6 words per entry on that
   shape.  The doc key is not stored per entry:
   the sidecar never encoded it either, and
   [docs_by_id] recovers it; orphan dids from
   a damaged sidecar keep no key, which nothing
   read (evaluation, persist and removal all
   key on [did] alone).  Capacity grows by
   doubling and is trimmed back toward [p_len]
   when a removal or a persist leaves it more
   than twice the live size.
   Phase 258: [p_token] is the canonical token
   string doc [terms] share, replacing the
   separate intern hashtable (one entry plus a
   bucket share per token, and a second hash
   lookup per distinct token in [add_doc]).
   Initial capacity 8 words: a single-occurrence
   entry is 5 words, and on the 20k-doc shape
   most tokens occur in one doc, so 16 wasted
   about 1.3MB live.  Trim threshold tightened
   to 5/4 of live (persist encodes every cell,
   so a build leaves buffers near-exact instead
   of up to 2x; regrowth on the next add
   doubles from the trimmed size).
   Phase 261: headers pack two 31-bit fields
   per word -- entry word [did | entry_len lsl
   31], segment word [col | n_pos lsl 31], then
   positions -- so an entry is [2 + n_pos]
   words instead of [4 + n_pos] (about 3.5MB
   live and the same again in build allocation
   on the 20k-doc shape, which is also GC
   pacing under the helper's tight heap).
   Every field is memory-bounded far below
   2^31 in any index that exists ([did] by the
   [docs_by_id] array that must hold it,
   [entry_len]/[n_pos] by the doc's token
   count, [col] by the column list); the lazy
   decoder refuses crafted fields at or above
   2^31 explicitly.  Initial capacity 4 words:
   a single-occurrence entry is 3 words. *)
type posting_cell = {
  p_token : string;
  mutable p_buf : int array;
  mutable p_len : int;
  mutable p_count : int;
}

let pack_lo_mask = 0x7fffffff

let pack_header lo hi = lo lor (hi lsl 31)
let header_lo w = w land pack_lo_mask
let header_hi w = w lsr 31

(* Phase 274: knob over the existing 4-int
   fresh-cell buffer (the capacity
   [posting_ensure_build] would grow an empty
   buffer to for the common singleton entry),
   added so the resolve-miss A/B can price the
   preallocation; default keeps it. *)
let cell_prealloc_enabled = ref true

let new_posting_cell token =
  { p_token = token;
    p_buf =
      (if !cell_prealloc_enabled then Array.make 4 0
       else [||]);
    p_len = 0; p_count = 0 }

let posting_ensure cell extra =
  let need = cell.p_len + extra in
  if need > Array.length cell.p_buf then begin
    let cap = ref (max 4 (Array.length cell.p_buf)) in
    while !cap < need do
      cap := !cap * 2
    done;
    let grown = Array.make !cap 0 in
    Array.blit cell.p_buf 0 grown 0 cell.p_len;
    cell.p_buf <- grown
  end

let posting_trim cell =
  if
    Array.length cell.p_buf > 64
    && Array.length cell.p_buf > cell.p_len + cell.p_len / 4
  then cell.p_buf <- Array.sub cell.p_buf 0 cell.p_len

(* Phase 263: tighter trim for build-shaped
   syncs, run before the persist encode so the
   copy transient does not stack on the blob
   allocation.  The estimate-jump growth
   ([posting_ensure_build]) deliberately lands
   about an eighth over final length, under
   [posting_trim]'s quarter threshold, so
   without this the overshoot (about 1MB on
   the 20k-doc shape) stayed resident. *)
let posting_trim_tight cell =
  if
    cell.p_len > 4096
    && Array.length cell.p_buf
       > cell.p_len + max 64 (cell.p_len / 16)
  then cell.p_buf <- Array.sub cell.p_buf 0 cell.p_len

type index = {
  name : string;
  table : string;
  columns : string list;
  tokenizer : tokenizer;
  (* mutable so a rows-lazy index can drop the
     map (entries and bucket array) between syncs,
     phase 258 *)
  mutable docs : (string, doc) Hashtbl.t;
  postings : (string, posting_cell) Hashtbl.t;
  mutable next_did : int;
  (* did -> doc; [None] for removed docs and for
     orphan posting ids from a damaged sidecar
     (kept so df counting matches the pre-250
     hashtable evaluation exactly) *)
  mutable docs_by_id : doc option array;
  mutable total_len : int;
  mutable fingerprint : string;
  mutable last_added : int;
  mutable last_removed : int;
  mutable source : string;
  (* Phase 249: unchanged-source fast path.  [synced_db]
     is weak so a manager never keeps a superseded db
     alive; equal mutation stamp on that exact db value
     proves no journaled source-table mutation since
     the sync that populated [docs]/[postings]. *)
  mutable synced_db : D.db Weak.t option;
  mutable synced_stamp : int list;
  mutable synced_rows : int;
  (* Phase 260: change-feed watermark at the last
     sync ([D.change_seq] of [synced_db]) and the
     source table's column list then.  The source
     and registry tables are watched
     ([D.watch_table_changes]), so any later
     source mutation -- live, or journal replay
     advancing a generation in place -- is in
     [D.changes_since synced_seq] and a small
     delta syncs incrementally instead of
     rescanning the table.  [-1] = never synced
     against a watched db. *)
  mutable synced_seq : int;
  mutable synced_columns : string list;
  (* Phase 260: an incremental sync keeps the
     docs key map lazy (docs_by_id scans find the
     few touched docs); [add_doc]/[remove_doc]
     skip [ensure_docs_hash] while this is set. *)
  mutable defer_docs_hash : bool;
  (* phase 253 evaluation scratch pool (above) *)
  mutable scratch_pool : leaf_scratch list;
  mutable scratch_busy : bool;
  mutable cand_seen : Bytes.t;
  mutable cand_ids : int array;
  (* Phase 254: source-file stat (ino, size, mtime,
     ctime) this index provably describes, set only
     when it was synced against a db value that
     provably equals the file bytes (zero mutation
     stamp + [D.db_file_stat]); persisted in the
     sidecar so a later process can trust the
     decoded index without re-digesting every row.
     [None] whenever that proof is unavailable. *)
  mutable trust_stat : (int * int * float * float) option;
  mutable lazy_postings : lazy_state option;
  (* Phase 255: live doc count without forcing the
     docs hashtable; [docs_lazy] means [docs] is
     empty and [docs_by_id] is authoritative until
     [ensure_docs_hash] builds the key map (first
     mutation sync).  Decoding 20k docs into a
     hashtable cost ~9ms of embedded-first search;
     queries never need the map. *)
  mutable n_docs : int;
  mutable docs_lazy : bool;
  (* Phase 255: doc rows are placeholders ([[]])
     and [ord] is authoritative; winner rows fetch
     by ordinal at result time instead of filling
     every doc row at sync/trust time (20k rows
     resident + a full fold).  Docs added by a
     sync keep their row; the fetch condition is
     [rows_lazy && row = []]. *)
  mutable rows_lazy : bool;
  (* Phase 256: doc [terms] are not consed during
     lazy entry decode (36k conses on the first
     phrase query of the 20k shape); they rebuild
     from the materialized postings at
     [materialize_postings] time, before any
     [remove_doc] can need them.  Docs added by a
     sync while deferred carry exact terms from
     [add_doc]; the rebuild clears and re-derives
     every doc's terms from postings, so the two
     sources never double-count. *)
  mutable terms_deferred : bool;
  (* Phase 259: reusable single-column [add_doc]
     grouping scratch (token stream, distinct
     token/count/cell/buffer/cursor arrays and an
     open-addressing slot table), so a build
     allocates no per-doc assoc list, position
     refs or token list.  Retained capacity is
     bounded by the largest doc seen (a few KiB
     on ordinary shapes); [build_busy] makes a
     re-entrant call take the allocating path. *)
  mutable build_busy : bool;
  mutable build_toks : string array;
  mutable build_tok_d : int array;
  mutable build_slots : int array;
  mutable build_used_slots : int array;
  mutable build_dtok : string array;
  mutable build_dcount : int array;
  mutable build_dhash : int array;
  mutable build_dcell : posting_cell array;
  mutable build_dbuf : int array array;
  mutable build_dcursor : int array;
  (* Phase 262: grouping counters live in the
     scratch (guarded by [build_busy] like the
     arrays) instead of three refs per doc. *)
  mutable build_nt : int;
  mutable build_nd : int;
  mutable build_nused : int;
  (* Phase 259: docs added/removed since the
     sidecar was last persisted; small syncs
     defer the whole-index re-encode until the
     cumulative delta crosses a threshold (see
     [ensure_index]). *)
  mutable pending_persist : int;
  (* Phase 261: direct-mapped token -> cell
     cache for the single-column build path,
     keyed by the grouping hash already computed
     for the distinct token, so a build does not
     re-hash every distinct token string into
     [postings] per doc (the common tokens hit
     every doc).  Populated only while
     [lazy_postings] is [None] (a lazy index's
     cells are replaced by decoding, so it
     never reads or fills the cache; after
     materialization the cache fills from the
     then-current cells).  [remove_doc] clears
     the slot for each removed term, so a cell
     dropped from [postings] at count zero is
     never resurrected from the cache.  The
     cached token is the cell's canonical
     [p_token], so the cache retains no string
     the index does not already hold. *)
  mutable cell_cache_tok : string array;
  mutable cell_cache_cell : posting_cell array;
  (* Phase 263: expected doc count of the current
     build-shaped sync (0 = unknown), so a big
     posting cell can jump near its projected
     final capacity instead of doubling through
     it (see [posting_ensure_build]). *)
  mutable build_hint : int;
  (* Phase 265: reusable span scratch for the C
     ASCII scan in [add_doc_single_col]; sized to
     the largest short doc seen, never for a long
     one (those keep the streaming scan). *)
  mutable build_span_scratch : int array;
  (* Phase 267: distincts [0, build_dcell_nd)
     already resolved to cells in [build_dcell]
     by the C-group loop below. *)
  mutable build_dcell_nd : int;
  (* Phase 272: miss list scratch for the C
     resolve pass, sized to the widest doc. *)
  mutable build_miss_scratch : int array;
}

(* Phase 263: build-shaped posting growth.  A
   common token's cell doubled 4 -> 131072 ints
   on the 20k-doc shape: about 176k ints of
   copy allocation per common token and 41k ints
   of capacity overshoot retained until the
   encode trim.  Once a cell is big (>= 1024
   ints) inside a sync that knows its expected
   doc count ([build_hint]) and is still short
   of it, jump to the projected final length
   ([p_len] scaled by hint / docs so far, plus
   an eighth) instead of the next doubling.
   A front-loaded token overshoots until the
   encode-time [posting_trim]; the number of
   cells that can cross 1024 ints early is
   bounded by the posting volume then.  Entry
   layout and [p_len]/[p_count] semantics are
   [posting_ensure]'s exactly. *)
let posting_ensure_build idx cell extra =
  let need = cell.p_len + extra in
  let old_cap = Array.length cell.p_buf in
  if need > old_cap then begin
    let cap =
      if
        idx.build_hint > 1024 && cell.p_len >= 1024
        && idx.n_docs > 0 && idx.n_docs < idx.build_hint
      then begin
        let est =
          cell.p_len * idx.build_hint / idx.n_docs
        in
        (* phase 264: +1/32, not +1/8 -- the eighth
           always crossed [posting_trim_tight]'s
           sixteenth threshold, so every big cell
           paid a full copy before persist; a
           thirty-second stays resident (about
           235KB on the 20k shape) and the trim
           still catches front-loaded overshoot *)
        max need
          (max (est + (est / 32)) (old_cap + (old_cap / 4)))
      end
      else begin
        let cap = ref (max 4 old_cap) in
        while !cap < need do
          cap := !cap * 2
        done;
        !cap
      end
    in
    let grown = Array.make cap 0 in
    Array.blit cell.p_buf 0 grown 0 cell.p_len;
    cell.p_buf <- grown
  end

(* Installed where the lazy decoder lives; the
   default is the materialized-only lookup, so
   [add_doc] can join a lazy index token by token
   without materializing every posting. *)
let postings_of_hook :
    (index -> string -> posting_cell option) ref =
  ref (fun idx token -> Hashtbl.find_opt idx.postings token)

type saved_meta = {
  s_table : string;
  s_columns : string list;
  s_tokenizer : string;
  s_fingerprint : string;
  s_trust_stat : (int * int * float * float) option;
}

(* Registry [src_column] is a comma-separated column
   list (phase 203); a single column is the old
   shape.  Column names containing commas are not
   representable. *)
let columns_of_string spec =
  let parts =
    List.map
      (fun part ->
        let rec trim_l i =
          if i < String.length part && is_space part.[i] then
            trim_l (i + 1)
          else i
        in
        let rec trim_r i =
          if i > 0 && is_space part.[i - 1] then trim_r (i - 1)
          else i
        in
        let lo = trim_l 0 in
        let hi = trim_r (String.length part) in
        if hi <= lo then "" else String.sub part lo (hi - lo))
      (String.split_on_char ',' spec)
  in
  if List.exists (fun part -> part = "") parts then
    other ("bad fts column list: " ^ spec)
  else if
    List.length parts
    <> List.length (List.sort_uniq compare parts)
  then other ("duplicate fts column in list: " ^ spec)
  else Ok parts

type manager = {
  db_path : string;
  indexes : (string, index) Hashtbl.t;
  saved : (string, saved_blob) Hashtbl.t;
  mutable sidecar_loaded : bool;
  mutable persisted : bool;
  (* Phase 257: daemon/helper managers never
     retain doc rows (winner rows fetch by
     ordinal, the [rows_lazy] path); the
     embedded manager keeps rows resident so
     repeat searches pay no ordinal fetch. *)
  mutable drop_doc_rows : bool;
  (* Phase 259: [refresh] (fts_create) forces the
     sidecar persist that a small sync would
     otherwise defer. *)
  mutable force_persist : bool;
  (* Phase 268: during an overlapped explicit
     build (registry commit still in flight) the
     sidecar persist is suppressed -- the registry
     row is not durable yet, so no sidecar for the
     new index may land; the post-commit refresh
     persists with the post-commit trust stat. *)
  mutable suppress_persist : bool;
  (* Phase 271: packed mmap forms by index name,
     present only while no decoded index for the
     name is resident (demoted state); any
     persist invalidates them (the sidecar file
     was replaced). *)
  packed : (string, packed_index) Hashtbl.t;
  (* Phase 272: sidecar blobs pre-encoded during
     an overlapped build (persist suppressed, the
     registry commit still in flight in the
     daemon), keyed by index name with the trust
     field's offset/length inside the blob and
     the fingerprint they were encoded from.
     The post-commit persist patches the trust
     stat in place when it still fits the field
     and the fingerprint is unchanged, instead
     of paying the whole encode serially after
     the commit; any doubt re-encodes.  The blob
     is never written to disk before the commit
     ack path reaches persist, so no sidecar for
     an unacked registry row can land. *)
  preencoded : (string, preencoded_blob) Hashtbl.t;
  mutex : Mutex.t;
}

and preencoded_blob = {
  pe_blob : saved_blob;
  pe_trust_off : int;
  pe_trust_len : int;
  pe_fingerprint : string;
}

let create_manager db_path =
  { db_path; indexes = Hashtbl.create 4; saved = Hashtbl.create 4;
    sidecar_loaded = false; persisted = false;
    drop_doc_rows = false; force_persist = false;
    suppress_persist = false;
    packed = Hashtbl.create 4;
    preencoded = Hashtbl.create 4;
    mutex = Mutex.create () }


let timing_enabled =
  match Sys.getenv_opt "DUCK268_TIMING" with
  | Some "1" -> true
  | _ -> false

let timing_log label t0 =
  if timing_enabled then
    Printf.eprintf "timing268 %s %.2fms\n%!" label
      ((D.monotonic_now () -. t0) *. 1000.0)

(* Phase 269 diagnostic accumulators (DUCK269_TIMING=1,
   stderr, default off): sampled per-doc slices of the
   build sync (per-doc stamps, only when enabled)
   plus per-encode slices, for layering the delegated
   build / churn reload / tree RSS work.  No semantic
   effect. *)
let timing269_enabled =
  match Sys.getenv_opt "DUCK269_TIMING" with
  | Some "1" -> true
  | _ -> false

let timing269_labels = [| "add-group-c"; "add-resolve"; "add-append"; "add-tail"; "sync-pre"; "sync-add"; "encode-tokens-build"; "encode-tokens-sort" |]

let timing269_acc = Array.make (Array.length timing269_labels) 0.0

let timing269_add_id id dt =
  if timing269_enabled then
    timing269_acc.(id) <- timing269_acc.(id) +. dt

let timing269_flush () =
  if timing269_enabled then begin
    Array.iteri
      (fun id total ->
        if total > 0.0 then
          Printf.eprintf "timing269 %s %.2fms
%!"
            timing269_labels.(id) (total *. 1000.0))
      timing269_acc;
    Array.fill timing269_acc 0 (Array.length timing269_acc) 0.0
  end

let timing269_doc_ctr_f = ref 0.0

let sidecar_path db_path = db_path ^ sidecar_suffix

(* Phase 258: exact-size Bytes assembly instead of
   a Buffer plus [Buffer.contents] copy plus two
   [string_of_int] allocations per row; the digest
   input bytes are identical (same framing), so
   doc keys, fingerprints and sidecars are
   unchanged.  Runs once per row per sync.
   Phase 260: the framing bytes land in a
   caller-owned scratch (grown geometrically,
   reused across the sync's rows) and digest
   in place, instead of a fresh exact-size
   allocation per row. *)
(* Phase 262: framing helpers at top level
   (the per-row closure set -- digits/put_*
   plus their inner recursions -- was about
   ten environments per row per sync).
   Framing bytes identical. *)
let rec digest_digits_of_int n acc =
  if n < 10 then acc + 1
  else digest_digits_of_int (n / 10) (acc + 1)

let rec digest_digits_of_int64 i acc =
  if i < 10L && i > -10L then acc + 1
  else digest_digits_of_int64 (Int64.div i 10L) (acc + 1)

(* Phase 263: top-level digit writers and an
   int fast path for int64 cells that fit an
   OCaml int -- the closure-per-call form plus
   boxed [Int64.div]/[rem] per digit was about
   60 minor words and most of the ~18ms digest
   slice per 20k-doc build.  Framing bytes are
   unchanged (pinned against an independent
   reconstruction in the phase-263 test,
   including [Int64.min_int]). *)
let rec digest_put_int_go bytes at n k =
  if k > 0 then begin
    Bytes.unsafe_set bytes (at + k - 1)
      (Char.chr (0x30 + (n mod 10)));
    digest_put_int_go bytes at (n / 10) (k - 1)
  end

let digest_put_int bytes at n =
  let d = digest_digits_of_int n 0 in
  digest_put_int_go bytes at n d;
  at + d

let digest_int64_fits_int i =
  i > -4611686018427387904L && i < 4611686018427387904L

let digest_digits_of_int64_fast i =
  if digest_int64_fits_int i then
    digest_digits_of_int (abs (Int64.to_int i)) 0
  else digest_digits_of_int64 i 0

let rec digest_put_int64_go bytes at i k =
  if k > 0 then begin
    let digit = Int64.rem i 10L in
    let digit =
      if digit < 0L then Int64.neg digit else digit
    in
    Bytes.unsafe_set bytes (at + k - 1)
      (Char.chr (0x30 + Int64.to_int digit));
    digest_put_int64_go bytes at (Int64.div i 10L) (k - 1)
  end

let digest_put_int64 bytes at i =
  if digest_int64_fits_int i then begin
    let n = Int64.to_int i in
    if n < 0 then begin
      Bytes.unsafe_set bytes at '-';
      digest_put_int bytes (at + 1) (-n)
    end
    else digest_put_int bytes at n
  end
  else begin
    let at =
      if i < 0L then begin
        Bytes.unsafe_set bytes at '-';
        at + 1
      end
      else at
    in
    let d = digest_digits_of_int64 i 0 in
    digest_put_int64_go bytes at i d;
    at + d
  end

let rec row_key_framing_size acc = function
  | [] -> acc
  | D.Null :: rest -> row_key_framing_size (acc + 2) rest
  | D.Int i :: rest ->
      row_key_framing_size
        (acc + 2 + digest_digits_of_int64_fast i
         + (if i < 0L then 1 else 0))
        rest
  | D.Text s :: rest ->
      row_key_framing_size
        (acc + 3
         + digest_digits_of_int (String.length s) 0
         + String.length s)
        rest

let rec row_key_framing_write bytes at = function
  | [] -> at
  | D.Null :: rest ->
      Bytes.unsafe_set bytes at 'N';
      Bytes.unsafe_set bytes (at + 1) ';';
      row_key_framing_write bytes (at + 2) rest
  | D.Int i :: rest ->
      Bytes.unsafe_set bytes at 'I';
      let at = digest_put_int64 bytes (at + 1) i in
      Bytes.unsafe_set bytes at ';';
      row_key_framing_write bytes (at + 1) rest
  | D.Text s :: rest ->
      Bytes.unsafe_set bytes at 'T';
      let at =
        digest_put_int bytes (at + 1) (String.length s)
      in
      Bytes.unsafe_set bytes at ':';
      Bytes.blit_string s 0 bytes (at + 1)
        (String.length s);
      let at = at + 1 + String.length s in
      Bytes.unsafe_set bytes at ';';
      row_key_framing_write bytes (at + 1) rest

(* Phase 268: C framing+digest and C hex key (see
   duck_stubs.c); the knob is the A/B / rollback
   switch, as [encode_docs_c_enabled].  Framing
   bytes, digests and keys are the OCaml forms'
   exactly (pinned in the phase-268 test over
   null/int/text/negative/min-int shapes). *)
external row_digest_c : D.cell list -> Bytes.t -> string
  = "ocaml_duck_row_digest"

external key_of_digest_c : string -> int -> string
  = "ocaml_duck_key_of_digest"

let digest_c_enabled = ref true

let row_key_digest_gen scratch row =
  if !digest_c_enabled then begin
    let digest = row_digest_c row !scratch in
    if digest <> "" then digest
    else begin
      let size = row_key_framing_size 0 row in
      scratch :=
        Bytes.create (max size (2 * Bytes.length !scratch));
      row_digest_c row !scratch
    end
  end
  else begin
    let size = row_key_framing_size 0 row in
    if Bytes.length !scratch < size then
      scratch :=
        Bytes.create (max size (2 * Bytes.length !scratch));
    let bytes = !scratch in
    ignore (row_key_framing_write bytes 0 row);
    (* phase 264: lane128 over the same framing
       bytes (was MD5; see duck_stubs.c) *)
    D.lane128_sub (Bytes.unsafe_to_string bytes) 0 size
  end

let row_key_base_gen scratch row =
  Digest.to_hex (row_key_digest_gen scratch row)

let row_key_base row = row_key_base_gen (ref Bytes.empty) row

(* Phase 261: doc key [hex(digest) ^ "#" ^ occ]
   in one allocation, from the binary digest
   the streaming sync already holds as its
   seen-table key (16 bytes to hash instead of
   the 32-char hex, and no [to_hex] plus concat
   pair per row).  Key bytes are exactly the
   old [base ^ "#" ^ string_of_int occ]. *)
let key_of_digest digest occ =
  if !digest_c_enabled then key_of_digest_c digest occ
  else
  let hex = "0123456789abcdef" in
  let occ_digits =
    let rec go n acc =
      if n < 10 then acc + 1 else go (n / 10) (acc + 1)
    in
    go occ 0
  in
  let bytes = Bytes.create (33 + occ_digits) in
  for i = 0 to 15 do
    let b = Char.code digest.[i] in
    Bytes.unsafe_set bytes (2 * i)
      (String.unsafe_get hex (b lsr 4));
    Bytes.unsafe_set bytes (2 * i + 1)
      (String.unsafe_get hex (b land 15))
  done;
  Bytes.unsafe_set bytes 32 '#';
  let rec put_occ n k =
    if k > 0 then begin
      Bytes.unsafe_set bytes (32 + k)
        (Char.chr (0x30 + (n mod 10)));
      put_occ (n / 10) (k - 1)
    end
  in
  put_occ occ occ_digits;
  Bytes.unsafe_to_string bytes

(* Doc keys are row-content digests with an occurrence
   suffix, so identical duplicate rows are distinct
   docs and any cell change is a remove+add. *)
let keyed_rows rows =
  let seen = Hashtbl.create 64 in
  let scratch = ref Bytes.empty in
  List.mapi
    (fun ord row ->
      let digest = row_key_digest_gen scratch row in
      let occ =
        match Hashtbl.find_opt seen digest with
        | Some n -> n
        | None -> 0
      in
      Hashtbl.replace seen digest (occ + 1);
      (key_of_digest digest occ, ord, row))
    rows

let fingerprint_header ?(capacity = 256) table columns tokenizer =
  let buf = Buffer.create capacity in
  (* tokenizer version in the fingerprint: a sidecar
     built by another tokenizer never matches, even
     if its magic were current *)
  Buffer.add_string buf tokenizer_version;
  Buffer.add_char buf '\x00';
  Buffer.add_string buf (string_of_tokenizer tokenizer);
  Buffer.add_char buf '\x00';
  Buffer.add_string buf table;
  List.iter
    (fun column ->
      Buffer.add_char buf '\x00';
      Buffer.add_string buf column)
    columns;
  buf

let fingerprint_of table columns tokenizer keyed =
  let buf = fingerprint_header table columns tokenizer in
  List.iter
    (fun (key, _, _) ->
      Buffer.add_char buf '\x00';
      Buffer.add_string buf key)
    keyed;
  let contents = Buffer.contents buf in
  Digest.to_hex
    (D.lane128_sub contents 0 (String.length contents))

let cell_text row col_idx =
  match List.nth_opt row col_idx with
  | Some (D.Text s) -> s
  | Some (D.Int i) -> Int64.to_string i
  | _ -> ""

(* Allocate a fresh doc id, growing [docs_by_id]
   geometrically.  The caller stores the doc (or
   leaves [None] for an orphan posting id). *)
let alloc_did idx =
  let did = idx.next_did in
  if did >= Array.length idx.docs_by_id then begin
    let cap = max 64 (2 * Array.length idx.docs_by_id) in
    let grown = Array.make cap None in
    Array.blit idx.docs_by_id 0 grown 0
      (Array.length idx.docs_by_id);
    idx.docs_by_id <- grown
  end;
  idx.next_did <- did + 1;
  did

(* Renumber dids densely when churn (add/remove
   cycles) has left the id space sparse, so the
   per-query arrays stay proportional to the
   live doc count.  Orphan posting ids (damaged
   sidecar) keep distinct ids, preserving df. *)
let compact_dids idx =
  let n_docs = idx.n_docs in
  if idx.next_did > 1024 && idx.next_did > 4 * (n_docs + 16)
  then begin
    let remap = Array.make idx.next_did (-1) in
    let by_id = Array.make (max 64 (2 * (n_docs + 16))) None in
    let next = ref 0 in
    let fresh () =
      let did = !next in
      incr next;
      did
    in
    Array.iter
      (function
        | Some doc ->
            let did = fresh () in
            remap.(doc.did) <- did;
            doc.did <- did;
            by_id.(did) <- Some doc
        | None -> ())
      idx.docs_by_id;
    Hashtbl.iter
      (fun _ cell ->
        let buf = cell.p_buf in
        let at = ref 0 in
        while !at < cell.p_len do
          let header = buf.(!at) in
          let did = header_lo header in
          let did =
            if remap.(did) >= 0 then remap.(did)
            else begin
              let ndid = fresh () in
              remap.(did) <- ndid;
              ndid
            end
          in
          buf.(!at) <- pack_header did (header_hi header);
          at := !at + header_hi header
        done)
      idx.postings;
    (* orphan ids may have pushed [next] past the
       sized array; grow once to fit *)
    let by_id =
      if !next <= Array.length by_id then by_id
      else begin
        let grown = Array.make (2 * !next) None in
        Array.blit by_id 0 grown 0 (Array.length by_id);
        grown
      end
    in
    idx.docs_by_id <- by_id;
    idx.next_did <- !next
  end

(* Phase 255: build the key -> doc map from
   [docs_by_id] on first mutation-sync need. *)
let ensure_docs_hash idx =
  if idx.docs_lazy then begin
    (* phase 258: presize the rebuilt map; the
       dropped map is a 16-bucket placeholder *)
    if Hashtbl.length idx.docs = 0 && idx.n_docs > 64 then
      idx.docs <- Hashtbl.create idx.n_docs;
    Array.iter
      (function
        | Some doc -> Hashtbl.replace idx.docs doc.key doc
        | None -> ())
      idx.docs_by_id;
    idx.docs_lazy <- false
  end

(* Phase 262: top-level instead of a per-[add_doc]
   closure (memprof: the closure environments of
   [add_doc] and its per-token [probe]/[span_eq]
   helpers were most of the build's minor-word
   allocation). *)
let posting_cell_of idx token =
  match idx.lazy_postings with
  | None -> (
      (* Phase 272: find_opt form.  Phase 259 used
         the exception form to avoid a [Some] per
         hit, but the build shape is miss-heavy
         (one new singleton token per doc on the
         20k shape: 20k raises) and common-token
         hits go through the cell cache, not here;
         measured miss+add 20k about 4.7ms vs
         6.5ms exception form, hit cost equal
         within noise. *)
      match Hashtbl.find_opt idx.postings token with
      | Some cell -> cell
      | None ->
          let cell = new_posting_cell token in
          Hashtbl.add idx.postings token cell;
          cell)
  | Some _ -> (
      match !postings_of_hook idx token with
      | Some cell -> cell
      | None ->
          let cell = new_posting_cell token in
          Hashtbl.add idx.postings token cell;
          cell)

(* Folded span equality against a materialized
   token, top-level for the same reason. *)
let rec span_eq_token_go text lo len token k =
  k >= len
  || begin
       let b =
         Char.code (String.unsafe_get text (lo + k))
       in
       let b =
         if b >= 0x41 && b <= 0x5a then b + 32 else b
       in
       b = Char.code (String.unsafe_get token k)
       && span_eq_token_go text lo len token (k + 1)
     end

let span_eq_token text lo len token =
  String.length token = len
  && span_eq_token_go text lo len token 0

(* Phase 264: a span with no uppercase byte is
   already folded, so equality with the folded
   token is a plain memcmp (the C slice compare)
   instead of the per-byte fold recursion -- the
   common-token probe on every doc of a build. *)
let span_eq_token_fold text lo len token has_upper =
  if has_upper then span_eq_token text lo len token
  else D.token_slice_compare token text lo len = 0


(* Phase 262: single-column grouping helpers at
   top level.  The phase-259 shape defined
   [grow_*]/[ensure_tok_d]/[record]/[new_distinct]
   closures and three counter refs per doc, and
   a [probe] closure plus a slot ref plus a
   [span_eq] closure per token; memprof put
   most of the 20k-doc build's ~17.7M minor
   words in those environments.  Counters live
   in the index scratch under [build_busy], the
   probes are top-level tail recursions taking
   the slot as an argument, and the emit
   callbacks capture only [idx].  Grouping
   semantics, entry layout and terms order are
   the phase-259/260 ones exactly. *)
let build_grow_distinct idx =
  let cap = 2 * Array.length idx.build_dtok in
  let extend make old =
    let grown = make cap in
    Array.blit old 0 grown 0 (Array.length old);
    grown
  in
  idx.build_dtok <-
    extend (fun c -> Array.make c "") idx.build_dtok;
  idx.build_dcount <-
    extend (fun c -> Array.make c 0) idx.build_dcount;
  idx.build_dhash <-
    extend (fun c -> Array.make c 0) idx.build_dhash;
  idx.build_dcell <-
    extend
      (fun c -> Array.make c (new_posting_cell ""))
      idx.build_dcell;
  idx.build_dbuf <-
    extend (fun c -> Array.make c [||]) idx.build_dbuf;
  idx.build_dcursor <-
    extend (fun c -> Array.make c 0) idx.build_dcursor;
  idx.build_used_slots <-
    extend (fun c -> Array.make c 0) idx.build_used_slots

let build_grow_slots idx =
  let cap = 2 * Array.length idx.build_slots in
  let slots = Array.make cap (-1) in
  let mask = cap - 1 in
  idx.build_nused <- 0;
  for d = 0 to idx.build_nd - 1 do
    let slot = ref (idx.build_dhash.(d) land mask) in
    while slots.(!slot) <> -1 do
      slot := (!slot + 1) land mask
    done;
    slots.(!slot) <- d;
    idx.build_used_slots.(idx.build_nused) <- !slot;
    idx.build_nused <- idx.build_nused + 1
  done;
  idx.build_slots <- slots

let build_ensure_tok_d idx =
  if idx.build_nt >= Array.length idx.build_tok_d then begin
    let cap = 2 * Array.length idx.build_tok_d in
    let tok_d = Array.make cap 0 in
    Array.blit idx.build_tok_d 0 tok_d 0 idx.build_nt;
    idx.build_tok_d <- tok_d
  end;
  if idx.build_nd * 2 >= Array.length idx.build_slots
  then build_grow_slots idx

let build_new_distinct idx slot hash token =
  if idx.build_nd >= Array.length idx.build_dtok
  then build_grow_distinct idx;
  let d = idx.build_nd in
  idx.build_nd <- d + 1;
  idx.build_slots.(slot) <- d;
  idx.build_used_slots.(idx.build_nused) <- slot;
  idx.build_nused <- idx.build_nused + 1;
  idx.build_dtok.(d) <- token;
  idx.build_dcount.(d) <- 1;
  idx.build_dhash.(d) <- hash;
  d

let rec build_probe_token idx mask hash token slot =
  let d = idx.build_slots.(slot) in
  if d = -1 then build_new_distinct idx slot hash token
  else if idx.build_dtok.(d) = token then begin
    idx.build_dcount.(d) <- idx.build_dcount.(d) + 1;
    d
  end
  else
    build_probe_token idx mask hash token
      ((slot + 1) land mask)

let rec build_probe_span idx mask hash text lo len has_upper
    slot =
  let d = idx.build_slots.(slot) in
  if d = -1 then
    (* Phase 262: a distinct token that already
       has a cell in the build cache (the common
       tokens, every doc) reuses the canonical
       [p_token] string instead of materializing
       a throwaway copy per doc -- about 2M
       minor words on the 20k shape.  Same
       validity discipline as the fill loop:
       only while [lazy_postings] is [None],
       and [remove_doc] clears dropped cells'
       slots, so a hit is a live cell. *)
    let token =
      if
        (match idx.lazy_postings with
         | None -> true
         | Some _ -> false)
        && Array.length idx.cell_cache_tok > 0
      then begin
        let cached =
          idx.cell_cache_tok.(hash land 1023)
        in
        if
          cached <> ""
          && span_eq_token_fold text lo len cached has_upper
        then cached
        else materialize_span text lo (lo + len) has_upper
      end
      else materialize_span text lo (lo + len) has_upper
    in
    build_new_distinct idx slot hash token
  else if
    span_eq_token_fold text lo len idx.build_dtok.(d)
      has_upper
  then begin
    idx.build_dcount.(d) <- idx.build_dcount.(d) + 1;
    d
  end
  else
    build_probe_span idx mask hash text lo len has_upper
      ((slot + 1) land mask)

let build_record idx d =
  idx.build_tok_d.(idx.build_nt) <- d;
  idx.build_nt <- idx.build_nt + 1

(* Phase 272: C resolve-hit + tail (see
   duck_stubs.c); knobs are A/B / rollback
   switches, as [build_group_c_enabled]. *)
external build_resolve_c :
  string -> int array -> string array ->
  posting_cell array -> posting_cell array ->
  string array -> int array -> int array ->
  int array -> int
  = "ocaml_duck_build_resolve_bc"
    "ocaml_duck_build_resolve"

external build_tail_c :
  int array -> int -> int array array ->
  int array -> int -> int array -> int
  = "ocaml_duck_build_tail_bc" "ocaml_duck_build_tail"

let build_resolve_c_enabled = ref true
let build_tail_c_enabled = ref true

(* Phase 273: fused append+tail (see
   duck_stubs.c); the knob is the A/B /
   rollback switch.  Off (or a shape mismatch)
   runs the OCaml append loop + phase-272 C
   tail exactly.  A fused group+resolve variant
   was measured this phase and dropped: the
   scratch round-trip and miss allocation costs
   only moved between slices (group+resolve
   about 36ms either way on the 20k shape). *)
external append_tail_c :
  posting_cell array -> int array -> int -> int ->
  int array -> int -> int array array -> int array ->
  int array -> int -> string array -> int array ->
  int -> int
  = "ocaml_duck_append_tail_bc" "ocaml_duck_append_tail"

let build_append_tail_c_enabled = ref true

(* Phase 273: C seen-arena occurrence probe
   (see duck_stubs.c); knob is the A/B /
   rollback switch. *)
external seen_occurrence_c :
  Bytes.t -> int array -> Bytes.t -> string -> int
  = "ocaml_duck_seen_occurrence"

let seen_c_enabled = ref true

(* Phase 347: batch build (see duck_stubs.c);
   the knob plus OPENCODE_DUCK_FTS_BATCH_C=off
   are the A/B / rollback switches.  Off (or a
   shape mismatch before any append) runs the
   per-doc [add_doc] path exactly. *)
external build_batch_c :
  string array -> int -> int -> string array ->
  posting_cell array -> int array -> int -> int
  = "ocaml_duck_build_batch_bc"
    "ocaml_duck_build_batch"

external append_miss_c :
  posting_cell -> int -> int array -> int -> int ->
  int -> int -> int
  = "ocaml_duck_append_miss_bc"
    "ocaml_duck_append_miss"

let build_batch_c_enabled = ref true

(* Phase 273: top-level (not a per-doc closure --
   the closure environment was about 7 words per
   doc of build allocation) fallback seeding for
   the grouped shape: seed the slot table with
   the grouped distincts so fallback tokens merge
   into them instead of splitting a doc's posting
   entry.  Returns the fallback point; the caller
   tokenizes the non-ASCII remainder through the
   general path. *)
let build_seed_fallback idx scratch =
  let fallback = scratch.(1) in
  if fallback >= 0 then begin
    if idx.build_nd * 2 >= Array.length idx.build_slots
    then build_grow_slots idx;
    let mask = Array.length idx.build_slots - 1 in
    for d = 0 to idx.build_nd - 1 do
      let slot = ref (idx.build_dhash.(d) land mask) in
      while idx.build_slots.(!slot) <> -1 do
        slot := (!slot + 1) land mask
      done;
      idx.build_slots.(!slot) <- d;
      idx.build_used_slots.(idx.build_nused) <- !slot;
      idx.build_nused <- idx.build_nused + 1
    done
  end;
  fallback

let add_doc_single_col idx did row col_idx =
  idx.build_busy <- true;
  let t269 =
    if timing269_enabled then ref (D.monotonic_now ())
    else timing269_doc_ctr_f
  in
  let t269_mark id =
    if timing269_enabled then begin
      let now = D.monotonic_now () in
      timing269_add_id id (now -. !t269);
      t269 := now
    end
  in
  match
    (fun () ->
      if Array.length idx.build_toks = 0 then begin
        idx.build_toks <- Array.make 128 "";
        idx.build_tok_d <- Array.make 128 0;
        idx.build_slots <- Array.make 64 (-1);
        idx.build_used_slots <- Array.make 64 0;
        idx.build_dtok <- Array.make 64 "";
        idx.build_dcount <- Array.make 64 0;
        idx.build_dhash <- Array.make 64 0;
        idx.build_dcell <-
          Array.make 64 (new_posting_cell "");
        idx.build_dbuf <- Array.make 64 [||];
        idx.build_dcursor <- Array.make 64 0
      end;
      idx.build_nt <- 0;
      idx.build_nd <- 0;
      idx.build_nused <- 0;
      idx.build_dcell_nd <- 0;
      (* Phase 260: span grouping.  Standalone
         ASCII tokens arrive as spans with the
         folded hash computed during the scan;
         the slot probe compares span bytes
         against the distinct token in place
         and only a new distinct token
         materializes a string (about 11 per
         doc instead of 25 on the 20k shape).
         Materialized tokens hash with the
         same FNV so both shapes share the
         slot table.  [build_toks] is no
         longer stored: positions derive from
         [build_tok_d] alone. *)
      let text = cell_text row col_idx in
      (* phase 278: quarter-unit doc length,
         accumulated as tokens stream in (the
         distinct scratch does not retain the
         token sequence on every path) *)
      let len_units = ref 0 in
      let len_seg = ref 0 in
      let len_flush () =
        if !len_seg > 0 then begin
          len_units := !len_units + 4;
          len_seg := 0
        end
      in
      let len_word () =
        len_flush ();
        len_units := !len_units + 4
      in
      let len_cjk = cjk_len_applies idx.tokenizer in
      let emit_token token =
        (if not len_cjk then len_units := !len_units + 4
         else
           match token_len_class token with
           | `Word -> len_word ()
           | `Cjk_uni -> incr len_seg
           | `Cjk_bi -> ());
        if
          idx.build_nt >= Array.length idx.build_tok_d
          || idx.build_nd * 2
             >= Array.length idx.build_slots
        then build_ensure_tok_d idx;
        let hash =
          let h = token_hash_of_string token in
          h lxor (h lsr 29)
        in
        let mask = Array.length idx.build_slots - 1 in
        build_record idx
          (build_probe_token idx mask hash token
             (hash land mask))
      in
      let emit_span text lo hi hash has_upper =
        len_word ();
        if
          idx.build_nt >= Array.length idx.build_tok_d
          || idx.build_nd * 2
             >= Array.length idx.build_slots
        then build_ensure_tok_d idx;
        let hash = hash lxor (hash lsr 29) in
        let mask = Array.length idx.build_slots - 1 in
        build_record idx
          (build_probe_span idx mask hash text lo
             (hi - lo) has_upper (hash land mask))
      in
      (* Phase 265: plain-unicode61 short docs scan
         in C into the reusable span scratch instead
         of the per-byte OCaml loop plus a closure
         call per token (the scan slice was about
         22ms of the 20k-doc sync).  Spans, hashes
         and the non-ASCII fallback point are
         [tokenize_ascii_span_fast]'s exactly; the
         fallback remainder takes the same general
         path.  Long docs keep the streaming scan
         so the scratch stays bounded. *)
      let plain_opts =
        match idx.tokenizer with
        | Unicode61 -> Some default_u61_options
        | Unicode61_opts _ -> (
            match u61_of_tokenizer idx.tokenizer with
            | Some (false, opts)
              when opts.Duck_tokenizer.u61_categories
                   = None
                   && opts.Duck_tokenizer.u61_overrides
                      = [] ->
                Some opts
            | _ -> None)
        | Ascii | Trigram _ | Porter -> None
      in
      let streaming () =
        tokenize_emit_span3 idx.tokenizer text
          (fun token _lo _hi -> emit_token token)
          emit_span
      in
      (match plain_opts with
       | Some opts
         when !build_group_c_enabled
              && String.length text <= 8192 ->
           let spans = (String.length text / 2) + 1 in
           let need = 3 + (5 * spans) in
           if Array.length idx.build_span_scratch < need
           then
             idx.build_span_scratch <-
               Array.make (max need 512) 0;
           if Array.length idx.build_tok_d < spans then begin
             let cap = ref (max 128 (Array.length idx.build_tok_d)) in
             while !cap < spans do
               cap := !cap * 2
             done;
             let tok_d = Array.make !cap 0 in
             Array.blit idx.build_tok_d 0 tok_d 0 idx.build_nt;
             idx.build_tok_d <- tok_d
           end;
           let scratch = idx.build_span_scratch in
           ascii_group text scratch idx.build_tok_d;
           t269_mark 0;
           if scratch.(1) = -2 then streaming ()
           else begin
             let nd = scratch.(2) in
             while nd > Array.length idx.build_dtok do
               build_grow_distinct idx
             done;
             idx.build_nt <- scratch.(0);
             idx.build_nd <- nd;
             (* phase 278: the grouped prefix is
                ASCII word tokens only *)
             len_units := 4 * scratch.(0);
             (* Phase 267: resolve each distinct to
                its posting cell in this same pass
                (canonical-token reuse and the cell
                cache were two passes over the
                distincts, about 11 per doc, the
                second re-probing the cache slot the
                first had just compared).  A cache
                hit takes the cached cell directly;
                a miss materializes, resolves through
                [posting_cell_of] and fills the slot,
                exactly the old second pass.  Two
                distincts sharing a slot in one doc
                leave the later in the cache -- the
                cache is performance-only and every
                slot still names its cell's token.
                Fallback tokens merging into these
                distincts only bump counts; fallback
                new distincts resolve in the header
                pass below ([build_dcell_nd] bounds
                the pre-resolved prefix). *)
             if
               idx.lazy_postings = None
               && Array.length idx.cell_cache_tok = 0
             then begin
               idx.cell_cache_tok <- Array.make 1024 "";
               idx.cell_cache_cell <-
                 Array.make 1024 (new_posting_cell "")
             end;
             let resolve_one d =
               let at = 3 + (5 * d) in
               let lo = scratch.(at) in
               let len = scratch.(at + 1) in
               let hash =
                 let h = scratch.(at + 2) in
                 h lxor (h lsr 29)
               in
               let has_upper = scratch.(at + 3) <> 0 in
               let cell =
                 if idx.lazy_postings <> None then
                   posting_cell_of idx
                     (materialize_span text lo (lo + len)
                        has_upper)
                 else begin
                   let slot = hash land 1023 in
                   let cached = idx.cell_cache_tok.(slot) in
                   if
                     cached <> ""
                     && span_eq_token_fold text lo len
                          cached has_upper
                   then idx.cell_cache_cell.(slot)
                   else begin
                     let cell =
                       posting_cell_of idx
                         (materialize_span text lo
                            (lo + len) has_upper)
                     in
                     idx.cell_cache_tok.(slot) <-
                       cell.p_token;
                     idx.cell_cache_cell.(slot) <- cell;
                     cell
                   end
                 end
               in
               (* phase 273: [build_dtok] is read
                  only by the fallback probe; skip
                  the store (and its write barrier)
                  on the no-fallback shape *)
               if scratch.(1) >= 0 then
                 idx.build_dtok.(d) <- cell.p_token;
               idx.build_dcell.(d) <- cell;
               idx.build_dcount.(d) <- scratch.(at + 4);
               idx.build_dhash.(d) <- hash
             in
             (* Phase 272: cache hits resolve in C
                (the common tokens, about 10 of 11
                distincts per doc on the 20k shape,
                paid a span-compare C call plus the
                OCaml loop each); only misses --
                materialize + [posting_cell_of] +
                cache fill -- stay in OCaml, in
                distinct order.  A lazy index never
                reads the cache, so it keeps the
                OCaml loop exactly. *)
             let n_miss =
               if
                 !build_resolve_c_enabled
                 && idx.lazy_postings = None
                 && Array.length idx.cell_cache_tok = 1024
               then begin
                 if Array.length idx.build_miss_scratch < nd
                 then
                   idx.build_miss_scratch <-
                     Array.make (max nd 64) 0;
                 build_resolve_c text scratch
                   idx.cell_cache_tok idx.cell_cache_cell
                   idx.build_dcell idx.build_dtok
                   idx.build_dcount idx.build_dhash
                   idx.build_miss_scratch
               end
               else -1
             in
             if n_miss >= 0 then
               for k = 0 to n_miss - 1 do
                 resolve_one idx.build_miss_scratch.(k)
               done
             else
               for d = 0 to nd - 1 do
                 resolve_one d
               done;
             idx.build_dcell_nd <- nd;
             let fallback =
               build_seed_fallback idx scratch
             in
             if fallback >= 0 then
               tokenize_u61_gen
                 (fun token _lo _hi -> emit_token token)
                 emit_span opts
                 (String.sub text fallback
                    (String.length text - fallback))
           end
       | _ -> streaming ());
      t269_mark 1;
      (* phase 260: a rows-lazy index discards
         terms below; do not allocate/fill the
         array at all on that shape *)
      let terms =
        if idx.rows_lazy then [||]
        else Array.make idx.build_nd ""
      in
      (* Phase 273: fused append+tail when every
         distinct is pre-resolved (the grouped
         shape); grow-listed cells expand here
         and the second call finishes append +
         tail.  A shape mismatch (-1, nothing
         written) or the knob off runs the OCaml
         append loop + C tail below exactly.
         Timing: the fused call lands in the
         add-append slice, add-tail then measures
         only the slot clear. *)
      let append_tail_done =
        if
          !build_append_tail_c_enabled
          && idx.build_dcell_nd = idx.build_nd
          && idx.build_nd <= 2048
        then begin
          if
            Array.length idx.build_miss_scratch
            < idx.build_nd
          then
            idx.build_miss_scratch <-
              Array.make (max idx.build_nd 64) 0;
          let r =
            append_tail_c idx.build_dcell
              idx.build_dcount idx.build_nd did
              idx.build_tok_d idx.build_nt
              idx.build_dbuf idx.build_dcursor
              idx.build_miss_scratch 0 terms [||] 0
          in
          if r = 0 then true
          else if r = -2 then
            failwith "duck fts append_tail invariant"
          else if r > 0 then begin
            for k = 0 to r - 1 do
              let d = idx.build_miss_scratch.(k) in
              posting_ensure_build idx
                idx.build_dcell.(d)
                (2 + idx.build_dcount.(d))
            done;
            if
              append_tail_c idx.build_dcell
                idx.build_dcount idx.build_nd did
                idx.build_tok_d idx.build_nt
                idx.build_dbuf idx.build_dcursor
                idx.build_miss_scratch r terms [||] 1
              <> 0
            then
              failwith
                "duck fts append_tail invariant";
            true
          end
          else false
        end
        else false
      in
      if not append_tail_done then
      for d = 0 to idx.build_nd - 1 do
        let cell =
          if d < idx.build_dcell_nd then idx.build_dcell.(d)
          else if idx.lazy_postings <> None then
            posting_cell_of idx idx.build_dtok.(d)
          else begin
            if Array.length idx.cell_cache_tok = 0 then begin
              idx.cell_cache_tok <- Array.make 1024 "";
              idx.cell_cache_cell <-
                Array.make 1024 (new_posting_cell "")
            end;
            let slot = idx.build_dhash.(d) land 1023 in
            let token = idx.build_dtok.(d) in
            if
              token <> ""
              && (idx.cell_cache_tok.(slot) == token
                  || idx.cell_cache_tok.(slot) = token)
            then idx.cell_cache_cell.(slot)
            else begin
              let cell = posting_cell_of idx token in
              idx.cell_cache_tok.(slot) <- cell.p_token;
              idx.cell_cache_cell.(slot) <- cell;
              cell
            end
          end
        in
        if not idx.rows_lazy then
          terms.(d) <- cell.p_token;
        let n_pos = idx.build_dcount.(d) in
        let size = 2 + n_pos in
        if cell.p_len + size > Array.length cell.p_buf
        then posting_ensure_build idx cell size;
        let buf = cell.p_buf in
        let base = cell.p_len in
        buf.(base) <- did lor (size lsl 31);
        buf.(base + 1) <- n_pos lsl 31;
        idx.build_dbuf.(d) <- buf;
        idx.build_dcursor.(d) <- base + 2;
        cell.p_len <- base + size;
        cell.p_count <- cell.p_count + 1
      done;
      t269_mark 2;
      (* Phase 272: position fill in C (500k
         iterations of double indirection on the
         20k shape); -1 writes nothing and the
         OCaml loop below runs exactly. *)
      let tail_done =
        append_tail_done
        || (!build_tail_c_enabled
            && build_tail_c idx.build_tok_d idx.build_nt
                 idx.build_dbuf idx.build_dcursor
                 idx.build_nd [||]
               = 0)
      in
      if not tail_done then
        for i = 0 to idx.build_nt - 1 do
          let d = idx.build_tok_d.(i) in
          let at = idx.build_dcursor.(d) in
          idx.build_dbuf.(d).(at) <- i;
          idx.build_dcursor.(d) <- at + 1
        done;
      for u = 0 to idx.build_nused - 1 do
        idx.build_slots.(idx.build_used_slots.(u)) <- -1
      done;
      (* Phase 267: [build_dtok] slots are not
         cleared -- every read is bounded by the
         current doc's [build_nd] and overwritten
         before use, and the retained strings are
         canonical tokens the postings already
         hold (bounded by the widest doc).
         [build_dbuf] still clears: a posting
         buffer replaced by the encode trim must
         not stay retained through the scratch. *)
      if not tail_done then
        for d = 0 to idx.build_nd - 1 do
          idx.build_dbuf.(d) <- [||]
        done;
      t269_mark 3;
      len_flush ();
      (!len_units, terms))
      ()
  with
  | result ->
      idx.build_busy <- false;
      result
  | exception exn ->
      idx.build_busy <- false;
      raise exn

let add_doc idx key ord row col_idxs =
  (* phase 259: a fresh build ([n_docs = 0],
     [docs_lazy] set by the sync) never inserts
     into the key map -- [docs_by_id] is
     authoritative and [ensure_docs_hash] rebuilds
     the map on first mutation-sync need *)
  if idx.n_docs > 0 && not idx.defer_docs_hash then
    ensure_docs_hash idx;
  let did = alloc_did idx in
  (* Phase 258/259: single-column fast path.
     Phase 258 grouped a doc's distinct tokens
     (about 11 on the 20k-doc shape) in an
     association list of reversed position lists;
     measured phase 259, that grouping plus the
     token list was still ~70ms of the ~150ms
     add_doc slice (tokenize itself ~47ms).
     Phase 259 groups in reusable index scratch:
     tokens stream in via [tokenize_emit], an
     open-addressing slot table maps token ->
     distinct index, counts size each posting
     entry, and one scan of the token stream
     fills positions ascending.  No per-doc list,
     tuple or ref allocation; entry layout
     ([did; size; 0; npos; positions ascending])
     and doc [len] are exactly the general
     path's single-column result.  Doc [terms]
     order becomes first-occurrence (was reverse
     first-occurrence); nothing reads terms order
     (removal iterates the set, rebuild derives
     its own).  Multi-column indexes keep the
     hashtable shape below, including its column
     segment order; a re-entrant single-column
     call ([build_busy]) keeps the phase-258
     assoc shape. *)
  let total, terms =
    match col_idxs with
    | [ col_idx ] when not idx.build_busy ->
        add_doc_single_col idx did row col_idx
    | [ col_idx ] ->
        let tokens =
          tokenize_with idx.tokenizer (cell_text row col_idx)
        in
        let distinct = ref [] in
        let rec bump token pos = function
          | [] -> distinct := (token, ref [ pos ]) :: !distinct
          | (t, ps) :: _ when t = token -> ps := pos :: !ps
          | _ :: rest -> bump token pos rest
        in
        List.iteri (fun pos token -> bump token pos !distinct)
          tokens;
        let terms = Array.make (List.length !distinct) "" in
        let term_i = ref 0 in
        List.iter
          (fun (token, ps_rev) ->
            let cell = posting_cell_of idx token in
            terms.(!term_i) <- cell.p_token;
            incr term_i;
            let n_pos = List.length !ps_rev in
            let size = 2 + n_pos in
            posting_ensure_build idx cell size;
            let buf = cell.p_buf in
            let base = cell.p_len in
            buf.(base) <- pack_header did size;
            buf.(base + 1) <- pack_header 0 n_pos;
            let at = ref (base + 2 + n_pos - 1) in
            List.iter
              (fun pos ->
                buf.(!at) <- pos;
                decr at)
              !ps_rev;
            cell.p_len <- base + size;
            cell.p_count <- cell.p_count + 1)
          !distinct;
        (doc_len_units idx.tokenizer tokens, terms)
    | _ ->
        (* positions per (token, column) *)
        let positions = Hashtbl.create 16 in
        let total = ref 0 in
        List.iteri
          (fun col_pos col_idx ->
            let tokens =
              tokenize_with idx.tokenizer (cell_text row col_idx)
            in
            total :=
              !total + doc_len_units idx.tokenizer tokens;
            List.iteri
              (fun pos token ->
                let per_col =
                  match Hashtbl.find_opt positions token with
                  | Some per_col -> per_col
                  | None ->
                      let per_col = Hashtbl.create 2 in
                      Hashtbl.replace positions token per_col;
                      per_col
                in
                let cur =
                  match Hashtbl.find_opt per_col col_pos with
                  | Some ps -> ps
                  | None -> []
                in
                Hashtbl.replace per_col col_pos (pos :: cur))
              tokens)
          col_idxs;
        let terms = Array.make (Hashtbl.length positions) "" in
        let term_i = ref 0 in
        Hashtbl.iter
          (fun token per_col ->
            let cell = posting_cell_of idx token in
            (* doc terms share the cell's canonical
               token string with every other doc *)
            terms.(!term_i) <- cell.p_token;
            incr term_i;
            (* flat entry (phase 257): column order is
               the old [Hashtbl.fold] order reversed by
               consing, preserved so weighted-tf float
               accumulation order is unchanged *)
            let cols =
              Hashtbl.fold
                (fun col_pos ps acc ->
                  (col_pos, List.rev ps) :: acc)
                per_col []
            in
            let size =
              List.fold_left
                (fun acc (_, ps) -> acc + 1 + List.length ps)
                1 cols
            in
            posting_ensure_build idx cell size;
            let buf = cell.p_buf in
            let base = cell.p_len in
            buf.(base) <- pack_header did size;
            let at = ref (base + 1) in
            List.iter
              (fun (col_pos, ps) ->
                buf.(!at) <-
                  pack_header col_pos (List.length ps);
                incr at;
                List.iter
                  (fun pos ->
                    buf.(!at) <- pos;
                    incr at)
                  ps)
              cols;
            cell.p_len <- base + size;
            cell.p_count <- cell.p_count + 1)
          positions;
        (!total, terms)
  in
  (* Phase 259: a rows-lazy index (daemon/helper,
     sidecar-decoded) does not retain per-doc
     terms from [add_doc] either: they rebuild
     from postings at [materialize_postings]
     before any removal can need them (both
     removal sites materialize first), and a
     build-shaped sync already deferred them
     after the fact.  Skipping the array saves
     20k allocations on the build and the terms
     live bytes in helper RSS. *)
  let terms =
    if idx.rows_lazy then begin
      idx.terms_deferred <- true;
      [||]
    end
    else terms
  in
  let doc =
    { key; key_compact = true; did;
      row = (if idx.rows_lazy then [] else row);
      ord; len = total; terms }
  in
  idx.docs_by_id.(did) <- Some doc;
  if not idx.docs_lazy then
    Hashtbl.replace idx.docs key doc;
  idx.n_docs <- idx.n_docs + 1;
  idx.total_len <- idx.total_len + doc.len;
  did

let remove_doc idx doc =
  if not idx.defer_docs_hash then ensure_docs_hash idx;
  Array.iter
    (fun token ->
      (* phase 261: never let the build cell
         cache resurrect a cell this removal
         drops from [postings] *)
      if Array.length idx.cell_cache_tok > 0 then begin
        let slot =
          (let h = token_hash_of_string token in
           h lxor (h lsr 29))
          land 1023
        in
        if idx.cell_cache_tok.(slot) = token then
          idx.cell_cache_tok.(slot) <- ""
      end;
      match Hashtbl.find_opt idx.postings token with
      | None -> ()
      | Some cell ->
          let buf = cell.p_buf in
          let read = ref 0 in
          let write = ref 0 in
          while !read < cell.p_len do
            let header = buf.(!read) in
            let entry_len = header_hi header in
            if header_lo header <> doc.did then begin
              if !write <> !read then
                Array.blit buf !read buf !write entry_len;
              write := !write + entry_len
            end
            else cell.p_count <- cell.p_count - 1;
            read := !read + entry_len
          done;
          cell.p_len <- !write;
          if cell.p_count = 0 then
            Hashtbl.remove idx.postings token
          else posting_trim cell)
    doc.terms;
  if doc.did < Array.length idx.docs_by_id then
    idx.docs_by_id.(doc.did) <- None;
  Hashtbl.remove idx.docs doc.key;
  idx.n_docs <- idx.n_docs - 1;
  idx.total_len <- idx.total_len - doc.len

(* Diff live rows against indexed docs; apply only
   added/removed docs.  Returns true when postings
   changed. *)
(* Phase 254: materialize lazy postings before any
   mutation sync (remove_doc needs complete terms);
   installed below where the decoder lives. *)
let materialize_postings_hook : (index -> unit) ref =
  ref (fun _ -> ())

(* Phase 251: keyed form so callers that already
   digested the rows (fingerprint check) do not pay
   the per-row digest twice on first load. *)
(* Phase 259: a sync against an empty index is a
   fresh build: no doc can be found or removed,
   so the key map stays lazy (placeholder) and
   [add_doc] skips inserting into it; the first
   mutation sync rebuilds it from [docs_by_id].
   An index emptied by removals ([n_docs = 0]
   with a live map) keeps the map path. *)
let sync_prepare_docs idx =
  if idx.n_docs = 0 && Hashtbl.length idx.docs = 0 then begin
    idx.docs <- Hashtbl.create 16;
    idx.docs_lazy <- true
  end
  else ensure_docs_hash idx

let sync_index_keyed idx keyed col_idxs =
  sync_prepare_docs idx;
  idx.build_hint <- max 64 (List.length keyed);
  let live = Hashtbl.create (max 16 (List.length keyed)) in
  List.iter (fun (key, _, _) -> Hashtbl.replace live key ()) keyed;
  let removed =
    Hashtbl.fold
      (fun key doc acc ->
        if Hashtbl.mem live key then acc else doc :: acc)
      idx.docs []
  in
  (* Phase 254: a lazy index syncs insert-only
     diffs token by token (the daemon shape: a few
     acked writes before the first FTS search must
     not materialize every posting); removals need
     complete doc terms, so they materialize. *)
  if removed <> [] then !materialize_postings_hook idx;
  List.iter (remove_doc idx) removed;
  let added = ref 0 in
  List.iter
    (fun (key, ord, row) ->
      match Hashtbl.find_opt idx.docs key with
      | Some doc ->
          if not idx.rows_lazy then doc.row <- row;
          doc.ord <- ord
      | None ->
          incr added;
          ignore (add_doc idx key ord row col_idxs))
    keyed;
  (* last_* describe the most recent change, so a
     no-change sync (e.g. stats right after search)
     does not erase them *)
  if !added > 0 || removed <> [] then begin
    idx.last_added <- !added;
    idx.last_removed <- List.length removed
  end;
  if !added > 1024 then
    Hashtbl.iter
      (fun _ cell -> posting_trim_tight cell)
      idx.postings;
  idx.fingerprint <-
    fingerprint_of idx.table idx.columns idx.tokenizer keyed;
  if
    idx.next_did > 1024
    && idx.next_did > 4 * (idx.n_docs + 16)
  then !materialize_postings_hook idx;
  compact_dids idx;
  !added > 0 || removed <> []

let sync_index idx rows col_idxs =
  sync_index_keyed idx (keyed_rows rows) col_idxs

(* Phase 251: when the ordered row-key fingerprint
   already matches the index, postings are exact;
   only doc row/ord need refreshing.  Returns false
   (caller falls back to a full sync) if any keyed
   row has no doc or counts disagree -- a damaged
   sidecar must never be trusted past this check. *)
let refresh_docs idx keyed =
  ensure_docs_hash idx;
  if idx.n_docs <> List.length keyed then false
  else
    List.for_all
      (fun (key, ord, row) ->
        match Hashtbl.find_opt idx.docs key with
        | Some doc ->
            if not idx.rows_lazy then doc.row <- row;
            doc.ord <- ord;
            true
        | None -> false)
      keyed

(* Phase 255 streaming sync: one fold over the
   source table computing doc keys, the ordered
   fingerprint and the diff in a single pass,
   retaining only added rows.  The phase-254 shape
   materialized every keyed row (20k rows resident
   in a list, then again in doc rows) before
   diffing -- the daemon write-first FTS RSS peak
   and a large slice of embedded-first time when
   the trust path missed.  Existing docs keep lazy
   rows ([rows_lazy]); ordinals refresh in place.
   A fingerprint match with no added/removed docs
   is exactly the old refresh path (ord updates are
   then the identity, or repair a crafted sidecar's
   ordinals); a crafted sidecar whose fingerprint
   matches but whose docs are missing self-heals
   through the added set.  Returns
   [(changed, row_count)].
   Phase 257: added docs are indexed during the
   fold instead of retaining every added row in
   a list until the fold ends (the full-build
   shape retained all 20k rows plus key tuples
   on top of the growing index).  Removals are
   still applied after the fold (materializing
   lazy postings first, which re-derives terms
   for added and removed docs alike).  A fold
   error leaves partial adds in the index with a
   stale fingerprint; [ensure_index] does not
   note the sync, so the next call re-diffs and
   removes anything the table does not contain
   before serving -- the same self-heal the old
   shape relied on for ord/row mutation during
   a failed fold. *)
let sync_index_streaming ?(seen_hint = 64) idx db table
    col_idxs =
  sync_prepare_docs idx;
  idx.build_hint <- max 64 seen_hint;
  (* Phase 263: occurrence counting in an
     open-addressing arena (16 digest bytes +
     occ per slot, exact byte compare) instead
     of a hashtable retaining every row's digest
     string plus an entry per row -- about
     280k promoted words and a slice of the
     build peak on the 20k-doc shape.  Presized
     by the caller-known row count (phase 258);
     grows at 3/4 load when the hint was short.
     Occurrence semantics are the hashtable's
     exactly: first sighting is occ 0. *)
  let seen_cap0 =
    let cap = ref 64 in
    while !cap < max 64 seen_hint do
      cap := !cap * 2
    done;
    !cap
  in
  let seen_arena = ref (Bytes.make (16 * seen_cap0) '\000') in
  let seen_occ = ref (Array.make seen_cap0 0) in
  let seen_used = ref (Bytes.make seen_cap0 '\000') in
  let seen_count = ref 0 in
  let seen_hash digest =
    Char.code digest.[0]
    lor (Char.code digest.[1] lsl 8)
    lor (Char.code digest.[2] lsl 16)
    lor (Char.code digest.[3] lsl 24)
  in
  let seen_grow () =
    let old_arena = !seen_arena in
    let old_occ = !seen_occ in
    let old_used = !seen_used in
    let old_cap = Array.length old_occ in
    let cap = old_cap * 2 in
    let arena = Bytes.make (16 * cap) '\000' in
    let occ = Array.make cap 0 in
    let used = Bytes.make cap '\000' in
    let mask = cap - 1 in
    for slot = 0 to old_cap - 1 do
      if Bytes.unsafe_get old_used slot <> '\000' then begin
        let off = 16 * slot in
        let h =
          Char.code (Bytes.unsafe_get old_arena off)
          lor
            (Char.code (Bytes.unsafe_get old_arena (off + 1))
             lsl 8)
          lor
            (Char.code (Bytes.unsafe_get old_arena (off + 2))
             lsl 16)
          lor
            (Char.code (Bytes.unsafe_get old_arena (off + 3))
             lsl 24)
        in
        let rec place s =
          if Bytes.unsafe_get used s = '\000' then begin
            Bytes.blit old_arena off arena (16 * s) 16;
            occ.(s) <- old_occ.(slot);
            Bytes.unsafe_set used s '\001'
          end
          else place ((s + 1) land mask)
        in
        place (h land mask)
      end
    done;
    seen_arena := arena;
    seen_occ := occ;
    seen_used := used
  in
  let seen_occurrence digest =
    if (!seen_count + 1) * 4 > Array.length !seen_occ * 3
    then seen_grow ();
    (* Phase 273: C probe; 0 is exactly the
       insert case, so the count bump stays
       here.  -1 (shape mismatch, nothing
       written) runs the OCaml probe below. *)
    let c_occ =
      if !seen_c_enabled then
        seen_occurrence_c !seen_arena !seen_occ
          !seen_used digest
      else -1
    in
    if c_occ >= 0 then begin
      if c_occ = 0 then incr seen_count;
      c_occ
    end
    else begin
    let mask = Array.length !seen_occ - 1 in
    let arena_s = Bytes.unsafe_to_string !seen_arena in
    let rec probe slot =
      if Bytes.unsafe_get !seen_used slot = '\000' then begin
        Bytes.blit_string digest 0 !seen_arena (16 * slot)
          16;
        Bytes.unsafe_set !seen_used slot '\001';
        !seen_occ.(slot) <- 1;
        incr seen_count;
        0
      end
      else if
        D.token_slice_compare digest arena_s (16 * slot) 16
        = 0
      then begin
        let occ = !seen_occ.(slot) in
        !seen_occ.(slot) <- occ + 1;
        occ
      end
      else probe ((slot + 1) land mask)
    in
    probe (seen_hash digest land mask)
    end
  in
  let seen_did =
    ref (Bytes.make (max 1 (Array.length idx.docs_by_id)) '\000')
  in
  let mark_seen did =
    if did >= Bytes.length !seen_did then begin
      let grown =
        Bytes.make (max (did + 1) (2 * Bytes.length !seen_did))
          '\000'
      in
      Bytes.blit !seen_did 0 grown 0 (Bytes.length !seen_did);
      seen_did := grown
    end;
    Bytes.set !seen_did did '\001'
  in
  (* phase 259: presize for one 35-byte key frame
     per row; growing from 256 copied the ~700KB
     fingerprint buffer about eleven times.
     Phase 260: direct cursor writes into a
     presized Bytes (header first), digested in
     place; fingerprint bytes unchanged. *)
  let fp_header =
    Buffer.contents
      (fingerprint_header table idx.columns idx.tokenizer)
  in
  let fp_bytes =
    ref
      (Bytes.create
         (String.length fp_header
          + (36 * max 64 seen_hint) + 64))
  in
  Bytes.blit_string fp_header 0 !fp_bytes 0
    (String.length fp_header);
  let fp_pos = ref (String.length fp_header) in
  let key_scratch = ref (Bytes.create 512) in
  let added = ref 0 in
  let count = ref 0 in
  (* Phase 347: batch build for the fresh-build
     shape (see duck_stubs.c for the profile and
     the stub contract).  Narrow conditions: a
     fresh index ([n_docs = 0], [next_did = 0],
     so every folded row is an add and dids are
     sequential), single column, plain
     unicode61 options (the [add_doc_single_col]
     grouped shape), rows-lazy (terms deferred,
     no doc rows retained), no lazy postings.
     Anything else -- and any doc the batch
     stops before (non-ASCII fallback, over
     1024 distincts, over 8192 bytes) -- runs
     the ordinary per-doc [add_doc] exactly, so
     tokenization/bm25 semantics are unchanged.
     Buffered rows retain only key/ord/row/text
     for at most 256 docs; the C scratch is
     allocated once for this sync and freed with
     it (bounded, about 480KiB). *)
  let batch_col =
    match col_idxs with
    | [ col_idx ]
      when !build_batch_c_enabled
           && !build_group_c_enabled
           && not (D.env_is_off "OPENCODE_DUCK_FTS_BATCH_C")
           && idx.n_docs = 0 && idx.next_did = 0
           && idx.rows_lazy && idx.docs_lazy
           && idx.lazy_postings = None
           && not idx.build_busy -> (
        match idx.tokenizer with
        | Unicode61 -> Some col_idx
        | Unicode61_opts _ -> (
            match u61_of_tokenizer idx.tokenizer with
            | Some (false, opts)
              when opts.Duck_tokenizer.u61_categories
                   = None
                   && opts.Duck_tokenizer.u61_overrides
                      = [] ->
                Some col_idx
            | _ -> None)
        | Ascii | Trigram _ | Porter -> None)
    | _ -> None
  in
  let batch_scratch =
    match batch_col with
    | Some _ -> Array.make 60420 0
    | None -> [||]
  in
  let buf_keys = Array.make 256 "" in
  let buf_ords = Array.make 256 0 in
  let buf_rows = Array.make 256 [] in
  let buf_texts = Array.make 256 "" in
  let buf_n = ref 0 in
  let buf_tok_est = ref 0 in
  let batch_shift from =
    let keep = !buf_n - from in
    if keep > 0 && from > 0 then begin
      Array.blit buf_keys from buf_keys 0 keep;
      Array.blit buf_ords from buf_ords 0 keep;
      Array.blit buf_rows from buf_rows 0 keep;
      Array.blit buf_texts from buf_texts 0 keep
    end;
    buf_n := keep;
    buf_tok_est := 0;
    for i = 0 to keep - 1 do
      buf_tok_est :=
        !buf_tok_est + (String.length buf_texts.(i) / 2) + 1
    done
  in
  let batch_flush () =
    while !buf_n > 0 do
      if Array.length idx.cell_cache_tok = 0 then begin
        idx.cell_cache_tok <- Array.make 1024 "";
        idx.cell_cache_cell <-
          Array.make 1024 (new_posting_cell "")
      end;
      let base_did = idx.next_did in
      let processed =
        build_batch_c buf_texts !buf_n base_did
          idx.cell_cache_tok idx.cell_cache_cell
          batch_scratch 0
      in
      if processed <= 0 then begin
        (* shape mismatch (-1, nothing appended)
           or the first buffered doc stops the
           batch: run it through [add_doc]
           exactly and resume with the rest *)
        incr added;
        mark_seen
          (add_doc idx buf_keys.(0) buf_ords.(0)
             buf_rows.(0) col_idxs);
        batch_shift 1
      end
      else begin
        let miss_count = batch_scratch.(1) in
        let grow_count = batch_scratch.(2) in
        for g = 0 to grow_count - 1 do
          let slot = batch_scratch.(58372 + (2 * g)) in
          let extra =
            batch_scratch.(58372 + (2 * g) + 1)
          in
          posting_ensure_build idx
            idx.cell_cache_cell.(slot) extra
        done;
        let appended =
          build_batch_c buf_texts processed base_did
            idx.cell_cache_tok idx.cell_cache_cell
            batch_scratch 1
        in
        if appended <> 0 then
          failwith "duck fts build_batch invariant";
        for doc = 0 to processed - 1 do
          let hdr = 4 + (4 * doc) in
          let nt = batch_scratch.(hdr) in
          let did = alloc_did idx in
          if did <> base_did + doc then
            failwith "duck fts build_batch did invariant";
          let doc_rec =
            { key = buf_keys.(doc); key_compact = true;
              did; row = []; ord = buf_ords.(doc);
              len = 4 * nt; terms = [||] }
          in
          idx.docs_by_id.(did) <- Some doc_rec;
          idx.n_docs <- idx.n_docs + 1;
          idx.total_len <- idx.total_len + doc_rec.len;
          idx.terms_deferred <- true;
          incr added;
          mark_seen did
        done;
        for m = 0 to miss_count - 1 do
          let doc = batch_scratch.(41988 + (2 * m)) in
          let d = batch_scratch.(41988 + (2 * m) + 1) in
          let hdr = 4 + (4 * doc) in
          let nt = batch_scratch.(hdr) in
          let tok_off = batch_scratch.(hdr + 2) in
          let dist_off = batch_scratch.(hdr + 3) in
          let rec_at = 9220 + (4 * (dist_off + d)) in
          let lo = batch_scratch.(rec_at) in
          let packed = batch_scratch.(rec_at + 1) in
          let len = packed land 16383 in
          let has_upper = packed land 16384 <> 0 in
          let n_pos = packed lsr 15 in
          let hash =
            let h = batch_scratch.(rec_at + 2) in
            h lxor (h lsr 29)
          in
          let text = buf_texts.(doc) in
          let cell =
            posting_cell_of idx
              (materialize_span text lo (lo + len)
                 has_upper)
          in
          let slot = hash land 1023 in
          idx.cell_cache_tok.(slot) <- cell.p_token;
          idx.cell_cache_cell.(slot) <- cell;
          posting_ensure_build idx cell (2 + n_pos);
          if
            append_miss_c cell (base_did + doc)
              batch_scratch tok_off nt d n_pos
            <> 0
          then begin
            (* exact OCaml append (the stub wrote
               nothing on -1) *)
            let size = 2 + n_pos in
            let buf = cell.p_buf in
            let base = cell.p_len in
            buf.(base) <- pack_header (base_did + doc) size;
            buf.(base + 1) <- pack_header 0 n_pos;
            let cur = ref (base + 2) in
            for i = 0 to nt - 1 do
              if batch_scratch.(1028 + tok_off + i) = d
              then begin
                buf.(!cur) <- i;
                incr cur
              end
            done;
            cell.p_len <- base + size;
            cell.p_count <- cell.p_count + 1
          end
        done;
        batch_shift processed
      end
    done
  in
  match
    (* Phase 263: row-at-a-time fold -- the
       collecting form materialized the whole
       segment's rows before the first [add_doc]
       (see [D.fold_rows_streaming_classified]).
       The callback only digests/indexes the row
       and never folds re-entrantly. *)
    D.fold_rows_streaming_classified db table () (fun () row ->
        let t269_0 =
          if timing269_enabled then D.monotonic_now ()
          else 0.0
        in
        let digest = row_key_digest_gen key_scratch row in
        (* phase 261: the doc key builds in one
           allocation from the binary digest;
           keys and fingerprint bytes are
           unchanged *)
        let occ = seen_occurrence digest in
        let key = key_of_digest digest occ in
        if !fp_pos + 1 + String.length key
           > Bytes.length !fp_bytes
        then begin
          let grown =
            Bytes.create
              (max
                 (2 * Bytes.length !fp_bytes)
                 (!fp_pos + 1 + String.length key))
          in
          Bytes.blit !fp_bytes 0 grown 0 !fp_pos;
          fp_bytes := grown
        end;
        Bytes.unsafe_set !fp_bytes !fp_pos '\x00';
        Bytes.blit_string key 0 !fp_bytes (!fp_pos + 1)
          (String.length key);
        fp_pos := !fp_pos + 1 + String.length key;
        let t269_1 =
          if timing269_enabled then begin
            let now = D.monotonic_now () in
            timing269_add_id 4 (now -. t269_0);
            now
          end
          else 0.0
        in
        (match
           if idx.docs_lazy then None
           else
             try Some (Hashtbl.find idx.docs key)
             with Not_found -> None
         with
         | Some doc ->
             mark_seen doc.did;
             if not idx.rows_lazy then doc.row <- row;
             doc.ord <- !count
         | None -> (
             match batch_col with
             | Some col_idx ->
                 let text = cell_text row col_idx in
                 buf_keys.(!buf_n) <- key;
                 buf_ords.(!buf_n) <- !count;
                 buf_rows.(!buf_n) <- row;
                 buf_texts.(!buf_n) <- text;
                 incr buf_n;
                 buf_tok_est :=
                   !buf_tok_est
                   + (String.length text / 2) + 1;
                 if !buf_n >= 256 || !buf_tok_est > 8192
                 then batch_flush ()
             | None ->
                 incr added;
                 mark_seen
                   (add_doc idx key !count row col_idxs)));
        if timing269_enabled then
          timing269_add_id 5
            (D.monotonic_now () -. t269_1);
        incr count)
  with
  | Error _ as e -> e
  | Ok () ->
      batch_flush ();
      let removed =
        Array.fold_left
          (fun acc -> function
            | Some doc
              when doc.did >= Bytes.length !seen_did
                   || Bytes.get !seen_did doc.did = '\000' ->
                doc :: acc
            | _ -> acc)
          [] idx.docs_by_id
      in
      if removed <> [] then !materialize_postings_hook idx;
      List.iter (remove_doc idx) removed;
      if !added > 0 || removed <> [] then begin
        idx.last_added <- !added;
        idx.last_removed <- List.length removed
      end;
      idx.fingerprint <-
        Digest.to_hex
          (D.lane128_sub
             (Bytes.unsafe_to_string !fp_bytes) 0 !fp_pos);
      if
        idx.next_did > 1024
        && idx.next_did > 4 * (idx.n_docs + 16)
      then !materialize_postings_hook idx;
      compact_dids idx;
      Ok (!added > 0 || removed <> [], !count)

let empty_index ?(docs_hint = 64) ?(postings_hint = 64) name
    table columns tokenizer =
  { name; table; columns; tokenizer;
    docs = Hashtbl.create (max 16 docs_hint);
    postings = Hashtbl.create (max 16 postings_hint);
    next_did = 0;
    (* phase 258: a hinted fresh build sizes
       [docs_by_id] once instead of doubling-copy
       through 64..16384 (and lands exact, not at
       the next power of two) *)
    docs_by_id =
      (if docs_hint > 64 then Array.make docs_hint None
       else [||]);
    total_len = 0;
    fingerprint = ""; last_added = 0; last_removed = 0;
    source = "build"; synced_db = None; synced_stamp = [];
    synced_rows = -1; synced_seq = -1; synced_columns = [];
    defer_docs_hash = false;
    scratch_pool = []; scratch_busy = false;
    cand_seen = Bytes.empty; cand_ids = [||];
    trust_stat = None; lazy_postings = None;
    n_docs = 0; docs_lazy = false; rows_lazy = false;
    terms_deferred = false;
    build_busy = false;
    build_toks = [||]; build_tok_d = [||];
    build_slots = [||]; build_used_slots = [||];
    build_dtok = [||]; build_dcount = [||]; build_dhash = [||];
    build_dcell = [||]; build_dbuf = [||];
    build_dcursor = [||];
    build_nt = 0; build_nd = 0; build_nused = 0;
    pending_persist = 0;
    cell_cache_tok = [||]; cell_cache_cell = [||];
    build_hint = 0; build_span_scratch = [||];
    build_dcell_nd = 0; build_miss_scratch = [||] }

(* ---- phase 254 compact sidecar encoding ----

   Blob layout (all integers unsigned LEB128 unless
   noted): table, column count + columns, tokenizer,
   fingerprint, trust stat (byte flag; ino/size as
   varints, mtime/ctime as 8-byte float bits),
   doc-slot count, per slot a present byte and, when
   present, the doc key (flag byte: 0 = raw string,
   1 = 16 raw digest bytes + occurrence varint --
   the [row_key_base] hex form), token length,
   ordinal; token count, per token the string,
   entry count, per entry doc id, per-column count,
   per column the column index, position count and
   positions as first-absolute then deltas.
   Decoding builds the live index directly: docs by
   slot, postings by doc id, terms consed onto docs
   in the postings pass.  Every read is bounds
   checked against the blob; any inconsistency
   raises [Sidecar_bad] and the caller rebuilds --
   the sidecar is a cache, never trusted past its
   digest + these checks + the fingerprint/trust
   validation in [ensure_index]. *)

exception Sidecar_bad

(* Phase 258: the recursive closure allocated per
   call and most values (column, position count,
   position deltas, lengths) are one or two bytes;
   write those directly.  Bytes unchanged. *)
let put_varint buf n =
  if n < 128 then Buffer.add_char buf (Char.chr n)
  else if n < 16384 then begin
    Buffer.add_char buf (Char.chr ((n land 127) lor 128));
    Buffer.add_char buf (Char.chr (n lsr 7))
  end
  else begin
    let n = ref n in
    while !n >= 128 do
      Buffer.add_char buf (Char.chr ((!n land 127) lor 128));
      n := !n lsr 7
    done;
    Buffer.add_char buf (Char.chr !n)
  end

let put_str buf s =
  put_varint buf (String.length s);
  Buffer.add_string buf s

let put_f64 buf f =
  let bits = Int64.bits_of_float f in
  for i = 0 to 7 do
    Buffer.add_char buf
      (Char.chr
         (Int64.to_int
            (Int64.shift_right_logical bits (8 * i))
          land 255))
  done

let hex_val c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
  | _ -> -1

(* Phase 259: table form for the encode hot loop
   (32 lookups per doc key). *)
let hex_val_table =
  Array.init 256 (fun i -> hex_val (Char.chr i))

(* Phase 258: manual occurrence parse and direct
   byte writes; the old shape allocated a substring,
   an [int_of_string_opt] parse, a [string_of_int]
   round-trip check and a 16-byte block per doc.
   Compact form is still exactly a 32-char lowercase
   hex digest, '#', and a canonical non-negative
   decimal occurrence (no sign, no leading zero
   unless the occurrence is exactly "0"). *)
let put_key buf key =
  let n = String.length key in
  let occ =
    if n >= 34 && key.[32] = '#' then begin
      let valid = ref true in
      for i = 0 to 31 do
        if hex_val key.[i] < 0 then valid := false
      done;
      let occ = ref 0 in
      if n > 34 && key.[33] = '0' then valid := false;
      (* occurrence must fit an int without wrap:
         18 digits always does on 64-bit *)
      if n - 33 > 18 then valid := false;
      for i = 33 to n - 1 do
        let c = key.[i] in
        if c < '0' || c > '9' then valid := false
        else begin
          occ := (!occ * 10) + (Char.code c - 0x30);
          if !occ < 0 then valid := false
        end
      done;
      if !valid then Some !occ else None
    end
    else None
  in
  match occ with
  | Some occ ->
      Buffer.add_char buf '\001';
      for i = 0 to 15 do
        Buffer.add_char buf
          (Char.chr
             ((hex_val key.[2 * i] lsl 4)
              lor hex_val key.[2 * i + 1]))
      done;
      put_varint buf occ
  | None ->
      Buffer.add_char buf '\000';
      put_str buf key

(* Phase 259: direct Bytes writer for the blob
   encode.  The Buffer form paid a bounds-checked
   [Buffer.add_char] call per varint byte (about
   1.5M on the 20k-doc shape) plus a per-token
   entry buffer copy; measured encode was ~47ms
   of the ~85ms persist.  Capacity is estimated
   from the index shape (docs, token bytes,
   posting words) and grown geometrically if the
   estimate is short; the emitted bytes are
   exactly the Buffer form's.  The per-token
   entries-length prefix is backpatched: entries
   encode in place after a reserved varint slot
   sized by an upper bound, then shift left if
   the length varint is shorter than reserved. *)
type blob_writer = {
  mutable bw_bytes : Bytes.t;
  mutable bw_pos : int;
}

let bw_ensure w extra =
  let need = w.bw_pos + extra in
  if need > Bytes.length w.bw_bytes then begin
    (* phase 261: grow to need + a quarter, not
       the next power of two -- doubling a
       multi-MB writer buffer for a small
       overshoot was transient peak RSS in the
       helper; quarter growth stays amortized *)
    let cap = max 65536 (need + (need / 4)) in
    let grown = Bytes.create cap in
    Bytes.blit w.bw_bytes 0 grown 0 w.bw_pos;
    w.bw_bytes <- grown
  end

let bw_byte w b =
  bw_ensure w 1;
  Bytes.unsafe_set w.bw_bytes w.bw_pos (Char.chr b);
  w.bw_pos <- w.bw_pos + 1

let bw_varint w n =
  if n < 128 then bw_byte w n
  else if n < 16384 then begin
    bw_ensure w 2;
    Bytes.unsafe_set w.bw_bytes w.bw_pos
      (Char.chr ((n land 127) lor 128));
    Bytes.unsafe_set w.bw_bytes (w.bw_pos + 1)
      (Char.chr (n lsr 7));
    w.bw_pos <- w.bw_pos + 2
  end
  else begin
    let n = ref n in
    while !n >= 128 do
      bw_byte w ((!n land 127) lor 128);
      n := !n lsr 7
    done;
    bw_byte w !n
  end

let bw_str w s =
  bw_varint w (String.length s);
  bw_ensure w (String.length s);
  Bytes.blit_string s 0 w.bw_bytes w.bw_pos
    (String.length s);
  w.bw_pos <- w.bw_pos + String.length s

let bw_substring w s off len =
  bw_ensure w len;
  Bytes.blit_string s off w.bw_bytes w.bw_pos len;
  w.bw_pos <- w.bw_pos + len

let bw_key w key =
  let n = String.length key in
  let occ =
    if n >= 34 && key.[32] = '#' then begin
      let valid = ref true in
      for i = 0 to 31 do
        if hex_val key.[i] < 0 then valid := false
      done;
      let occ = ref 0 in
      if n > 34 && key.[33] = '0' then valid := false;
      if n - 33 > 18 then valid := false;
      for i = 33 to n - 1 do
        let c = key.[i] in
        if c < '0' || c > '9' then valid := false
        else begin
          occ := (!occ * 10) + (Char.code c - 0x30);
          if !occ < 0 then valid := false
        end
      done;
      if !valid then Some !occ else None
    end
    else None
  in
  match occ with
  | Some occ ->
      bw_ensure w 18;
      Bytes.unsafe_set w.bw_bytes w.bw_pos '\001';
      for i = 0 to 15 do
        Bytes.unsafe_set w.bw_bytes (w.bw_pos + 1 + i)
          (Char.chr
             ((hex_val key.[2 * i] lsl 4)
              lor hex_val key.[2 * i + 1]))
      done;
      w.bw_pos <- w.bw_pos + 17;
      bw_varint w occ
  | None ->
      bw_byte w 0;
      bw_str w key

let varint_len n =
  if n < 128 then 1
  else if n < 16384 then 2
  else if n < 2097152 then 3
  else if n < 268435456 then 4
  else 5


(* Phase 259: LSD radix sort for the sidecar
   token directory.  [List.sort] with
   [String.compare] cost ~12ms of the ~29ms
   encode on the 20k-token shape (most tokens
   share prefixes, so comparisons walk bytes).
   Bucket 0 is end-of-string, bucket [b + 1] is
   byte [b], which is exactly [String.compare]
   order (a strict prefix sorts first, embedded
   zero bytes sort after it).  Long tokens or
   small directories keep [List.sort]: radix
   passes are bounded by the longest token. *)
(* Phase 263: array form for the encode path --
   building the token list (cons + tuple per
   token) plus [Array.of_list]/[Array.to_list]
   round trips was about 100k minor words of
   encode transient in the helper.  Order is
   [sort_tokens]'s exactly. *)
(* Phase 265: C radix passes (see duck_stubs.c);
   order and stability are the OCaml counting
   sort's exactly. *)
external sort_token_radix :
  (string * 'a) array -> (string * 'a) array -> int -> int
  = "ocaml_duck_sort_token_radix"

(* Phase 268: index form (see duck_stubs.c): only
   int indices move between passes, so no
   [caml_modify] per entry per pass; the caller
   permutes once.  The knob is the A/B / rollback
   switch, as [encode_docs_c_enabled]. *)
external sort_token_index :
  (string * 'a) array -> int array -> int array -> int -> int
  = "ocaml_duck_sort_token_index"

let sort_index_enabled = ref true

(* Phase 269: pack sort over a plain string array
   (see duck_stubs.c); returns 1 when the order
   is exactly string-sorted, 0 to fall back to
   the index radix over the same array.  The
   knob is the A/B / rollback switch. *)
external sort_token_index_str :
  string array -> int array -> int array -> int -> int
  = "ocaml_duck_sort_token_index_str"

external sort_token_pack :
  string array -> int array -> int -> int
  = "ocaml_duck_sort_token_pack"

let sort_pack_enabled = ref true

(* Phase 274: 11-bit-digit pack radix (mode 1);
   knob is the A/B / rollback switch. *)
let sort_pack11_enabled = ref true

(* Sorted order of [tokens] as an index array;
   order is [String.compare] exactly on every
   path (pack result is verified in C, radix is
   the phase-268 sort, small/long shapes take
   [Array.sort] on indices). *)
let sort_token_order tokens =
  let n = Array.length tokens in
  let order = Array.make n 0 in
  if n = 0 then order
  else if !sort_pack_enabled && n >= 4096 then begin
    if sort_token_pack tokens order
         (if !sort_pack11_enabled then 1 else 0)
       = 1 then order
    else begin
      let max_len = ref 0 in
      Array.iter
        (fun token ->
          if String.length token > !max_len then
            max_len := String.length token)
        tokens;
      if !max_len > 32 then begin
        for i = 0 to n - 1 do order.(i) <- i done;
        Array.sort
          (fun a b -> String.compare tokens.(a) tokens.(b))
          order;
        order
      end
      else begin
        let dst = Array.make n 0 in
        if sort_token_index_str tokens order dst !max_len = 1
        then dst
        else order
      end
    end
  end
  else if n < 4096 then begin
    for i = 0 to n - 1 do order.(i) <- i done;
    Array.sort
      (fun a b -> String.compare tokens.(a) tokens.(b))
      order;
    order
  end
  else begin
    let max_len = ref 0 in
    Array.iter
      (fun token ->
        if String.length token > !max_len then
          max_len := String.length token)
      tokens;
    if !max_len > 32 then begin
      for i = 0 to n - 1 do order.(i) <- i done;
      Array.sort
        (fun a b -> String.compare tokens.(a) tokens.(b))
        order;
      order
    end
    else begin
      let dst = Array.make n 0 in
      if sort_token_index_str tokens order dst !max_len = 1
      then dst
      else order
    end
  end

(* Phase 267: C doc-section encode (see
   duck_stubs.c); -1 falls back to the OCaml
   loop below, -2 grows and retries.  The knob
   is the A/B / rollback switch, as
   [build_group_c_enabled]. *)
external encode_docs_c :
  doc option array -> int -> Bytes.t -> int -> int -> int
  = "ocaml_duck_encode_docs_bc" "ocaml_duck_encode_docs"

let encode_docs_c_enabled = ref true

(* Phase 274: fused token-section encode (see
   duck_stubs.c); -1 resumes the OCaml loop at
   the failing token, -2 grows and retries.
   Lazy tokens keep the OCaml loop entirely.
   The knob is the A/B / rollback switch. *)
external encode_tokens_c :
  string array -> posting_cell array -> int array ->
  int -> Bytes.t -> int -> int -> int array -> int
  = "ocaml_duck_encode_tokens_bc"
    "ocaml_duck_encode_tokens"

let encode_tokens_c_enabled = ref true

let sort_token_array tokens =
  let n = Array.length tokens in
  let max_len = ref 0 in
  Array.iter
    (fun (token, _) ->
      if String.length token > !max_len then
        max_len := String.length token)
    tokens;
  if n < 4096 || !max_len > 32 then begin
    Array.sort
      (fun (a, _) (b, _) -> String.compare a b)
      tokens;
    tokens
  end
  else if !sort_index_enabled then begin
    let src_idx = Array.make n 0 in
    let dst_idx = Array.make n 0 in
    let order =
      if sort_token_index tokens src_idx dst_idx !max_len = 1
      then dst_idx
      else src_idx
    in
    Array.init n (fun i -> tokens.(order.(i)))
  end
  else begin
    let dst = Array.make n tokens.(0) in
    if sort_token_radix tokens dst !max_len = 1 then dst
    else tokens
  end

let sort_tokens tokens =
  let n = List.length tokens in
  let max_len =
    List.fold_left
      (fun acc (token, _) ->
        max acc (String.length token))
      0 tokens
  in
  if n < 4096 || max_len > 32 then
    List.sort
      (fun (a, _) (b, _) -> String.compare a b)
      tokens
  else Array.to_list (sort_token_array (Array.of_list tokens))

let encode_index_blob_gen idx =
  let t_enc_all = D.monotonic_now () in
  let lazy_entries =
    match idx.lazy_postings with
    | Some lz -> lazy_dir_entries lz
    | None -> []
  in
  (* Phase 269: token parallel arrays built once,
     with the capacity estimate accumulated in
     the same hashtable walk (the estimate walk
     and the token-array walk were two 20k-entry
     iterations, and the array held a
     (token, variant) tuple per token).  Estimate
     formula unchanged: header + per-doc key/len/
     ord + per-token string + entry bytes bounded
     by posting words (phase 261: packed headers
     make entry bytes about [p_len + 4 * p_count]
     on the 20k-doc shape; a loose estimate
     inflates the helper heap peak).  Lazy slots
     carry [tok_lazy_len >= 0] and a dummy cell
     the write loop never touches. *)
  let n_tokens =
    Hashtbl.length idx.postings + List.length lazy_entries
  in
  let tok_str = Array.make n_tokens "" in
  let tok_cell =
    Array.make n_tokens (new_posting_cell "")
  in
  let tok_lazy_off = Array.make n_tokens 0 in
  let tok_lazy_len = Array.make n_tokens (-1) in
  let estimate =
    let acc = ref (4096 + (22 * idx.next_did)) in
    let at = ref 0 in
    Hashtbl.iter
      (fun token cell ->
        tok_str.(!at) <- token;
        tok_cell.(!at) <- cell;
        incr at;
        acc :=
          !acc + String.length token + 4 + cell.p_len
          + (4 * cell.p_count))
      idx.postings;
    List.iter
      (fun (token, off, len) ->
        tok_str.(!at) <- token;
        tok_lazy_off.(!at) <- off;
        tok_lazy_len.(!at) <- len;
        incr at;
        acc := !acc + String.length token + 16 + len)
      lazy_entries;
    !acc
  in
  timing_log "encode-estimate" t_enc_all;
  let w =
    { bw_bytes = Bytes.create (max 65536 estimate);
      bw_pos = 0 }
  in
  bw_str w idx.table;
  bw_varint w (List.length idx.columns);
  List.iter (bw_str w) idx.columns;
  bw_str w (string_of_tokenizer idx.tokenizer);
  bw_str w idx.fingerprint;
  let trust_off = w.bw_pos in
  (match idx.trust_stat with
   | None -> bw_byte w 0
   | Some (ino, size, mtime, ctime) ->
       bw_byte w 1;
       bw_varint w ino;
       bw_varint w size;
       let put_f64 f =
         let bits = Int64.bits_of_float f in
         bw_ensure w 8;
         for i = 0 to 7 do
           Bytes.unsafe_set w.bw_bytes (w.bw_pos + i)
             (Char.chr
                (Int64.to_int
                   (Int64.shift_right_logical bits (8 * i))
                 land 255))
         done;
         w.bw_pos <- w.bw_pos + 8
       in
       put_f64 mtime;
       put_f64 ctime);
  let trust_len = w.bw_pos - trust_off in
  bw_varint w idx.next_did;
  (* Phase 259: local-cursor encode for the two
     hot loops (docs, token entries).  The writer
     record form paid a function call plus field
     load/store per varint byte; here capacity is
     ensured once per doc block / per token and
     varints write through local refs. *)
  let bytes = ref w.bw_bytes in
  let pos = ref w.bw_pos in
  let ensure extra =
    if !pos + extra > Bytes.length !bytes then begin
      w.bw_pos <- !pos;
      bw_ensure w extra;
      bytes := w.bw_bytes;
      pos := w.bw_pos
    end
  in
  let put_varint n =
    if n < 128 then begin
      Bytes.unsafe_set !bytes !pos (Char.chr n);
      incr pos
    end
    else if n < 16384 then begin
      Bytes.unsafe_set !bytes !pos
        (Char.chr ((n land 127) lor 128));
      Bytes.unsafe_set !bytes (!pos + 1) (Char.chr (n lsr 7));
      pos := !pos + 2
    end
    else begin
      let n = ref n in
      while !n >= 128 do
        Bytes.unsafe_set !bytes !pos
          (Char.chr ((!n land 127) lor 128));
        incr pos;
        n := !n lsr 7
      done;
      Bytes.unsafe_set !bytes !pos (Char.chr !n);
      incr pos
    end
  in
  ensure (24 * idx.next_did + 64);
  let docs_done = ref false in
  if !encode_docs_c_enabled then begin
    let start = !pos in
    let result =
      encode_docs_c idx.docs_by_id idx.next_did !bytes
        start (Bytes.length !bytes)
    in
    let result =
      if result = -2 then begin
        pos := start;
        ensure (48 * idx.next_did + 64);
        encode_docs_c idx.docs_by_id idx.next_did !bytes
          !pos (Bytes.length !bytes)
      end
      else result
    in
    if result >= 0 then begin
      pos := result;
      docs_done := true
    end
    else pos := start
  end;
  if not !docs_done then
  for did = 0 to idx.next_did - 1 do
    match
      if did < Array.length idx.docs_by_id then
        idx.docs_by_id.(did)
      else None
    with
    | None ->
        Bytes.unsafe_set !bytes !pos '\000';
        incr pos
    | Some doc ->
        (* key frame is at most 1 + max(17, 1 +
           key length); ensure the general bound *)
        ensure (String.length doc.key + 32);
        Bytes.unsafe_set !bytes !pos '\001';
        incr pos;
        (* compact key inline (the [bw_key] form);
           anything else falls back to [bw_key] *)
        let key = doc.key in
        let kn = String.length key in
        let compact =
          if kn >= 34 && key.[32] = '#' then begin
            let valid = ref true in
            (* phase 260: known-compact keys skip
               the 32-char hex re-validation *)
            if not doc.key_compact then
              for i = 0 to 31 do
                if hex_val_table.(Char.code key.[i]) < 0
                then valid := false
              done;
            let occ = ref 0 in
            if kn > 34 && key.[33] = '0' then valid := false;
            if kn - 33 > 18 then valid := false;
            (* phase 264: occ 0 is the build shape;
               the digit loop below still validates
               every other form exactly *)
            for i = (if kn = 34 && key.[33] = '0' then kn else 33)
                    to kn - 1 do
              let c = key.[i] in
              if c < '0' || c > '9' then valid := false
              else begin
                occ := (!occ * 10) + (Char.code c - 0x30);
                if !occ < 0 then valid := false
              end
            done;
            if !valid then Some !occ else None
          end
          else None
        in
        (match compact with
         | Some occ ->
             Bytes.unsafe_set !bytes !pos '\001';
             for i = 0 to 15 do
               Bytes.unsafe_set !bytes (!pos + 1 + i)
                 (Char.chr
                    ((hex_val_table.(Char.code key.[2 * i])
                      lsl 4)
                     lor
                     hex_val_table.(Char.code key.[2 * i + 1])))
             done;
             pos := !pos + 17;
             put_varint occ
         | None ->
             w.bw_bytes <- !bytes;
             w.bw_pos <- !pos;
             bw_key w key;
             bytes := w.bw_bytes;
             pos := w.bw_pos;
             ensure 16);
        put_varint doc.len;
        put_varint doc.ord
  done;
  timing_log "encode-docs" t_enc_all;
  (* Phase 255: tokens are written in sorted order
     so the decoder can keep the lazy directory as
     sorted slices and binary-search it instead of
     building a 20k-entry hashtable of token
     strings.  Layout and magic unchanged; a
     pre-255 unsorted directory still decodes (to
     the hashtable form). *)
  let token_order =
    let t269_0 =
      if timing269_enabled then D.monotonic_now () else 0.0
    in
    let order = sort_token_order tok_str in
    if timing269_enabled then
      timing269_add_id 7 (D.monotonic_now () -. t269_0);
    order
  in
  timing_log "encode-pre-tokens" t_enc_all;
  ensure 8;
  put_varint n_tokens;
  let run_ocaml_tokens from_oi =
  for oi = from_oi to n_tokens - 1 do
    let ti = token_order.(oi) in
    let token = tok_str.(ti) in
    if tok_lazy_len.(ti) >= 0 then begin
      let offset = tok_lazy_off.(ti) in
      let len = tok_lazy_len.(ti) in
          ensure (String.length token + len + 16);
          put_varint (String.length token);
          Bytes.blit_string token 0 !bytes !pos
            (String.length token);
          pos := !pos + String.length token;
          (* Phase 254: still-lazy tokens copy their
             entry bytes verbatim -- persisting after
             an insert-only sync must not materialize
             every posting just to re-encode it. *)
          put_varint len;
          Bytes.blit_string
            (Option.get idx.lazy_postings).lz_blob.sb_raw
            offset !bytes !pos len;
          pos := !pos + len
    end
    else begin
      let cell = tok_cell.(ti) in
          posting_trim cell;
          (* entries byte length first, so the lazy
             directory can skip a token's entries
             without decoding them; reserve the
             widest varint the entry bound needs,
             encode in place, backpatch and shift.
             True upper bound: every encoded varint
             is at most 5 bytes and there are at most
             [2 * p_len + 1] of them (one per posting
             word, one column count per entry, plus
             the entry count). *)
          let bound = (10 * cell.p_len) + 16 in
          (* phase 261: ensure in chunks, not the
             whole-token bound -- ensuring
             [10 * p_len] for a common token near
             the end of the blob doubled the
             writer buffer (about +2.7MB transient
             and a full copy) even though the
             estimate already covered the blob.
             The bound still sizes the reserved
             length-varint slot; each entry ensures
             its own encoded bound below. *)
          ensure (String.length token + 64);
          put_varint (String.length token);
          Bytes.blit_string token 0 !bytes !pos
            (String.length token);
          pos := !pos + String.length token;
          let reserve = varint_len bound in
          let len_at = !pos in
          pos := !pos + reserve;
          let entries_at = !pos in
          (* Phase 265: single-column entries encode
             in C (the per-entry OCaml loop was most
             of the ~21ms encode on the 20k-doc
             shape); a shape mismatch falls back to
             the general loop below from the same
             position, byte-identical either way. *)
          let c_result =
            encode_entries cell.p_buf cell.p_len
              cell.p_count !bytes entries_at
              (Bytes.length !bytes)
          in
          let c_result =
            if c_result = -2 then begin
              pos := entries_at;
              ensure (16 + (16 * cell.p_count)
                      + (5 * cell.p_len));
              encode_entries cell.p_buf cell.p_len
                cell.p_count !bytes entries_at
                (Bytes.length !bytes)
            end
            else c_result
          in
          if c_result >= 0 then pos := c_result
          else begin
          put_varint cell.p_count;
          let pbuf = cell.p_buf in
          let at = ref 0 in
          (* Phase 262: [prev] hoisted out of the
             entry loop (a ref per entry before)
             and single-byte varints (position
             deltas, [n_pos], column) written
             inline instead of through the
             [put_varint] closure; bytes unchanged. *)
          let prev = ref 0 in
          while !at < cell.p_len do
            let header = pbuf.(!at) in
            let entry_len = header_hi header in
            let entry_end = !at + entry_len in
            if
              !pos + 16 + (5 * (entry_len + 2))
              > Bytes.length !bytes
            then ensure (16 + (5 * (entry_len + 2)));
            if
              entry_len >= 2
              && header_lo pbuf.(!at + 1) = 0
              && entry_len = 2 + header_hi pbuf.(!at + 1)
            then begin
              put_varint (header_lo header);
              Bytes.unsafe_set !bytes !pos '\001';
              Bytes.unsafe_set !bytes (!pos + 1) '\000';
              pos := !pos + 2;
              let n_pos = header_hi pbuf.(!at + 1) in
              if n_pos < 128 then begin
                Bytes.unsafe_set !bytes !pos
                  (Char.chr n_pos);
                incr pos
              end
              else put_varint n_pos;
              prev := 0;
              for i = 0 to n_pos - 1 do
                let p = pbuf.(!at + 2 + i) in
                let v = if i = 0 then p else p - !prev in
                if v < 128 then begin
                  Bytes.unsafe_set !bytes !pos
                    (Char.chr v);
                  incr pos
                end
                else put_varint v;
                prev := p
              done;
              at := entry_end
            end
            else begin
              put_varint (header_lo header);
              let n_cols = ref 0 in
              let seg = ref (!at + 1) in
              while !seg < entry_end do
                incr n_cols;
                seg := !seg + 1 + header_hi pbuf.(!seg)
              done;
              put_varint !n_cols;
              let seg = ref (!at + 1) in
              while !seg < entry_end do
                let seg_header = pbuf.(!seg) in
                let n_pos = header_hi seg_header in
                let col = header_lo seg_header in
                if col < 128 then begin
                  Bytes.unsafe_set !bytes !pos
                    (Char.chr col);
                  incr pos
                end
                else put_varint col;
                if n_pos < 128 then begin
                  Bytes.unsafe_set !bytes !pos
                    (Char.chr n_pos);
                  incr pos
                end
                else put_varint n_pos;
                prev := 0;
                for i = 0 to n_pos - 1 do
                  let p = pbuf.(!seg + 1 + i) in
                  let v =
                    if i = 0 then p else p - !prev
                  in
                  if v < 128 then begin
                    Bytes.unsafe_set !bytes !pos
                      (Char.chr v);
                    incr pos
                  end
                  else put_varint v;
                  prev := p
                done;
                seg := !seg + 1 + n_pos
              done;
              at := entry_end
            end
          done;
          end;
          let entries_len = !pos - entries_at in
          let len_size = varint_len entries_len in
          if len_size < reserve then begin
            Bytes.blit !bytes entries_at !bytes
              (len_at + len_size) entries_len;
            pos := len_at + len_size + entries_len
          end;
          (* write the length varint in place *)
          let saved = !pos in
          pos := len_at;
          put_varint entries_len;
          pos := saved
    end
  done
  in
  (* Phase 274: fused C token-section encode when
     no lazy entries exist; [posting_trim] (which
     allocates) runs as an OCaml pre-pass over
     the same cells the loop would trim, so
     resident capacity after encode is unchanged.
     -1 resumes the OCaml loop at the failing
     token from its frame start; -2 grows the
     writer and retries the C call there.  Bytes
     are the OCaml loop's exactly either way. *)
  let tokens_done =
    if
      !encode_tokens_c_enabled && lazy_entries = []
      && n_tokens > 0
    then begin
      Array.iter posting_trim tok_cell;
      let scratch = Array.make 3 0 in
      let rec attempt from_oi =
        let r =
          encode_tokens_c tok_str tok_cell token_order
            from_oi !bytes !pos (Bytes.length !bytes)
            scratch
        in
        if r >= 0 then begin
          pos := r;
          true
        end
        else if r = -2 then begin
          pos := scratch.(1);
          ensure (max 65536 scratch.(2));
          attempt scratch.(0)
        end
        else begin
          pos := scratch.(1);
          run_ocaml_tokens scratch.(0);
          true
        end
      in
      attempt 0
    end
    else false
  in
  if not tokens_done then run_ocaml_tokens 0;
  w.bw_bytes <- !bytes;
  w.bw_pos <- !pos;
  (* phase 261: hand the writer buffer itself
     to the caller as a slice ([sb_len] bounds
     every read/write) instead of copying the
     whole blob out of it -- the copy doubled
     the encode transient in the helper.  The
     estimate slack past [sb_len] is never
     written, checksummed or decoded. *)
  timing_log "encode-total" t_enc_all;
  ( { sb_raw = Bytes.unsafe_to_string w.bw_bytes;
      sb_off = 0; sb_len = w.bw_pos },
    trust_off, trust_len )

let encode_index_blob idx =
  let blob, _, _ = encode_index_blob_gen idx in
  blob

(* Phase 272: patch a pre-encoded blob's trust
   field to [trust] in place; [false] when the
   new field does not fit the reserved length
   exactly (the caller re-encodes).  Field bytes
   are [encode_index_blob_gen]'s exactly. *)
let patch_preencoded_trust pe trust =
  let w = { bw_bytes = Bytes.create 64; bw_pos = 0 } in
  (match trust with
   | None -> bw_byte w 0
   | Some (ino, size, mtime, ctime) ->
       bw_byte w 1;
       bw_varint w ino;
       bw_varint w size;
       let put_f64 f =
         let bits = Int64.bits_of_float f in
         bw_ensure w 8;
         for i = 0 to 7 do
           Bytes.unsafe_set w.bw_bytes (w.bw_pos + i)
             (Char.chr
                (Int64.to_int
                   (Int64.shift_right_logical bits (8 * i))
                 land 255))
         done;
         w.bw_pos <- w.bw_pos + 8
       in
       put_f64 mtime;
       put_f64 ctime);
  if w.bw_pos <> pe.pe_trust_len then false
  else begin
    Bytes.blit w.bw_bytes 0
      (Bytes.unsafe_of_string pe.pe_blob.sb_raw)
      (pe.pe_blob.sb_off + pe.pe_trust_off) w.bw_pos;
    true
  end

let preencode_enabled () =
  not (D.env_is_off "OPENCODE_DUCK_FTS_PRECODE")

type blob_cursor = {
  bc_raw : string;
  mutable bc_pos : int;
  bc_end : int;
}

let bc_byte cur =
  if cur.bc_pos >= cur.bc_end then raise Sidecar_bad;
  let b = Char.code cur.bc_raw.[cur.bc_pos] in
  cur.bc_pos <- cur.bc_pos + 1;
  b

let bc_varint cur =
  if cur.bc_pos >= cur.bc_end then raise Sidecar_bad;
  let b = Char.code cur.bc_raw.[cur.bc_pos] in
  if b < 128 then begin
    cur.bc_pos <- cur.bc_pos + 1;
    b
  end
  else begin
    let rec go shift acc =
      if shift >= 63 then raise Sidecar_bad;
      let b = bc_byte cur in
      let acc = acc lor ((b land 127) lsl shift) in
      if acc < 0 then raise Sidecar_bad;
      if b land 128 = 0 then acc else go (shift + 7) acc
    in
    go 0 0
  end

let bc_bytes cur n =
  if n < 0 || cur.bc_pos + n > cur.bc_end then raise Sidecar_bad;
  let s = String.sub cur.bc_raw cur.bc_pos n in
  cur.bc_pos <- cur.bc_pos + n;
  s

let bc_str cur =
  let n = bc_varint cur in
  bc_bytes cur n

let bc_f64 cur =
  let bits = ref 0L in
  for i = 0 to 7 do
    bits :=
      Int64.logor !bits
        (Int64.shift_left (Int64.of_int (bc_byte cur)) (8 * i))
  done;
  Int64.float_of_bits !bits

(* Phase 256: two-char hex per byte value, so
   [bc_key] blits instead of indexing a digit
   string twice per byte over 20k doc keys. *)
let hex_pairs =
  let hex = "0123456789abcdef" in
  Array.init 256 (fun v ->
      String.init 2 (fun i ->
          hex.[if i = 0 then v lsr 4 else v land 15]))

let bc_key cur =
  match bc_byte cur with
  | 0 -> (bc_str cur, false)
  | 1 ->
      let raw = bc_bytes cur 16 in
      let occ = bc_varint cur in
      let occ_s = string_of_int occ in
      let out = Bytes.create (33 + String.length occ_s) in
      for i = 0 to 15 do
        Bytes.blit_string hex_pairs.(Char.code raw.[i]) 0 out
          (2 * i) 2
      done;
      Bytes.set out 32 '#';
      Bytes.blit_string occ_s 0 out 33 (String.length occ_s);
      (Bytes.unsafe_to_string out, true)
  | _ -> raise Sidecar_bad

(* Decode one blob to (meta, index); [None] on any
   inconsistency.  Counts are bounded by the blob
   size so a crafted count cannot force a huge
   allocation before the bounds checks bite. *)
let decode_index_blob name blob =
  try
    let cur =
      { bc_raw = blob.sb_raw; bc_pos = blob.sb_off;
        bc_end = blob.sb_off + blob.sb_len }
    in
    let bounded n =
      if n < 0 || n > blob.sb_len then raise Sidecar_bad;
      n
    in
    let table = bc_str cur in
    let n_cols = bounded (bc_varint cur) in
    if n_cols > 64 then raise Sidecar_bad;
    let columns = List.init n_cols (fun _ -> bc_str cur) in
    let tokenizer_s = bc_str cur in
    let fingerprint = bc_str cur in
    let trust_stat =
      match bc_byte cur with
      | 0 -> None
      | 1 ->
          let ino = bc_varint cur in
          let size = bc_varint cur in
          let mtime = bc_f64 cur in
          let ctime = bc_f64 cur in
          Some (ino, size, mtime, ctime)
      | _ -> raise Sidecar_bad
    in
    let tokenizer =
      match tokenizer_of_string tokenizer_s with
      | Ok tokenizer -> tokenizer
      | Error _ -> raise Sidecar_bad
    in
    let n_slots = bounded (bc_varint cur) in
    (* Phase 256: the docs map stays lazy, so its
       hashtable starts small ([ensure_docs_hash]
       builds it at first mutation sync); sizing it
       for [n_slots] allocated a 20k-bucket table on
       every embedded-first search.  Postings grow
       by decoded token only. *)
    let idx =
      empty_index ~docs_hint:16 ~postings_hint:64 name
        table columns tokenizer
    in
    idx.docs_by_id <- Array.make (max 64 n_slots) None;
    (* Phase 255: docs stay lazy -- no key hashtable
       at decode ([ensure_docs_hash] builds it at
       first mutation sync); duplicate keys are
       still refused, by sorting the decoded keys.
       Rows are placeholders ([rows_lazy]). *)
    let keys = Array.make n_slots "" in
    let key_hashes = Array.make n_slots 0 in
    let n_keys = ref 0 in
    for did = 0 to n_slots - 1 do
      match bc_byte cur with
      | 0 -> ()
      | 1 ->
          let key, key_compact = bc_key cur in
          let len = bc_varint cur in
          let ord = bc_varint cur in
          keys.(!n_keys) <- key;
          key_hashes.(!n_keys) <- Hashtbl.hash key;
          incr n_keys;
          let doc =
            { key; key_compact; did; row = []; ord; len;
              terms = [||] }
          in
          idx.docs_by_id.(did) <- Some doc;
          idx.n_docs <- idx.n_docs + 1;
          idx.total_len <- idx.total_len + len
      | _ -> raise Sidecar_bad
    done;
    (* Duplicate-key refusal without a hashtable or
       a 20k sort (8-12ms measured): open-addressing
       over key hashes in a flat int array, full
       keys verified only on a hash collision. *)
    let cap =
      let rec go c = if c >= 2 * !n_keys + 16 then c else go (2 * c) in
      go 64
    in
    let dup_table = Array.make cap (-1) in
    let mask = cap - 1 in
    for j = 0 to !n_keys - 1 do
      let h = key_hashes.(j) in
      let slot = ref (h land mask) in
      let rec probe () =
        let cur = dup_table.(!slot) in
        if cur = -1 then dup_table.(!slot) <- j
        else if key_hashes.(cur) = h then begin
          if keys.(cur) = keys.(j) then raise Sidecar_bad;
          slot := (!slot + 1) land mask;
          probe ()
        end
        else begin
          slot := (!slot + 1) land mask;
          probe ()
        end
      in
      probe ()
    done;
    idx.docs_lazy <- true;
    idx.rows_lazy <- true;
    idx.terms_deferred <- true;
    idx.next_did <- n_slots;
    let n_tokens = bounded (bc_varint cur) in
    (* Phase 254: directory only -- token -> entries
       offset.  Entries decode lazily per token
       ([postings_of]) or all at once before a
       mutation sync / persist
       ([materialize_postings]).  Phase 255: the
       directory scans into slice arrays without
       allocating token strings; sorted order (the
       current encoder) keeps the array form for
       binary search, an unsorted pre-255 directory
       falls back to the hashtable form.  Duplicate
       tokens are refused either way. *)
    let tok_off = Array.make n_tokens 0 in
    let tok_len = Array.make n_tokens 0 in
    let ent_off = Array.make n_tokens 0 in
    let ent_len = Array.make n_tokens 0 in
    let sorted = ref true in
    for i = 0 to n_tokens - 1 do
      let len = bc_varint cur in
      if len < 0 || cur.bc_pos + len > cur.bc_end then
        raise Sidecar_bad;
      tok_off.(i) <- cur.bc_pos;
      tok_len.(i) <- len;
      cur.bc_pos <- cur.bc_pos + len;
      let entries_len = bc_varint cur in
      if
        entries_len < 0
        || cur.bc_pos + entries_len > cur.bc_end
      then raise Sidecar_bad;
      ent_off.(i) <- cur.bc_pos;
      ent_len.(i) <- entries_len;
      cur.bc_pos <- cur.bc_pos + entries_len;
      if i > 0 then begin
        let c =
          compare_slices cur.bc_raw tok_off.(i) tok_len.(i)
            tok_off.(i - 1) tok_len.(i - 1)
        in
        if c = 0 then raise Sidecar_bad;
        if c < 0 then sorted := false
      end
    done;
    if cur.bc_pos <> cur.bc_end then raise Sidecar_bad;
    let dir =
      if !sorted then
        Dir_sorted
          { d_tok_off = tok_off; d_tok_len = tok_len;
            d_ent_off = ent_off; d_ent_len = ent_len;
            d_remaining = n_tokens }
      else begin
        let h = Hashtbl.create (max 16 n_tokens) in
        for i = 0 to n_tokens - 1 do
          let token =
            String.sub cur.bc_raw tok_off.(i) tok_len.(i)
          in
          if Hashtbl.mem h token then raise Sidecar_bad;
          Hashtbl.replace h token (ent_off.(i), ent_len.(i))
        done;
        Dir_hash h
      end
    in
    idx.fingerprint <- fingerprint;
    idx.source <- "sidecar";
    idx.trust_stat <- trust_stat;
    idx.lazy_postings <-
      Some
        { lz_blob = blob; lz_dir = dir;
          lz_stamp = Array.make n_slots 0; lz_epoch = 0;
          lz_slots = n_slots; lz_ncols = n_cols };
    Some
      ( { s_table = table; s_columns = columns;
          s_tokenizer = tokenizer_s;
          s_fingerprint = fingerprint;
          s_trust_stat = trust_stat },
        idx )
  with Sidecar_bad -> None

(* Decode one token's entries at [offset] in the
   lazy blob, consing the token onto each doc's
   terms.  Raises [Sidecar_bad] on inconsistency;
   callers on the query path treat that as an
   absent token only after the digest check has
   already passed -- a digest-valid blob our own
   encoder wrote cannot be inconsistent, so this
   is a crafted-cache bound, not a data path. *)
let decode_lazy_entries idx lz token offset =
  let blob = lz.lz_blob in
  let raw = blob.sb_raw in
  let end_ = blob.sb_off + blob.sb_len in
  let pos = ref offset in
  (* Phase 255: local-cursor varint decode.  The
     bc_* cursor form paid a record-field load and
     a closure call per varint; a phrase query on
     the 20k shape decodes ~36k entries / ~250k
     varints on first use.  Bounds and messages
     (Sidecar_bad) mirror the bc form exactly. *)
  let varint () =
    if !pos >= end_ then raise Sidecar_bad;
    let b = Char.code raw.[!pos] in
    if b < 128 then begin
      incr pos;
      b
    end
    else begin
      let rec go shift acc =
        if shift >= 63 then raise Sidecar_bad;
        if !pos >= end_ then raise Sidecar_bad;
        let b = Char.code raw.[!pos] in
        incr pos;
        let acc = acc lor ((b land 127) lsl shift) in
        if acc < 0 then raise Sidecar_bad;
        if b land 128 = 0 then acc else go (shift + 7) acc
      in
      go 0 0
    end
  in
  let bounded n =
    if n < 0 || n > blob.sb_len then raise Sidecar_bad;
    n
  in
  lz.lz_epoch <- lz.lz_epoch + 1;
  let epoch = lz.lz_epoch in
  let stamp = lz.lz_stamp in
  let docs_by_id = idx.docs_by_id in
  let n_entries = bounded (varint ()) in
  let cell = new_posting_cell token in
  for _ = 1 to n_entries do
    let did = varint () in
    if did >= lz.lz_slots || did > pack_lo_mask then
      raise Sidecar_bad;
    if stamp.(did) = epoch then raise Sidecar_bad;
    stamp.(did) <- epoch;
    let n_per_col = bounded (varint ()) in
    if n_per_col > 64 then raise Sidecar_bad;
    (* Phase 257: decode straight into the flat
       posting buffer, appending each entry.
       Validation order and [Sidecar_bad] points
       mirror the old list form exactly; the
       entry length word is backpatched once
       its segments are read. *)
    posting_ensure cell 1;
    let base = cell.p_len in
    cell.p_len <- base + 1;
    for _ = 1 to n_per_col do
      let col = varint () in
      if col >= max 1 lz.lz_ncols || col > pack_lo_mask then
        raise Sidecar_bad;
      let n_pos = bounded (varint ()) in
      (* each position is at least one varint
         byte: refuse before allocating *)
      if n_pos > end_ - !pos || n_pos > pack_lo_mask then
        raise Sidecar_bad;
      posting_ensure cell (1 + n_pos);
      let buf = cell.p_buf in
      let at = cell.p_len in
      buf.(at) <- pack_header col n_pos;
      let prev = ref 0 in
      for i = 0 to n_pos - 1 do
        let delta = varint () in
        let p =
          if i = 0 then delta
          else begin
            if delta < 1 then raise Sidecar_bad;
            !prev + delta
          end
        in
        buf.(at + 1 + i) <- p;
        prev := p
      done;
      cell.p_len <- at + 1 + n_pos
    done;
    if cell.p_len - base > pack_lo_mask then
      raise Sidecar_bad;
    cell.p_buf.(base) <-
      pack_header did (cell.p_len - base);
    cell.p_count <- cell.p_count + 1;
    match docs_by_id.(did) with
    | Some doc ->
        (* phase 256: terms rebuild at
           materialize time (see [terms_deferred]) *)
        if not idx.terms_deferred then
          doc.terms <- Array.append doc.terms [| token |]
    | None -> ()
  done;
  posting_trim cell;
  cell

(* Phase 256: re-derive every doc's [terms] from
   the materialized postings (the deferred-terms
   rebuild).  Clearing first makes docs added by a
   sync while deferred exact too: their entries
   are in the same postings cells.  Orphan dids
   from a damaged sidecar have no doc and are
   skipped, as at decode. *)
let rebuild_terms idx =
  if idx.terms_deferred then begin
    (* phase 257: two passes over postings --
       count terms per doc, allocate exact
       arrays, fill by cursor -- so no per-doc
       term list is ever consed *)
    let counts = Array.make (Array.length idx.docs_by_id) 0 in
    Hashtbl.iter
      (fun _token cell ->
        let buf = cell.p_buf in
        let at = ref 0 in
        while !at < cell.p_len do
          let header = buf.(!at) in
          let did = header_lo header in
          if did < Array.length counts then
            (match idx.docs_by_id.(did) with
             | Some _ -> counts.(did) <- counts.(did) + 1
             | None -> ());
          at := !at + header_hi header
        done)
      idx.postings;
    Array.iter
      (function
        | Some doc -> doc.terms <- Array.make counts.(doc.did) ""
        | None -> ())
      idx.docs_by_id;
    let cursors = Array.make (Array.length idx.docs_by_id) 0 in
    Hashtbl.iter
      (fun token cell ->
        let buf = cell.p_buf in
        let at = ref 0 in
        while !at < cell.p_len do
          let header = buf.(!at) in
          let did = header_lo header in
          if did < Array.length cursors then
            (match idx.docs_by_id.(did) with
             | Some doc ->
                 doc.terms.(cursors.(did)) <- token;
                 cursors.(did) <- cursors.(did) + 1
             | None -> ());
          at := !at + header_hi header
        done)
      idx.postings;
    idx.terms_deferred <- false
  end

(* Postings for [token], decoding lazily on first
   use.  A crafted blob whose entries fail to decode
   answers as absent and drops the lazy state, so
   the next sync rebuilds from rows. *)
let postings_of idx token =
  match Hashtbl.find_opt idx.postings token with
  | Some _ as hit -> hit
  | None -> (
      match idx.lazy_postings with
      | None -> None
      | Some lz -> (
          match lazy_dir_find lz token with
          | None -> None
          | Some (offset, _len) -> (
              try
                let cell =
                  decode_lazy_entries idx lz token offset
                in
                lazy_dir_consume lz token;
                Hashtbl.replace idx.postings token cell;
                Some cell
              with Sidecar_bad ->
                idx.lazy_postings <- None;
                (* terms must not stay deferred past
                   the lazy state: rebuild from what
                   decoded, so a later removal never
                   trusts an empty term list *)
                rebuild_terms idx;
                None)))

let materialize_postings idx =
  match idx.lazy_postings with
  | None -> rebuild_terms idx
  | Some lz ->
      let tokens =
        List.map (fun (token, _, _) -> token)
          (lazy_dir_entries lz)
      in
      List.iter (fun token -> ignore (postings_of idx token))
        tokens;
      idx.lazy_postings <- None;
      rebuild_terms idx

let () = materialize_postings_hook := materialize_postings

let () = postings_of_hook := postings_of

(* Tokens matching [prefix], from materialized
   postings and the lazy directory alike. *)
let tokens_with_prefix idx prefix plen =
  let has_prefix token =
    String.length token >= plen
    &&
    let rec go i =
      i >= plen || (token.[i] = prefix.[i] && go (i + 1))
    in
    go 0
  in
  let acc = ref [] in
  Hashtbl.iter
    (fun token _ -> if has_prefix token then acc := token :: !acc)
    idx.postings;
  (match idx.lazy_postings with
   | Some lz ->
       List.iter
         (fun (token, _, _) ->
           if has_prefix token then acc := token :: !acc)
         (lazy_dir_entries lz)
   | None -> ());
  !acc


(* ---- sidecar persistence (best-effort cache) ---- *)

let sidecar_checksum payload =
  let lane = D.lane64_sub payload 0 (String.length payload) in
  Printf.sprintf "%016Lx%016Lx" lane
    (Int64.logxor lane 0x9e3779b97f4a7c15L)

let sidecar_checksum_ok raw off len field =
  let lane = D.lane64_sub raw off len in
  Printf.sprintf "%016Lx%016Lx" lane
    (Int64.logxor lane 0x9e3779b97f4a7c15L)
  = field
  || Digest.to_hex (Digest.substring raw off len) = field

let load_sidecar mgr =
  if
    (not mgr.sidecar_loaded)
    && D.windows_path_error ~headroom:7 mgr.db_path = None
  then begin
    mgr.sidecar_loaded <- true;
    let path = sidecar_path mgr.db_path in
    (try
       let fd = D.open_read_regular path in
       Fun.protect
         ~finally:(fun () -> Unix.close fd)
         (fun () ->
           let len = (Unix.fstat fd).Unix.st_size in
           let ic = Unix.in_channel_of_descr fd in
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
               (* Phase 255: checksum in place, no
                  payload copy.  Current sidecars carry
                  a lane64 field (C checksum, ~1ms on
                  2.3MB against MD5's ~6ms; both are
                  unkeyed consistency checks over a
                  cache, never a trust root); pre-255
                  MD5 fields still verify. *)
               if
                 sidecar_checksum_ok raw header_len
                   (String.length raw - header_len) digest
               then begin
                 (* Phase 254: parse only the directory
                    (name -> blob slice); each index
                    decodes on first ensure.  A malformed
                    directory drops the whole sidecar. *)
                 let cur =
                   { bc_raw = raw; bc_pos = header_len;
                     bc_end = String.length raw }
                 in
                 try
                   let n = bc_varint cur in
                   if n > 1024 then raise Sidecar_bad;
                   for _ = 1 to n do
                     let name = bc_str cur in
                     let blob_len = bc_varint cur in
                     if
                       blob_len < 0
                       || cur.bc_pos + blob_len > cur.bc_end
                     then raise Sidecar_bad;
                     Hashtbl.replace mgr.saved name
                       { sb_raw = raw; sb_off = cur.bc_pos;
                         sb_len = blob_len };
                     cur.bc_pos <- cur.bc_pos + blob_len
                   done;
                   if cur.bc_pos <> cur.bc_end then
                     raise Sidecar_bad
                 with Sidecar_bad -> Hashtbl.clear mgr.saved
               end
             end
           end)
     with _ -> ())
  end

let persist mgr =
  if mgr.suppress_persist then begin
    mgr.persisted <- false;
    (* Phase 272: encode now, while the daemon's
       registry commit fsync is still in flight;
       the blob stays in memory (never written)
       until the post-commit persist patches the
       trust stat and writes it.  A build that
       never reaches the deferred refresh (commit
       failure, rollback) leaves the blob unused:
       the fingerprint gate in the real persist
       re-encodes unless the index is unchanged,
       and [forget] drops it. *)
    if preencode_enabled () then
      Hashtbl.iter
        (fun name idx ->
          let t_enc = D.monotonic_now () in
          let blob, trust_off, trust_len =
            encode_index_blob_gen idx
          in
          Hashtbl.replace mgr.preencoded name
            { pe_blob = blob; pe_trust_off = trust_off;
              pe_trust_len = trust_len;
              pe_fingerprint = idx.fingerprint };
          timing_log "preencode" t_enc)
        mgr.indexes
  end
  else begin
  let t_persist = D.monotonic_now () in
  (* phase 271: the sidecar file is about to be
     replaced; packed mappings of the old inode
     must not serve past it *)
  Hashtbl.clear mgr.packed;
  load_sidecar mgr;
  Hashtbl.iter
    (fun _ idx -> idx.pending_persist <- 0)
    mgr.indexes;
  Hashtbl.iter
    (fun name idx ->
      let t_enc = D.monotonic_now () in
      let blob =
        match Hashtbl.find_opt mgr.preencoded name with
        | Some pe
          when pe.pe_fingerprint = idx.fingerprint
               && idx.fingerprint <> ""
               && patch_preencoded_trust pe idx.trust_stat ->
            timing_log "persist-preencoded" t_enc;
            pe.pe_blob
        | _ -> encode_index_blob idx
      in
      Hashtbl.remove mgr.preencoded name;
      Hashtbl.replace mgr.saved name blob;
      timing_log "persist-encode" t_enc)
    mgr.indexes;
  (* Phase 259: the payload is written in pieces
     (directory header fragments + index blobs)
     with a streaming lane64 checksum, instead of
     materializing a second whole-payload copy.
     Bytes on disk are unchanged. *)
  let parts = ref [] in
  let total = ref 0 in
  let push s off len =
    parts := (s, off, len) :: !parts;
    total := !total + len
  in
  let header_piece f =
    let buf = Buffer.create 64 in
    f buf;
    let s = Buffer.contents buf in
    push s 0 (String.length s)
  in
  header_piece (fun buf ->
      put_varint buf (Hashtbl.length mgr.saved));
  Hashtbl.iter
    (fun name blob ->
      header_piece (fun buf ->
          put_str buf name;
          put_varint buf blob.sb_len);
      push blob.sb_raw blob.sb_off blob.sb_len)
    mgr.saved;
  let parts = List.rev !parts in
  let checksum =
    let stream = D.lane64_stream_create !total in
    List.iter
      (fun (s, off, len) ->
        D.lane64_stream_feed stream s off len)
      parts;
    let raw = D.lane64_stream_finish stream in
    let lane = ref 0L in
    String.iter
      (fun c ->
        lane :=
          Int64.logor (Int64.shift_left !lane 8)
            (Int64.of_int (Char.code c)))
      raw;
    Printf.sprintf "%016Lx%016Lx" !lane
      (Int64.logxor !lane 0x9e3779b97f4a7c15L)
  in
  let path = sidecar_path mgr.db_path in
  (* phase 217: unique O_EXCL temp at 0600, like every
     other atomic write -- the old predictable
     [<sidecar>.tmp-<pid>] name was opened with
     [open_out_bin], following a planted symlink and
     landing at the umask mode, for a cache whose
     payload is indexed document text *)
  let tmp = ref None in
  mgr.persisted <-
    (try
       (* Phase 305: never persist a sidecar the
          loader would ignore for size (over
          [max_sidecar_bytes] it rebuilds on every
          open); skip the write, serve from memory *)
       if
         !total + String.length sidecar_magic + 33
         > max_sidecar_bytes
       then raise Exit;
       if D.windows_path_error ~headroom:7 mgr.db_path <> None
       then raise Exit;
       let rec open_tmp attempt =
         if attempt <= 0 then raise Exit;
         let name =
           Printf.sprintf "%s.tmp.%d.%d.%d" path (Unix.getpid ())
             attempt
             (int_of_float (Unix.gettimeofday () *. 1e6)
              land 0xffffff)
         in
         match
           Unix.openfile name
             [ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ] 0o600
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
           let write_all data off len =
             let rec go off len =
               if len > 0 then begin
                 let n = Unix.write_substring fd data off len in
                 go (off + n) (len - n)
               end
             in
             go off len
           in
           write_all sidecar_magic 0
             (String.length sidecar_magic);
           write_all checksum 0 (String.length checksum);
           write_all "\n" 0 1;
           List.iter
             (fun (s, off, len) -> write_all s off len)
             parts;
           (* phase 299: preserve an existing sidecar's
              bits; a fresh sidecar stays 0600 *)
           D.apply_preserved_perm fd path);
       (match
          Result.bind (D.check_rename_target path) (fun () ->
              D.check_rename_writable path)
        with
        | Ok () -> ()
        | Error _ -> raise Exit);
       Unix.rename tmp_name path;
       tmp := None;
       (* Phase 259: no fsync of the sidecar file or
          its directory.  The sidecar is a
          best-effort cache, never a trust root:
          every load verifies the checksum, then
          the fingerprint / trust-stat against the
          main file, and any doubt rebuilds by
          diffing rows.  A power loss can therefore
          only resurrect an older sidecar (fingerprint
          mismatch -> re-diff) or tear the new one
          (checksum mismatch -> rebuild); it cannot
          make a search answer from stale postings.
          The acked-write durability boundary is the
          main db file's fsync-before-ack, unchanged.
          The two fsyncs cost ~40ms of the ~85ms
          persist on the 20k-doc shape (file ~26ms,
          directory ~17ms measured), paid on every
          build and every read-your-writes sync. *)
       true
     with _ ->
       (match !tmp with
        | Some t -> (try Unix.unlink t with _ -> ())
        | None -> ());
       false);
  (* Phase 261: a materialized index does not
     also retain its encoded sidecar blob in
     [saved] (about 2.3MB duplicate live bytes
     in the helper on the 20k-doc shape): the
     next persist re-encodes every index in
     [indexes] anyway, and [saved] only needs
     the blobs of indexes not materialized.
     Dropped on write failure too -- the index
     itself is the in-memory truth and the next
     persist re-encodes it. *)
  timing_log "persist-total" t_persist;
  Hashtbl.iter
    (fun name _ -> Hashtbl.remove mgr.saved name)
    mgr.indexes
  end

(* ---- ensure / search / stats ---- *)

let column_index columns column =
  let rec go i = function
    | [] -> None
    | c :: _ when c = column -> Some i
    | _ :: rest -> go (i + 1) rest
  in
  go 0 columns

let note_synced idx db stamp rows =
  let weak = Weak.create 1 in
  Weak.set weak 0 (Some db);
  idx.synced_db <- Some weak;
  idx.synced_stamp <- stamp;
  idx.synced_rows <- rows;
  idx.synced_seq <- D.change_seq db

(* Phase 260: the change-feed sequence is part of
   currency: journal replay advancing a generation
   in place (helper [refresh_snapshot]) bumps no
   mutation stamp, but watched source/registry
   rows record feed changes, so an equal seq on
   the same db value proves no watched mutation
   since the sync. *)
let synced_current idx db stamp rows =
  idx.synced_stamp = stamp && idx.synced_rows = rows
  && idx.synced_seq = D.change_seq db
  &&
  match idx.synced_db with
  | Some weak -> (
      match Weak.get weak 0 with
      | Some old -> old == db
      | None -> false)
  | None -> false

let synced_same_db idx db =
  match idx.synced_db with
  | Some weak -> (
      match Weak.get weak 0 with
      | Some old -> old == db
      | None -> false)
  | None -> false

(* Phase 254: the trust stat for an index synced
   against [db] right now -- [Some] only when the
   db value provably equals the file bytes (zero
   mutation stamp on source + registry tables and
   [D.db_file_stat] agreement), so a sidecar
   carrying it can be trusted by a later process
   whose file still stats identically. *)
(* Phase 269: [D.db_file_stat] alone is the proof
   (see its comment); the old zero-stamp condition
   excluded every index a daemon built after its
   own registry commit. *)
let trust_stat_for mgr db _stamp =
  D.db_file_stat db mgr.db_path

(* Phase 255 trust path: doc rows stay lazy
   ([rows_lazy], set at decode); the trust check
   only validates that doc ordinals are a
   permutation of the table's row count, so winner
   rows can fetch by ordinal at result time.  The
   phase-254 shape folded the whole table to fill
   every doc row (~10ms + 20k rows resident on the
   20k shape) although only the top-k rows are
   ever read.  [false] on any inconsistency -- the
   caller falls back to the streaming sync, never
   serving a half-validated index. *)
let validate_ords idx row_count =
  if idx.n_docs <> row_count then false
  else begin
    let seen = Bytes.make row_count '\000' in
    let ok = ref true in
    Array.iter
      (function
        | None -> ()
        | Some doc ->
            if
              doc.ord < 0 || doc.ord >= row_count
              || Bytes.get seen doc.ord <> '\000'
            then ok := false
            else Bytes.set seen doc.ord '\001')
      idx.docs_by_id;
    !ok
  end

(* Phase 260: incremental sync from the change
   feed.  The source table is watched, so every
   mutation since [synced_seq] -- live journal or
   journal replay advancing a generation -- is a
   feed change with exact old/new rows; applying
   a small delta (<= 64 source changes) replaces
   the full-table fold + per-row digest diff
   (about 52ms on the 20k shape) that a
   read-your-writes search used to pay, the same
   incremental shape sqlite's FTS5 triggers have.
   [None] = fall back to the streaming sync:
   watermark outrun, delta too large, net count
   disagreement, a delete/replace against lazy
   postings (removal would need materialization,
   which the full sync does anyway), or a
   duplicate-row shape whose occurrence suffix /
   ordinal assignment is not derivable from the
   change alone (deleting one of several
   identical rows: which ordinal left is
   unknowable; replacing into an existing
   duplicate base likewise).  Inserts append, so
   a duplicate insert takes occurrence = current
   base count and ordinal = current doc count,
   exactly the full sync's assignment.  A bail
   mid-apply leaves a partially applied index
   that the streaming sync then diffs back to
   exact (added docs not in the table are
   removed, missing docs added, ordinals
   refreshed); removal terms are derived by
   tokenizing the exact old row, so postings of
   a doc the full sync keeps are never stripped.
   The ordered-key fingerprint is not
   incrementally maintainable: it is cleared, so
   a persisted sidecar re-diffs on next load
   instead of being trusted, and [trust_stat]
   clears with it. *)
let sync_index_incremental idx db table col_idxs row_count =
  if
    idx.synced_seq < 0
    || idx.n_docs <> idx.synced_rows
    || not (synced_same_db idx db)
  then None
  else
    match D.changes_since db idx.synced_seq with
    | Error () -> None
    | Ok changes -> (
        let src =
          List.filter
            (fun c -> c.D.ch_table = table)
            changes
        in
        let net =
          List.fold_left
            (fun acc c ->
              acc
              + (match (c.D.ch_old, c.D.ch_new) with
                 | None, Some _ -> 1
                 | Some _, None -> -1
                 | _ -> 0))
            0 src
        in
        let has_removal =
          List.exists
            (fun c -> c.D.ch_old <> None)
            src
        in
        if
          List.length src > 64
          || idx.n_docs + net <> row_count
          || (has_removal && idx.lazy_postings <> None)
        then None
        else begin
          let exception Bail in
          (* docs sharing a 32-char digest base *)
          let base_scan base =
            let count = ref 0 in
            let first = ref None in
            Array.iter
              (function
                | Some doc ->
                    let key = doc.key in
                    if
                      String.length key >= 34
                      && key.[32] = '#'
                    then begin
                      let rec eq i =
                        i >= 32
                        || (key.[i] = base.[i] && eq (i + 1))
                      in
                      if eq 0 then begin
                        incr count;
                        if key = base ^ "#0" then
                          first := Some doc
                      end
                    end
                | None -> ())
              idx.docs_by_id;
            (!count, !first)
          in
          let derived_terms row =
            let seen = Hashtbl.create 64 in
            List.iter
              (fun col_idx ->
                List.iter
                  (fun token ->
                    Hashtbl.replace seen token ())
                  (tokenize_with idx.tokenizer
                     (cell_text row col_idx)))
              col_idxs;
            Array.of_list
              (Hashtbl.fold
                 (fun token () acc -> token :: acc)
                 seen [])
          in
          let added = ref 0 in
          let removed = ref 0 in
          let remove_unique row =
            let base = row_key_base row in
            match base_scan base with
            | 1, Some doc ->
                doc.terms <- derived_terms row;
                let ord = doc.ord in
                remove_doc idx doc;
                incr removed;
                Array.iter
                  (function
                    | Some other when other.ord > ord ->
                        other.ord <- other.ord - 1
                    | _ -> ())
                  idx.docs_by_id;
                ord
            | _ -> raise Bail
          in
          (* the key map is not maintained across
             the delta (or a partial bail): drop it
             to the lazy placeholder up front so
             every later sync rebuilds it from
             [docs_by_id] *)
          idx.docs <- Hashtbl.create 16;
          idx.docs_lazy <- true;
          idx.defer_docs_hash <- true;
          let outcome =
            Fun.protect
              ~finally:(fun () ->
                idx.defer_docs_hash <- false)
              (fun () ->
                try
                  List.iter
                    (fun c ->
                      match (c.D.ch_old, c.D.ch_new) with
                      | None, Some row ->
                          let base = row_key_base row in
                          let count, _ = base_scan base in
                          let key =
                            base ^ "#"
                            ^ string_of_int count
                          in
                          ignore
                            (add_doc idx key idx.n_docs
                               row col_idxs);
                          incr added
                      | Some row, None ->
                          ignore (remove_unique row)
                      | Some old_row, Some new_row ->
                          if old_row <> new_row then begin
                            let new_base =
                              row_key_base new_row
                            in
                            let new_count, _ =
                              base_scan new_base
                            in
                            let old_base =
                              row_key_base old_row
                            in
                            if
                              new_count > 0
                              && new_base <> old_base
                            then raise Bail;
                            let ord =
                              remove_unique old_row
                            in
                            ignore
                              (add_doc idx
                                 (new_base ^ "#0") ord
                                 new_row col_idxs);
                            incr added
                          end
                      | None, None -> raise Bail)
                    src;
                  Some (!added, !removed)
                with Bail -> None)
          in
          match outcome with
          | None -> None
          | Some (added, removed) ->
              if idx.n_docs <> row_count then None
              else begin
                if added > 0 || removed > 0 then begin
                  idx.last_added <- added;
                  idx.last_removed <- removed;
                  idx.fingerprint <- "";
                  idx.trust_stat <- None
                end;
                Some (added, removed)
              end
        end)

(* Caller holds mgr.mutex. *)
(* Phase 268: definition-explicit core of
   [ensure_index], so the FTS helper can build a
   just-created index from the daemon-supplied
   definition while the registry commit fsync is
   still in flight (the registry row is not in the
   file the helper loads yet).  [ensure_index]
   resolves the definition from the registry and
   calls this; semantics are otherwise identical. *)
let ensure_index_def mgr db name table columns tokenizer =
              match D.table_columns db table with
              | None -> other ("no such table: " ^ table)
              | Some table_columns -> (
                  let col_idxs =
                    List.map
                      (column_index table_columns)
                      columns
                  in
                  if List.exists Option.is_none col_idxs then
                    other
                      ("no such column: "
                      ^ List.find
                          (fun column ->
                            column_index table_columns column
                            = None)
                          columns)
                  else
                    let col_idxs = List.map Option.get col_idxs in
                    let stamp =
                      D.mutation_stamp db
                        [ table; registry; tok_registry ]
                    in
                    let row_count = D.table_row_count db table in
                    (* phase 260: watch source + registry
                       so later mutations (live or
                       replay-advanced) feed the
                       incremental sync; registration
                       is idempotent *)
                    D.watch_table_changes db table;
                    D.watch_table_changes db registry;
                    D.watch_table_changes db tok_registry;
                    (* Phase 260: small-delta incremental
                       sync from the change feed, tried
                       before the decode/full path when
                       a matching index is not current;
                       any doubt returns [None] and the
                       full path below diffs the
                       (possibly partially applied)
                       index back to exact.  [refresh]
                       ([force_persist]) keeps the full
                       sync so its persisted fingerprint
                       stays exact. *)
                    let try_incremental () =
                      match
                        Hashtbl.find_opt mgr.indexes name
                      with
                      | Some idx
                        when idx.table = table
                             && idx.columns = columns
                             && idx.tokenizer = tokenizer
                             && idx.synced_columns
                                = table_columns
                             && not mgr.force_persist
                             && not
                                  (synced_current idx db
                                     stamp row_count) -> (
                          match
                            sync_index_incremental idx db
                              table col_idxs row_count
                          with
                          | None -> None
                          | Some (added, removed) ->
                              let delta = added + removed in
                              if delta > 0 then begin
                                idx.source <- "sync";
                                idx.pending_persist <-
                                  idx.pending_persist
                                  + delta;
                                if
                                  idx.n_docs < 1024
                                  || idx.pending_persist
                                     > 64
                                  || not
                                       (Sys.file_exists
                                          (sidecar_path
                                             mgr.db_path))
                                then persist mgr
                                else mgr.persisted <- false
                              end
                              else begin
                                (* Phase 268: delta-0
                                   incremental (the
                                   overlapped-build
                                   shape: only the
                                   registry moved since
                                   the build) upgrades
                                   the trust stat to the
                                   current file before
                                   any persist, so the
                                   sidecar carries the
                                   post-commit stat.
                                   The fingerprint is
                                   exact (no source
                                   change) and
                                   [trust_stat_for]
                                   re-proves db = file. *)
                                (match
                                   trust_stat_for mgr db
                                     stamp
                                 with
                                 | Some _ as trust ->
                                     idx.trust_stat <- trust
                                 | None -> ());
                                if
                                  idx.source = "sync"
                                  || idx.source = "build"
                                then idx.source <- "cache";
                                if
                                  not
                                    (Sys.file_exists
                                       (sidecar_path
                                          mgr.db_path))
                                then persist mgr
                              end;
                              if
                                mgr.drop_doc_rows
                                && not idx.rows_lazy
                              then begin
                                idx.rows_lazy <- true;
                                Array.iter
                                  (function
                                    | Some doc ->
                                        doc.row <- []
                                    | None -> ())
                                  idx.docs_by_id
                              end;
                              note_synced idx db stamp
                                row_count;
                              idx.synced_columns <-
                                table_columns;
                              Some (Ok (idx, table_columns)))
                      | _ -> None
                    in
                    match try_incremental () with
                    | Some result -> result
                    | None -> (
                    match Hashtbl.find_opt mgr.indexes name with
                    | Some idx
                      when idx.table = table
                           && idx.columns = columns
                           && idx.tokenizer = tokenizer
                           && synced_current idx db stamp
                                row_count ->
                        if
                          idx.source = "sync"
                          || idx.source = "build"
                        then idx.source <- "cache";
                        (* Phase 269: an index built
                           in-process inside a
                           txn/batch/idem frame persisted
                           with no trust stat (registry
                           unacked then); the post-commit
                           refresh lands here
                           (synced-current, force-persist
                           excludes the incremental
                           delta-0 upgrade above), so
                           upgrade the trust stat to the
                           committed file and re-persist
                           once -- otherwise the helper's
                           first search re-syncs the whole
                           index (measured helper VmHWM
                           ~49.7MiB on the 20k shape).
                           Fingerprint exactness is
                           synced-current's; trust proof
                           is [trust_stat_for]'s. *)
                        let trust_upgraded =
                          match trust_stat_for mgr db stamp with
                          | Some _ as trust
                            when idx.trust_stat <> trust ->
                              idx.trust_stat <- trust;
                              true
                          | _ -> false
                        in
                        (* Phase 251: a cached manager
                           must still self-heal a deleted
                           sidecar (phase195 pin); one
                           stat per search.  Phase 269:
                           a trust upgrade must not defeat
                           deferred persist (phase259:
                           small delta, sidecar untouched,
                           [persisted] honestly false) --
                           only re-persist when the index
                           is not in deferred state; the
                           in-memory trust stat rides the
                           next real persist. *)
                        if
                          (trust_upgraded && mgr.persisted)
                          || not
                               (Sys.file_exists
                                  (sidecar_path mgr.db_path))
                        then persist mgr;
                        if mgr.drop_doc_rows && not idx.rows_lazy
                        then begin
                          idx.rows_lazy <- true;
                          Array.iter
                            (function
                              | Some doc -> doc.row <- []
                              | None -> ())
                            idx.docs_by_id
                        end;
                        Ok (idx, table_columns)
                    | _ -> (
                        (* Phase 254: decode the sidecar
                           blob first.  When its trust
                           stat still matches the file
                           and this db value provably
                           equals the file bytes, the
                           decoded index is exact: fill
                           doc rows by ordinal from one
                           streamed fold and skip the
                           select_all + per-row digest +
                           fingerprint validation (the
                           embedded-first cost).  Any
                           doubt falls through to the
                           fingerprint path below, which
                           now diffs from the decoded
                           index instead of rebuilding
                           from empty when the source
                           moved. *)
                        let decoded =
                          match
                            Hashtbl.find_opt mgr.indexes name
                          with
                          | Some idx
                            when idx.table = table
                                 && idx.columns = columns
                                 && idx.tokenizer = tokenizer ->
                              None
                          | _ ->
                              load_sidecar mgr;
                              (match
                                 Hashtbl.find_opt mgr.saved
                                   name
                               with
                               | Some blob -> (
                                   match
                                     decode_index_blob name
                                       blob
                                   with
                                   | Some (meta, idx)
                                     when meta.s_table = table
                                          && meta.s_columns
                                             = columns
                                          && meta.s_tokenizer
                                             = string_of_tokenizer
                                                 tokenizer ->
                                       Some (meta, idx)
                                   | _ -> None)
                               | None -> None)
                        in
                        let trust = trust_stat_for mgr db stamp in
                        let trusted =
                          match (decoded, trust) with
                          | Some (meta, idx), Some stat
                            when meta.s_trust_stat = Some stat
                                 && validate_ords idx
                                      row_count ->
                              Some idx
                          | _ -> None
                        in
                        match trusted with
                        | Some idx ->
                            Hashtbl.remove mgr.saved name;
                            idx.last_added <- 0;
                            idx.last_removed <- 0;
                            Hashtbl.replace mgr.indexes name
                              idx;
                            note_synced idx db stamp row_count;
                            idx.synced_columns <-
                              table_columns;
                            mgr.persisted <- true;
                            Ok (idx, table_columns)
                        | None ->
                            (* Phase 255: one streaming
                               sync pass for every
                               non-trust shape (existing
                               index, decoded sidecar,
                               fresh build): fold once,
                               diff in place, retain
                               only added rows.  Source /
                               persist discipline mirrors
                               the phase-254 branches. *)
                            let existing =
                              match
                                Hashtbl.find_opt
                                  mgr.indexes name
                              with
                              | Some idx
                                when idx.table = table
                                     && idx.columns
                                        = columns
                                     && idx.tokenizer
                                        = tokenizer ->
                                  Some idx
                              | _ -> None
                            in
                            let idx, from_sidecar =
                              match (existing, decoded) with
                              | Some idx, _ -> (idx, true)
                              | None, Some (_meta, idx) ->
                                  Hashtbl.remove mgr.saved
                                    name;
                                  (idx, true)
                              | None, None ->
                                  (* phase 258: presize by
                                     the known row count
                                     instead of growing
                                     docs/postings tables
                                     from 64 through nine
                                     rehashes *)
                                  ( empty_index
                                      ~docs_hint:
                                        (max 64 row_count)
                                      ~postings_hint:
                                        (max 64 row_count)
                                      name table columns
                                      tokenizer,
                                    false )
                            in
                            if
                              mgr.drop_doc_rows
                              && not idx.rows_lazy
                            then begin
                              idx.rows_lazy <- true;
                              Array.iter
                                (function
                                  | Some doc -> doc.row <- []
                                  | None -> ())
                                idx.docs_by_id
                            end;
                            let t_sync = D.monotonic_now () in
                            (match
                               sync_index_streaming
                                 ~seen_hint:row_count idx db
                                 table col_idxs
                             with
                             | Error _ as e -> e
                             | Ok (changed, count) ->
                                 timing_log "ensure-sync" t_sync;
                                 let t_post = D.monotonic_now () in
                                 let trust_upgraded =
                                   trust <> None
                                   && idx.trust_stat <> trust
                                 in
                                 idx.trust_stat <- trust;
                                 (* Phase 263: a
                                    build-shaped sync
                                    trims big-cell
                                    capacity overshoot
                                    before persist (see
                                    [posting_trim_tight]) *)
                                 if
                                   changed
                                   && idx.last_added > 1024
                                 then
                                   Hashtbl.iter
                                     (fun _ cell ->
                                       posting_trim_tight
                                         cell)
                                     idx.postings;
                                 (* Phase 258: a rows-lazy
                                    index (daemon/helper
                                    managers, sidecar-
                                    decoded embedded) does
                                    not retain the key ->
                                    doc hash between
                                    syncs: queries read
                                    [docs_by_id], and the
                                    next mutation sync
                                    rebuilds the map via
                                    [ensure_docs_hash]
                                    (the phase-255 lazy
                                    shape, now also after
                                    a build).  Saves the
                                    hash entries plus
                                    bucket array, about
                                    1MB live on the 20k
                                    shape, in helper RSS.
                                    [docs_by_id] excess
                                    capacity trims the
                                    same way. *)
                                 if idx.rows_lazy then begin
                                   idx.docs <-
                                     Hashtbl.create 16;
                                   idx.docs_lazy <- true;
                                   (* build-shaped sync:
                                      doc [terms] arrays
                                      (about 1.9MB live
                                      on the 20k shape)
                                      defer to the
                                      phase-256 rebuild,
                                      which the first
                                      removal sync runs
                                      via materialize;
                                      small syncs keep
                                      exact terms so
                                      churn does not
                                      rebuild per sync *)
                                   if
                                     changed
                                     && idx.n_docs > 1024
                                     && idx.last_added
                                        > idx.n_docs / 2
                                   then begin
                                     Array.iter
                                       (function
                                         | Some doc ->
                                             doc.terms <-
                                               [||]
                                         | None -> ())
                                       idx.docs_by_id;
                                     idx.terms_deferred <-
                                       true
                                   end;
                                   if
                                     Array.length
                                       idx.docs_by_id
                                     > idx.next_did
                                       + idx.next_did / 4
                                     && idx.next_did > 64
                                   then
                                     idx.docs_by_id <-
                                       Array.sub
                                         idx.docs_by_id 0
                                         idx.next_did
                                 end;
                                 Hashtbl.replace mgr.indexes
                                   name idx;
                                 (match existing with
                                  | Some _ ->
                                      if
                                        changed
                                        || trust_upgraded
                                      then begin
                                        if changed then
                                          idx.source <-
                                            "sync";
                                        (* Phase 259: a
                                           small delta on a
                                           large index defers
                                           the whole-index
                                           sidecar re-encode
                                           (encode+write was
                                           ~30-45ms of the
                                           ~140ms ryw sync).
                                           The sidecar is a
                                           cache: a stale one
                                           re-diffs on next
                                           load, [persisted]
                                           reports false
                                           honestly, and the
                                           cumulative delta
                                           forces a persist
                                           past 64 docs.
                                           [refresh] forces. *)
                                        let delta =
                                          if changed then
                                            idx.last_added
                                            + idx.last_removed
                                          else 0
                                        in
                                        idx.pending_persist <-
                                          idx.pending_persist
                                          + delta;
                                        if
                                          mgr.force_persist
                                          || idx.n_docs < 1024
                                          || idx.pending_persist
                                             > 64
                                          || not
                                               (Sys.file_exists
                                                  (sidecar_path
                                                     mgr.db_path))
                                        then persist mgr
                                        else
                                          mgr.persisted <-
                                            false
                                      end
                                      else begin
                                        if
                                          idx.source = "sync"
                                          || idx.source
                                             = "build"
                                        then
                                          idx.source <-
                                            "cache";
                                        if
                                          not
                                            (Sys.file_exists
                                               (sidecar_path
                                                  mgr.db_path))
                                        then persist mgr
                                      end
                                  | None ->
                                      if
                                        (not from_sidecar)
                                        || trust_upgraded
                                      then persist mgr
                                      else
                                        mgr.persisted <-
                                          true);
                                 timing_log "ensure-post-sync" t_post;
                                 note_synced idx db stamp
                                   count;
                                 idx.synced_columns <-
                                   table_columns;
                                 Ok (idx, table_columns)))))

let ensure_index mgr db name =
  match defs db with
  | Error _ as e -> e
  | Ok all -> (
      match List.find_opt (fun (n, _, _) -> n = name) all with
      | None -> other ("unknown fts index: " ^ name)
      | Some (_, table, column_spec) -> (
          match tokenizer_of db name with
          | Error _ as e -> e
          | Ok tokenizer -> (
              match columns_of_string column_spec with
              | Error _ as e -> e
              | Ok columns ->
                  ensure_index_def mgr db name table columns
                    tokenizer)))
(* ---- leaf evaluation ---- *)

(* Phase 250: leaf evaluation over integer doc
   ids.  [tf]/[present]/[occ] are arrays indexed
   by did, built by walking posting lists
   directly -- no per-query hashtable keyed by
   the content-digest doc key, and no occurrence
   lists at all when the caller needs neither
   marks nor NEAR participation ([need_occ]
   false, the plain search path).  Presence is
   membership even when the weighted tf is
   zero, exactly as the old tf hashtable.
   [doc_ids]/[doc_count] hold the present dids
   (df is the count).  [present] is a byte per
   did and [doc_ids] an int array, not bool/list
   shapes: the daemon's memory-tuned GC (16 KiB
   minor heap) makes per-query allocation the
   dominant FTS cost there.  Weighted-tf accumulation follows
   the old occurrence order for term/phrase
   leaves; for prefix leaves the per-token
   increments are added in posting-scan order
   instead of the old reversed occurrence-list
   order, which can differ only in the last
   float ulp for non-unit weights. *)
type leaf_info = {
  tf : float array;
  present : Bytes.t;
  doc_ids : int array;
  doc_count : int;
  idf : float;
  (* did -> (column, start, length) list;
     empty array when occurrences were not
     requested *)
  occ : (int * int * int) list array;
  (* phase 253: scratch to return to the pool
     after evaluation ([None] = fresh buffers,
     re-entrant fallback) *)
  scratch : leaf_scratch option;
}

let fresh_scratch size =
  { s_tf = Array.make size 0.0;
    s_present = Bytes.make size '\000';
    s_doc_ids = Array.make size 0;
    s_occ = Array.make size [];
    s_rests = [];
    s_touched = Array.make size 0 }

let acquire_scratch idx ~pooled size =
  if not pooled then (fresh_scratch size, None)
  else begin
    let scratch =
      match idx.scratch_pool with
      | scratch :: rest ->
          idx.scratch_pool <- rest;
          scratch
      | [] -> fresh_scratch size
    in
    if Array.length scratch.s_tf < size then begin
      scratch.s_tf <- Array.make size 0.0;
      scratch.s_present <- Bytes.make size '\000';
      scratch.s_doc_ids <- Array.make size 0;
      scratch.s_occ <- Array.make size [];
      scratch.s_touched <- Array.make size 0;
      scratch.s_rests <- []
    end;
    (scratch, Some scratch)
  end

(* Clear exactly the dids this leaf touched and
   return the buffers to the pool (bounded, so a
   many-leaf query does not retain unbounded
   scratch). *)
let release_scratch idx info =
  match info.scratch with
  | None -> ()
  | Some scratch ->
      for k = 0 to info.doc_count - 1 do
        let did = info.doc_ids.(k) in
        Bytes.unsafe_set scratch.s_present did '\000';
        scratch.s_tf.(did) <- 0.0;
        if did < Array.length scratch.s_occ then
          scratch.s_occ.(did) <- []
      done;
      (* phase 256: evaluations serialize on the
     manager mutex, so two retained scratches
     cover re-entrancy; eight retained ~8x the
     did-sized buffers in daemon RSS for nothing *)
  if List.length idx.scratch_pool < 2 then
        idx.scratch_pool <- scratch :: idx.scratch_pool

(* [filter] is [None] (all indexed columns) or the
   column indexes a column filter allows; occurrences
   outside it count for neither tf nor df.
   Phase 253: per-posting work is explicit recursion
   returning the weighted tf directly ([nan] = no
   kept occurrence; weights are validated finite by
   the caller, so a kept entry never yields [nan])
   instead of refs, closures and a result tuple per
   posting.  Float accumulation order is unchanged:
   per column in [per_col] order, per position in
   list order. *)
let leaf_info idx ~pooled n_docs weights need_occ
    (leaf, filter, initial) =
  let size = idx.next_did in
  let scratch, scratch_opt = acquire_scratch idx ~pooled size in
  let tf = scratch.s_tf in
  let present = scratch.s_present in
  let occ_arr = if need_occ then scratch.s_occ else [||] in
  let doc_ids = scratch.s_doc_ids in
  let doc_count = ref 0 in
  let weights_arr = Array.of_list weights in
  let weight_of col =
    if col >= 0 && col < Array.length weights_arr then
      weights_arr.(col)
    else 1.0
  in
  let col_kept col =
    match filter with
    | None -> true
    | Some cols -> List.mem col cols
  in
  (* one posting entry of a term/prefix leaf:
     weighted tf over kept occurrences, [nan] when
     none; kept occurrences are pushed (reversed)
     onto [occs] when [need_occ] *)
  (* hoisted out of the per-posting call: defining
     these closures per posting was most of the
     remaining allocation after scratch pooling *)
  (* phase 257: scan one flat entry at [base]
     in [buf]; accumulation order (column
     segments in entry order, positions
     ascending) is the old list order exactly *)
  let entry_tf buf base occs =
    let weighted = ref 0.0 in
    let kept_any = ref false in
    let at = ref (base + 1) in
    let len = base + header_hi buf.(base) in
    while !at < len do
      let seg_header = buf.(!at) in
      let col = header_lo seg_header in
      let n_pos = header_hi seg_header in
      if col_kept col then begin
        let w = weight_of col in
        for i = 0 to n_pos - 1 do
          let pos = buf.(!at + 1 + i) in
          if (not initial) || pos = 0 then begin
            if need_occ then occs := (col, pos, 1) :: !occs;
            weighted := !weighted +. w;
            kept_any := true
          end
        done
      end;
      at := !at + 1 + n_pos
    done;
    if !kept_any then !weighted else nan
  in
  let dummy_occs = ref [] in
  let add_prefix prefix =
    let plen = String.length prefix in
    List.iter
      (fun token ->
        match postings_of idx token with
        | None -> ()
        | Some cell -> begin
          let buf = cell.p_buf in
          let at = ref 0 in
          while !at < cell.p_len do
            let did = header_lo buf.(!at) in
            let occs =
              if need_occ then ref [] else dummy_occs
            in
            let weighted = entry_tf buf !at occs in
            if weighted = weighted then begin
              if Bytes.unsafe_get present did = '\000'
              then begin
                Bytes.unsafe_set present did '\001';
                doc_ids.(!doc_count) <- did;
                incr doc_count
              end;
              tf.(did) <- tf.(did) +. weighted;
              if need_occ then
                occ_arr.(did) <-
                  List.rev !occs @ occ_arr.(did)
            end;
            at := !at + header_hi buf.(!at)
          done
        end)
      (tokens_with_prefix idx prefix plen)
  in
  (match leaf with
   | Term token -> (
       match postings_of idx token with
       | None -> ()
       | Some cell ->
           let buf = cell.p_buf in
           let at = ref 0 in
           while !at < cell.p_len do
             let did = header_lo buf.(!at) in
             let occs =
               if need_occ then ref [] else dummy_occs
             in
             let weighted = entry_tf buf !at occs in
             if weighted = weighted then begin
               if Bytes.unsafe_get present did = '\000'
               then begin
                 Bytes.unsafe_set present did '\001';
                 doc_ids.(!doc_count) <- did;
                 incr doc_count
               end;
               tf.(did) <- weighted;
               if need_occ then
                 occ_arr.(did) <- List.rev !occs
             end;
             at := !at + header_hi buf.(!at)
           done)
   | Prefix prefix -> add_prefix prefix
   | Phrase ([ only ], true) ->
       (* a one-token prefix phrase is a prefix
          leaf (["foo"*] = [foo*] in FTS5; the
          phase-208 empty term with [*] prefixes
          every token) *)
       add_prefix only
   | Phrase ([], _) -> ()
   | Phrase (first :: rest, prefix_last) -> (
       match postings_of idx first with
       | None -> ()
       | Some first_cell ->
           (* per rest token: did -> (posting
              buffer, entry offset), offset [-1] =
              token absent in doc; a present entry
              has at least one column segment.
              Arrays are scratch-lent and cleared
              by touched did below. *)
           let n_rest = List.length rest in
           let fresh_rest () =
             (Array.make size [||], Array.make size (-1))
           in
           let rec take_rests acc n =
             if n = 0 then List.rev acc
             else
               match scratch.s_rests with
               | (bufs, _) as arr :: pool
                 when Array.length bufs >= size ->
                   scratch.s_rests <- pool;
                   take_rests (arr :: acc) (n - 1)
               | _ :: pool ->
                   scratch.s_rests <- pool;
                   take_rests (fresh_rest () :: acc) (n - 1)
               | [] -> take_rests (fresh_rest () :: acc) (n - 1)
           in
           let rest_arrs = Array.of_list (take_rests [] n_rest) in
           if Array.length scratch.s_touched < size * n_rest
           then
             scratch.s_touched <-
               Array.make (size * n_rest) 0;
           let touched = scratch.s_touched in
           let touched_count = ref 0 in
           let touch did =
             touched.(!touched_count) <- did;
             incr touched_count
           in
           List.iteri
             (fun i token ->
               let bufs, offs = rest_arrs.(i) in
               let is_last = i = n_rest - 1 in
               if is_last && prefix_last then begin
                 let plen = String.length token in
                 List.iter
                   (fun tok ->
                     match postings_of idx tok with
                     | None -> ()
                     | Some cell -> begin
                       let buf = cell.p_buf in
                       let at = ref 0 in
                       while !at < cell.p_len do
                         let did = header_lo buf.(!at) in
                         let entry_len = header_hi buf.(!at) in
                         if entry_len > 1 then begin
                           if offs.(did) < 0 then begin
                             touch did;
                             bufs.(did) <- buf;
                             offs.(did) <- !at
                           end
                           else begin
                             (* merge column segments of
                                two prefix-matched tokens
                                for one doc into a fresh
                                entry buffer *)
                             let old_buf = bufs.(did) in
                             let old_off = offs.(did) in
                             let old_len =
                               header_hi old_buf.(old_off)
                             in
                             let merged =
                               Array.make
                                 (old_len + entry_len - 1)
                                 0
                             in
                             Array.blit old_buf old_off
                               merged 0 old_len;
                             Array.blit buf (!at + 1) merged
                               old_len (entry_len - 1);
                             merged.(0) <-
                               pack_header did
                                 (old_len + entry_len - 1);
                             bufs.(did) <- merged;
                             offs.(did) <- 0
                           end
                         end;
                         at := !at + entry_len
                       done
                     end)
                   (tokens_with_prefix idx token plen)
               end
               else begin
                 match postings_of idx token with
                 | None -> ()
                 | Some cell ->
                     let buf = cell.p_buf in
                     let at = ref 0 in
                     while !at < cell.p_len do
                       let header = buf.(!at) in
                       let did = header_lo header in
                       touch did;
                       if header_hi header > 1 then begin
                         bufs.(did) <- buf;
                         offs.(did) <- !at
                       end;
                       at := !at + header_hi header
                     done
               end)
             rest;
           let phrase_len = n_rest + 1 in
           (* hoisted per-doc recursion (phase 253):
              closures defined inside the doc loop
              allocated per candidate *)
           let rec rest_matches did col start j =
             j >= n_rest
             || (let bufs, offs = rest_arrs.(j) in
                 per_col_mem col (start + j + 1) bufs.(did)
                   offs.(did)
                 && rest_matches did col start (j + 1))
           and per_col_mem col pos buf base =
             let at = ref (base + 1) in
             let len = base + header_hi buf.(base) in
             let found = ref false in
             while (not !found) && !at < len do
               let seg_header = buf.(!at) in
               let c = header_lo seg_header in
               let n_pos = header_hi seg_header in
               if c = col then begin
                 let i = ref 0 in
                 while
                   (not !found) && !i < n_pos
                   && buf.(!at + 1 + !i) <= pos
                 do
                   if buf.(!at + 1 + !i) = pos then
                     found := true;
                   incr i
                 done
               end;
               at := !at + 1 + n_pos
             done;
             !found
           in
           let phrase_tf did occs buf base =
             let weighted = ref 0.0 in
             let kept_any = ref false in
             let at = ref (base + 1) in
             let len = base + header_hi buf.(base) in
             while !at < len do
               let seg_header = buf.(!at) in
               let col = header_lo seg_header in
               let n_pos = header_hi seg_header in
               if col_kept col then begin
                 let w = weight_of col in
                 for i = 0 to n_pos - 1 do
                   let start = buf.(!at + 1 + i) in
                   if (not initial) || start = 0 then begin
                     if rest_matches did col start 0 then begin
                       if need_occ then
                         occs :=
                           (col, start, phrase_len) :: !occs;
                       weighted := !weighted +. w;
                       kept_any := true
                     end
                   end
                 done
               end;
               at := !at + 1 + n_pos
             done;
             if !kept_any then !weighted else nan
           in
           let first_buf = first_cell.p_buf in
           let at = ref 0 in
           while !at < first_cell.p_len do
             let did = header_lo first_buf.(!at) in
             let rec all_present j =
               j >= n_rest
               || (snd rest_arrs.(j)).(did) >= 0
                  && all_present (j + 1)
             in
             if all_present 0 then begin
               let occs =
                 if need_occ then ref [] else dummy_occs
               in
               let weighted =
                 phrase_tf did occs first_buf !at
               in
               if weighted = weighted then begin
                 if Bytes.unsafe_get present did = '\000'
                 then begin
                   Bytes.unsafe_set present did '\001';
                   doc_ids.(!doc_count) <- did;
                   incr doc_count
                 end;
                 tf.(did) <- weighted;
                 if need_occ then
                   occ_arr.(did) <- List.rev !occs
               end
             end;
             at := !at + header_hi first_buf.(!at)
           done;
           (* clear and return the rest arrays *)
           for k = 0 to !touched_count - 1 do
             let did = touched.(k) in
             for j = 0 to n_rest - 1 do
               let bufs, offs = rest_arrs.(j) in
               bufs.(did) <- [||];
               offs.(did) <- -1
             done
           done;
           scratch.s_rests <-
             Array.to_list rest_arrs @ scratch.s_rests));
  let df = float_of_int !doc_count in
  let idf =
    max 1e-6
      (log
         ((float_of_int n_docs -. df +. 0.5) /. (df +. 0.5)))
  in
  { tf; present; doc_ids; doc_count = !doc_count; idf;
    occ = occ_arr; scratch = scratch_opt }


(* FTS5 NEAR distance: tokens between the end of
   the earliest-starting leaf occurrence and the
   start of the latest-starting one, all in one
   column.  Brute force over occurrence
   combinations (the same occurrence may serve
   repeated leaves, as in FTS5).  Returns the
   per-leaf weighted tf over occurrences that
   participate in at least one matching
   combination -- FTS5 bm25 counts only those for a
   NEAR leaf (its idf still uses the leaf's plain
   document frequency) -- or [None] when no
   combination matches. *)
let near_participating_tf occ_arrs weights did distance =
  let weight_of col =
    match List.nth_opt weights col with
    | Some w -> w
    | None -> 1.0
  in
  let per_leaf =
    List.map
      (fun occ ->
        if did < Array.length occ then occ.(did) else [])
      occ_arrs
  in
  if List.exists (fun occs -> occs = []) per_leaf then None
  else begin
    let participating =
      Array.init (List.length per_leaf) (fun _ -> Hashtbl.create 8)
    in
    let matched = ref false in
    let rec go col min_start min_len max_start chosen = function
      | [] ->
          if max_start - (min_start + min_len) <= distance then begin
            matched := true;
            List.iteri
              (fun i occ ->
                Hashtbl.replace participating.(i) occ ())
              (List.rev chosen)
          end
      | occs :: rest ->
          List.iter
            (fun ((c, start, len) as occ) ->
              if col < 0 || c = col then begin
                let col = if col < 0 then c else col in
                let min_start, min_len =
                  if start < min_start then (start, len)
                  else if start = min_start then
                    (min_start, max min_len len)
                  else (min_start, min_len)
                in
                go col min_start min_len (max max_start start)
                  (occ :: chosen) rest
              end)
            occs
    in
    go (-1) max_int 0 min_int [] per_leaf;
    if not !matched then None
    else
      Some
        ( Array.to_list
            (Array.map
               (fun set ->
                 Hashtbl.fold
                   (fun (col, _, _) () acc -> acc +. weight_of col)
                   set 0.0)
               participating),
          Array.to_list
            (Array.map
               (fun set ->
                 Hashtbl.fold (fun occ () acc -> occ :: acc) set [])
               participating) )
  end

(* bm25 hits: (sqlite-signed score, row, marks)
   ascending score, ties in source row order.
   Structural scoring: a leaf contributes only
   when the subexpression holding it matches.
   Marks (phase 205) are the (leaf id, occurrence)
   pairs of leaves under matching subexpressions
   -- the snippet/highlight mark set. *)
let evaluate_index_gen need_marks idx table_columns query limit weights =
  if
    List.exists
      (fun w -> classify_float w = FP_nan || classify_float w = FP_infinite)
      weights
  then other "bad fts weight: not finite"
  else
    match parse_query idx.tokenizer query with
    | Error _ as e -> e
    | Ok parsed -> (
        (* column filter names: case-insensitive; a
           table column that is not indexed matches
           nothing (FTS5 UNINDEXED shape), a name that
           is not a table column is an error *)
        let lower = String.lowercase_ascii in
        let rec validate = function
          | Leaf _ | Near _ -> Ok ()
          | And parts | Or parts ->
              List.fold_left
                (fun acc part ->
                  match acc with
                  | Error _ -> acc
                  | Ok () -> validate part)
                (Ok ()) parts
          | Not (lhs, rhs) -> (
              match validate lhs with
              | Error _ as e -> e
              | Ok () -> validate rhs)
          | Filtered (_, names, sub) -> (
              match
                List.find_opt
                  (fun name ->
                    not
                      (List.exists
                         (fun column ->
                           lower column = lower name)
                         table_columns))
                  names
              with
              | Some name -> other ("no such column: " ^ name)
              | None -> validate sub)
        in
        match validate parsed with
        | Error _ as e -> e
        | Ok () ->
        let n_docs = idx.n_docs in
        if n_docs = 0 then Ok []
        else begin
          let avg_len =
            let avg =
              float_of_int idx.total_len /. float_of_int n_docs
            in
            if avg <= 0.0 then 1.0 else avg
          in
          (* number the leaves; collect positive ones
             (not under the right side of NOT) for the
             candidate union *)
          let leaves = ref [] in
          let positive = ref [] in
          let cols_of names =
            List.filter_map
              (fun name ->
                let rec find i = function
                  | [] -> None
                  | column :: rest ->
                      if lower column = lower name then Some i
                      else find (i + 1) rest
                in
                find 0 idx.columns)
              names
            |> List.sort_uniq compare
          in
          let rec annotate under_not filter = function
            | Leaf (leaf, initial) ->
                let id = List.length !leaves in
                leaves := (leaf, filter, initial) :: !leaves;
                if not under_not then positive := id :: !positive;
                `Leaf id
            | And parts ->
                `And (List.map (annotate under_not filter) parts)
            | Or parts ->
                `Or (List.map (annotate under_not filter) parts)
            | Not (lhs, rhs) ->
                `Not
                  ( annotate under_not filter lhs,
                    annotate true filter rhs )
            | Near (near_leaves, distance) ->
                let ids =
                  List.map
                    (fun leaf ->
                      let id = List.length !leaves in
                      leaves := (leaf, filter, false) :: !leaves;
                      if not under_not then
                        positive := id :: !positive;
                      id)
                    near_leaves
                in
                `Near (ids, distance)
            | Filtered (exclude, names, sub) ->
                (* phase 213: [-title: alpha] /
                   [-{title body}: alpha] exclude the
                   named columns; the leaf then lives
                   in every other indexed column *)
                let named = cols_of names in
                let cols =
                  if exclude then
                    List.filter
                      (fun col -> not (List.mem col named))
                      (List.init (List.length idx.columns)
                         (fun i -> i))
                  else named
                in
                let filter =
                  match filter with
                  | None -> Some cols
                  | Some current ->
                      Some
                        (List.filter
                           (fun col -> List.mem col cols)
                           current)
                in
                annotate under_not filter sub
          in
          let annotated = annotate false None parsed in
          if limit <= 0 then Ok []
          else begin
          (* occurrence lists only when marks or a
             NEAR node need them; plain search
             scores from tf arrays alone *)
          let rec has_near = function
            | `Leaf _ -> false
            | `Near _ -> true
            | `And parts | `Or parts ->
                List.exists has_near parts
            | `Not (lhs, rhs) -> has_near lhs || has_near rhs
          in
          let need_occ = need_marks || has_near annotated in
          (* Phase 253: scratch pooling.  Evaluation
             normally runs under the manager mutex;
             a re-entrant evaluation (scratch already
             lent) falls back to fresh buffers. *)
          let pooled = not idx.scratch_busy in
          if pooled then idx.scratch_busy <- true;
          let infos =
            Array.of_list
              (List.rev_map
                 (leaf_info idx ~pooled n_docs weights need_occ)
                 !leaves)
          in
          let cand_seen, cand_ids =
            if pooled then begin
              if Bytes.length idx.cand_seen < idx.next_did then begin
                idx.cand_seen <- Bytes.make idx.next_did '\000';
                idx.cand_ids <- Array.make idx.next_did 0
              end;
              (idx.cand_seen, idx.cand_ids)
            end
            else
              ( Bytes.make idx.next_did '\000',
                Array.make idx.next_did 0 )
          in
          let cand_count = ref 0 in
          List.iter
            (fun id ->
              let info = infos.(id) in
              for k = 0 to info.doc_count - 1 do
                let did = info.doc_ids.(k) in
                if Bytes.unsafe_get cand_seen did = '\000' then begin
                  Bytes.unsafe_set cand_seen did '\001';
                  cand_ids.(!cand_count) <- did;
                  incr cand_count
                end
              done)
            !positive;
          let n_cand = !cand_count in
          (* Marks accumulate only on the
             snippet/highlight path ([need_marks]);
             plain search never touches this ref's
             contents.  Segment order is the old
             [marks @ part_marks] order. *)
          let marks_acc = ref [] in
          (* (positive score contribution) or [nan]
             for no match; contribution and marks
             are meaningful only when the
             subexpression matches.  And/Or fold in
             part order (same float sum order as
             before) and And short-circuits on the
             first non-matching part, whose
             contribution and marks were discarded
             anyway -- marks pushed by earlier parts
             of a failed And are dropped by the
             caller resetting [marks_acc] per
             candidate and only reading it on a
             match; a failed subexpression inside
             an Or must not leak its marks, so Or
             snapshots and restores the accumulator
             around each part. *)
          let rec eval did doc_len = function
            | `Leaf id ->
                let info = infos.(id) in
                if Bytes.unsafe_get info.present did = '\000'
                then nan
                else begin
                  if need_marks then
                    marks_acc :=
                      !marks_acc
                      @ List.map
                          (fun o -> (id, o))
                          info.occ.(did);
                  let f = info.tf.(did) in
                  info.idf *. f *. 2.2
                  /. (f
                      +. 1.2
                         *. (0.25
                             +. 0.75 *. float_of_int doc_len
                                /. avg_len))
                end
            | `And parts ->
                let rec go acc = function
                  | [] -> acc
                  | part :: rest ->
                      let contrib = eval did doc_len part in
                      if contrib <> contrib then nan
                      else go (acc +. contrib) rest
                in
                go 0.0 parts
            | `Or parts ->
                let rec go matched acc = function
                  | [] -> if matched then acc else nan
                  | part :: rest ->
                      let saved_marks = !marks_acc in
                      let contrib = eval did doc_len part in
                      if contrib <> contrib then begin
                        marks_acc := saved_marks;
                        go matched acc rest
                      end
                      else go true (acc +. contrib) rest
                in
                go false 0.0 parts
            | `Not (lhs, rhs) ->
                let saved_marks = !marks_acc in
                let lhs_score = eval did doc_len lhs in
                if lhs_score <> lhs_score then begin
                  marks_acc := saved_marks;
                  nan
                end
                else begin
                  let after_lhs = !marks_acc in
                  let rhs_score = eval did doc_len rhs in
                  if rhs_score <> rhs_score then begin
                    marks_acc := after_lhs;
                    lhs_score
                  end
                  else begin
                    marks_acc := saved_marks;
                    nan
                  end
                end
            | `Near (ids, distance) -> (
                match
                  near_participating_tf
                    (List.map (fun id -> infos.(id).occ) ids)
                    weights did distance
                with
                | None -> nan
                | Some (tfs, participating) ->
                    if need_marks then
                      marks_acc :=
                        !marks_acc
                        @ List.concat
                            (List.map2
                               (fun id occ ->
                                 List.map (fun o -> (id, o)) occ)
                               ids participating);
                    List.fold_left2
                      (fun acc id f ->
                        acc
                        +. infos.(id).idf *. f *. 2.2
                           /. (f
                               +. 1.2
                                  *. (0.25
                                      +. 0.75
                                         *. float_of_int doc_len
                                         /. avg_len)))
                      0.0 ids tfs)
          in
          (* Phase 250 top-k: when [limit] is below
             the candidate count, keep a bounded
             max-heap of the best [limit] hits
             (worst at the root) instead of
             materializing and sorting every hit.
             Ordering is (score, source ord)
             ascending, ties exactly as the full
             sort.  Phase 253: the heap is parallel
             arrays, not tuples, and the candidate
             loop is inlined -- no per-candidate
             closure call, option or tuple. *)
          let compare_hit (a, ord_a, _, _, _) (b, ord_b, _, _, _) =
            match compare a b with
            | 0 -> compare ord_a ord_b
            | order -> order
          in
          let use_heap = limit < n_cand in
          let heap_score =
            if use_heap then Array.make limit 0.0 else [||]
          in
          let heap_ord =
            if use_heap then Array.make limit 0 else [||]
          in
          let heap_row =
            if use_heap then Array.make limit [] else [||]
          in
          let heap_did =
            if use_heap then Array.make limit 0 else [||]
          in
          let heap_marks =
            if use_heap then Array.make limit [] else [||]
          in
          let heap_size = ref 0 in
          let heap_swap i j =
            let s = heap_score.(i) in
            heap_score.(i) <- heap_score.(j);
            heap_score.(j) <- s;
            let o = heap_ord.(i) in
            heap_ord.(i) <- heap_ord.(j);
            heap_ord.(j) <- o;
            let r = heap_row.(i) in
            heap_row.(i) <- heap_row.(j);
            heap_row.(j) <- r;
            let d = heap_did.(i) in
            heap_did.(i) <- heap_did.(j);
            heap_did.(j) <- d;
            let m = heap_marks.(i) in
            heap_marks.(i) <- heap_marks.(j);
            heap_marks.(j) <- m
          in
          let heap_worse i j =
            heap_score.(i) > heap_score.(j)
            || (heap_score.(i) = heap_score.(j)
                && heap_ord.(i) > heap_ord.(j))
          in
          let rec sift_up i =
            if i > 0 then begin
              let parent = (i - 1) / 2 in
              if heap_worse i parent then begin
                heap_swap i parent;
                sift_up parent
              end
            end
          in
          let rec sift_down i =
            let left = (2 * i) + 1 in
            let right = left + 1 in
            let worst = ref i in
            if left < !heap_size && heap_worse left !worst
            then worst := left;
            if right < !heap_size && heap_worse right !worst
            then worst := right;
            if !worst <> i then begin
              heap_swap i !worst;
              sift_down !worst
            end
          in
          let hits_list = ref [] in
          let release_all () =
            if pooled then begin
              for k = 0 to n_cand - 1 do
                Bytes.unsafe_set cand_seen cand_ids.(k) '\000'
              done;
              idx.scratch_busy <- false
            end;
            Array.iter (release_scratch idx) infos
          in
          let hits =
            Fun.protect ~finally:release_all (fun () ->
                for k = 0 to n_cand - 1 do
                  let did = cand_ids.(k) in
                  match idx.docs_by_id.(did) with
                  | None -> ()
                  | Some doc ->
                      (* the single-leaf shape (the
                         common search) scores inline
                         without the generic eval *)
                      let contrib =
                        match annotated with
                        | `Leaf id ->
                            let info = infos.(id) in
                            if
                              Bytes.unsafe_get info.present did
                              = '\000'
                            then nan
                            else begin
                              if need_marks then
                                marks_acc :=
                                  List.map
                                    (fun o -> (id, o))
                                    info.occ.(did);
                              let tf = info.tf.(did) in
                              info.idf *. tf *. 2.2
                              /. (tf
                                  +. 1.2
                                     *. (0.25
                                         +. 0.75
                                            *. float_of_int
                                                 doc.len
                                            /. avg_len))
                            end
                        | _ ->
                            marks_acc := [];
                            eval did doc.len annotated
                      in
                      if contrib = contrib then begin
                        let score = -.contrib in
                        let marks =
                          if need_marks then !marks_acc else []
                        in
                        if use_heap then begin
                          if !heap_size < limit then begin
                            heap_score.(!heap_size) <- score;
                            heap_ord.(!heap_size) <- doc.ord;
                            heap_did.(!heap_size) <- did;
                            heap_row.(!heap_size) <- doc.row;
                            heap_marks.(!heap_size) <- marks;
                            incr heap_size;
                            sift_up (!heap_size - 1)
                          end
                          else if
                            score < heap_score.(0)
                            || (score = heap_score.(0)
                                && doc.ord < heap_ord.(0))
                          then begin
                            heap_score.(0) <- score;
                            heap_ord.(0) <- doc.ord;
                            heap_did.(0) <- did;
                            heap_row.(0) <- doc.row;
                            heap_marks.(0) <- marks;
                            sift_down 0
                          end
                        end
                        else
                          hits_list :=
                            (score, doc.ord, did, doc.row,
                             marks)
                            :: !hits_list
                      end
                done;
                if use_heap then
                  List.init !heap_size (fun i ->
                      ( heap_score.(i), heap_ord.(i),
                        heap_did.(i), heap_row.(i),
                        heap_marks.(i) ))
                  |> List.sort compare_hit
                else begin
                  let hits = List.sort compare_hit !hits_list in
                  let rec take n acc = function
                    | [] -> List.rev acc
                    | _ when n <= 0 -> List.rev acc
                    | x :: rest -> take (n - 1) (x :: acc) rest
                  in
                  take limit [] hits
                end)
          in
          (* Phase 255: hits carry (ord, did) so the
             caller can fetch lazy doc rows by ordinal
             for exactly the winners. *)
          Ok hits
          end
        end)
let evaluate_index idx table_columns query limit weights =
  evaluate_index_gen true idx table_columns query limit weights

(* Phase 255: fill lazy winner rows by ordinal
   (skip-scanned in Duck_db) and cache them on
   their docs, so repeat queries over the same
   winners fetch nothing.  A missing ordinal means
   the index and table disagree past the sync
   stamp -- an explicit error, never a placeholder
   row served as a hit. *)
let fill_hit_rows db idx hits =
  if not idx.rows_lazy then
    Ok
      (List.map
         (fun (score, _ord, _did, row, marks) ->
           (score, row, marks))
         hits)
  else
    let wanted =
      List.filter_map
        (fun (_score, ord, _did, row, _marks) ->
          if row = [] then Some ord else None)
        hits
    in
    if wanted = [] then
      Ok
        (List.map
           (fun (score, _ord, _did, row, marks) ->
             (score, row, marks))
           hits)
    else
      match
        D.rows_at_ordinals_classified db idx.table wanted
      with
      | Error _ as e -> e
      | Ok fetched ->
          let by_ord = Hashtbl.create 64 in
          List.iter
            (fun (ord, row) -> Hashtbl.replace by_ord ord row)
            fetched;
          let missing = ref false in
          let filled =
            List.map
              (fun (score, ord, did, row, marks) ->
                if row <> [] then (score, row, marks)
                else
                  match Hashtbl.find_opt by_ord ord with
                  | Some fetched_row ->
                      (match
                         if did < Array.length idx.docs_by_id
                         then idx.docs_by_id.(did)
                         else None
                       with
                       | Some doc -> doc.row <- fetched_row
                       | None -> ());
                      (score, fetched_row, marks)
                  | None ->
                      missing := true;
                      (score, row, marks))
              hits
          in
          if !missing then
            other
              "fts index ordinal out of range for source table"
          else Ok filled

(* ---- phase 271 packed mmap sidecar search ----

   Caller holds [mgr.mutex] (the [search_weighted]
   / demote paths).  See [packed_index] above for
   the residency contract; every function here
   returns [None] on any doubt and the caller
   falls back to the ordinary ensure/decode path,
   so packed serving can never diverge from the
   decoded semantics it mirrors (single-leaf
   [leaf_info] tf accumulation order, bm25
   formula, (score, ord) ordering, ordinal row
   fetch and its error). *)

external lane64_ba : packed_map -> int -> int -> int64
  = "ocaml_duck_lane64_ba"

external lane64_ba_drop :
  packed_map -> int -> int -> int64
  = "ocaml_duck_lane64_ba_drop"

external madvise_dontneed_ba :
  packed_map -> int -> int -> bool
  = "ocaml_duck_madvise_dontneed_ba"

(* Phase 304: run [f] with a SIGBUS guard armed
   for exactly this mapping (see the C stub): a
   sidecar truncated/shrunk under the live mapping
   mid-access zero-page-shadows the faulting page
   instead of killing the process; the caller
   re-proves the sidecar stat afterwards and
   discards the packed form / result on any
   change, falling back to the heap decode/rebuild
   path.  [None] only when the guard is
   unavailable (host SIGBUS disposition not
   default, or non-POSIX), in which case [f]
   never ran and packed serving disables itself. *)
external mmap_guard :
  packed_map -> (unit -> 'a) -> 'a option
  = "ocaml_duck_mmap_guard"

let packed_enabled () =
  not (D.env_is_off "OPENCODE_DUCK_FTS_PACKED")

let packed_stat_of path =
  match Unix.stat path with
  | st ->
      Some
        ( st.Unix.st_ino, st.Unix.st_size, st.Unix.st_mtime,
          st.Unix.st_ctime )
  | exception Unix.Unix_error _ -> None

(* Create the packed form for [name] from the
   sidecar file.  [expect] carries the definition
   and trust stat the caller will require, so a
   sidecar that cannot serve aborts after the
   meta parse, before the checksum and the
   docs/token scans fault the whole mapping. *)
let packed_create mgr name expect =
  if
    (not (packed_enabled ()))
    || D.windows_path_error ~headroom:7 mgr.db_path <> None
  then None
  else
    let path = sidecar_path mgr.db_path in
    match packed_stat_of path with
    | None -> None
    | Some ((_, size, _, _) as sidecar_stat)
      when size > String.length sidecar_magic + 33
           && size <= max_sidecar_bytes -> (
        try
          let fd = D.open_read_regular path in
          let map =
            Fun.protect
              ~finally:(fun () -> Unix.close fd)
              (fun () ->
                Bigarray.array1_of_genarray
                  (Unix.map_file fd Bigarray.char
                     Bigarray.c_layout false [| size |]))
          in
          let create_body () =
          let byte i =
            Char.code (Bigarray.Array1.unsafe_get map i)
          in
          let header_len =
            String.length sidecar_magic + 32 + 1
          in
          let magic_ok =
            let rec go i =
              i >= String.length sidecar_magic
              || (byte i = Char.code sidecar_magic.[i]
                  && go (i + 1))
            in
            go 0
          in
          if not magic_ok then None
          else begin
            let pos = ref header_len in
            let varint_upto end_ () =
              if !pos >= end_ then raise Sidecar_bad;
              let b = byte !pos in
              if b < 128 then begin
                incr pos;
                b
              end
              else begin
                let rec go shift acc =
                  if shift >= 63 || !pos >= end_ then
                    raise Sidecar_bad;
                  let b = byte !pos in
                  incr pos;
                  let acc = acc lor ((b land 127) lsl shift) in
                  if acc < 0 then raise Sidecar_bad;
                  if b land 128 = 0 then acc
                  else go (shift + 7) acc
                in
                go 0 0
              end
            in
            let varint = varint_upto size in
            let str_upto end_ () =
              let n = varint_upto end_ () in
              if n < 0 || !pos + n > end_ then
                raise Sidecar_bad;
              let s =
                String.init n (fun i ->
                    Bigarray.Array1.unsafe_get map (!pos + i))
              in
              pos := !pos + n;
              s
            in
            (* index directory: name -> blob slice *)
            let n_indexes = varint () in
            if n_indexes > 1024 then raise Sidecar_bad;
            let blob = ref None in
            for _ = 1 to n_indexes do
              let iname = str_upto size () in
              let blob_len = varint () in
              if blob_len < 0 || !pos + blob_len > size then
                raise Sidecar_bad;
              if iname = name then
                blob := Some (!pos, blob_len);
              pos := !pos + blob_len
            done;
            if !pos <> size then raise Sidecar_bad;
            match !blob with
            | None -> None
            | Some (blob_off, blob_len) -> begin
                let blob_end = blob_off + blob_len in
                pos := blob_off;
                let bvarint = varint_upto blob_end in
                let bstr = str_upto blob_end in
                let table = bstr () in
                let n_cols = bvarint () in
                if n_cols > 64 then raise Sidecar_bad;
                let columns =
                  List.init n_cols (fun _ -> bstr ())
                in
                let tokenizer_s = bstr () in
                let _fingerprint = bstr () in
                let trust_stat =
                  if !pos >= blob_end then raise Sidecar_bad;
                  match byte !pos with
                  | 0 ->
                      incr pos;
                      None
                  | 1 ->
                      incr pos;
                      let ino = bvarint () in
                      let sz = bvarint () in
                      if !pos + 16 > blob_end then
                        raise Sidecar_bad;
                      let f64 () =
                        let bits = ref 0L in
                        for i = 0 to 7 do
                          bits :=
                            Int64.logor !bits
                              (Int64.shift_left
                                 (Int64.of_int (byte (!pos + i)))
                                 (8 * i))
                        done;
                        pos := !pos + 8;
                        Int64.float_of_bits !bits
                      in
                      let mtime = f64 () in
                      let ctime = f64 () in
                      Some (ino, sz, mtime, ctime)
                  | _ -> raise Sidecar_bad
                in
                let tokenizer =
                  match tokenizer_of_string tokenizer_s with
                  | Ok tokenizer -> tokenizer
                  | Error _ -> raise Sidecar_bad
                in
                let expect_ok =
                  match expect with
                  | None -> trust_stat <> None
                  | Some (etable, ecolumns, etokenizer, etrust) ->
                      table = etable && columns = ecolumns
                      && tokenizer = etokenizer
                      && trust_stat = etrust
                      && trust_stat <> None
                in
                if not expect_ok then None
                else begin
                  (* checksum over the mapping; the
                     pre-255 MD5 field form falls back
                     to the heap decode path *)
                  let digest =
                    String.init 32 (fun i ->
                        Bigarray.Array1.unsafe_get map
                          (String.length sidecar_magic + i))
                  in
                  let lane =
                    lane64_ba_drop map header_len (size - header_len)
                  in
                  let checksum =
                    Printf.sprintf "%016Lx%016Lx" lane
                      (Int64.logxor lane 0x9e3779b97f4a7c15L)
                  in
                  if checksum <> digest then None
                  else begin
                    let bounded n =
                      if n < 0 || n > blob_len then
                        raise Sidecar_bad;
                      n
                    in
                    let n_slots = bounded (bvarint ()) in
                    let doc_len =
                      Bytes.make (4 * max 1 n_slots) '\000'
                    in
                    let doc_ord =
                      Bytes.make (4 * max 1 n_slots) '\000'
                    in
                    let ord_seen =
                      Bytes.make (max 1 n_slots) '\000'
                    in
                    let n_docs = ref 0 in
                    let total_len = ref 0 in
                    for did = 0 to n_slots - 1 do
                      if !pos >= blob_end then
                        raise Sidecar_bad;
                      match byte !pos with
                      | 0 ->
                          incr pos;
                          Bytes.set_int32_le doc_len (4 * did)
                            (-1l)
                      | 1 -> begin
                          incr pos;
                          if !pos >= blob_end then
                            raise Sidecar_bad;
                          (match byte !pos with
                           | 0 ->
                               incr pos;
                               let _key = bstr () in
                               ()
                           | 1 ->
                               incr pos;
                               if !pos + 16 > blob_end then
                                 raise Sidecar_bad;
                               pos := !pos + 16;
                               let _occ = bvarint () in
                               ()
                           | _ -> raise Sidecar_bad);
                          let len = bounded (bvarint ()) in
                          let ord = bounded (bvarint ()) in
                          if ord >= n_slots then
                            raise Sidecar_bad;
                          if Bytes.get ord_seen ord <> '\000'
                          then raise Sidecar_bad;
                          Bytes.set ord_seen ord '\001';
                          Bytes.set_int32_le doc_len (4 * did)
                            (Int32.of_int len);
                          Bytes.set_int32_le doc_ord (4 * did)
                            (Int32.of_int ord);
                          incr n_docs;
                          total_len := !total_len + len
                        end
                      | _ -> raise Sidecar_bad
                    done;
                    (* drop docs-section pages faulted
                       by the scan; the token scan
                       drops behind its cursor below,
                       so creation residency stays
                       bounded instead of stacking the
                       whole sidecar on the index
                       being demoted *)
                    ignore
                      (madvise_dontneed_ba map blob_off
                         (!pos - blob_off));
                    let n_tokens = bounded (bvarint ()) in
                    let tok_off = Array.make n_tokens 0 in
                    let tok_len = Array.make n_tokens 0 in
                    let ent_off = Array.make n_tokens 0 in
                    let ent_len = Array.make n_tokens 0 in
                    let slice_cmp off1 len1 off2 len2 =
                      let rec go i =
                        if i >= len1 && i >= len2 then 0
                        else if i >= len1 then -1
                        else if i >= len2 then 1
                        else begin
                          let a = byte (off1 + i) in
                          let b = byte (off2 + i) in
                          if a <> b then compare a b
                          else go (i + 1)
                        end
                      in
                      go 0
                    in
                    for i = 0 to n_tokens - 1 do
                      let len = bvarint () in
                      if len < 0 || !pos + len > blob_end then
                        raise Sidecar_bad;
                      tok_off.(i) <- !pos;
                      tok_len.(i) <- len;
                      pos := !pos + len;
                      let elen = bvarint () in
                      if elen < 0 || !pos + elen > blob_end
                      then raise Sidecar_bad;
                      ent_off.(i) <- !pos;
                      ent_len.(i) <- elen;
                      pos := !pos + elen;
                      if
                        i > 0
                        && slice_cmp tok_off.(i) tok_len.(i)
                             tok_off.(i - 1) tok_len.(i - 1)
                           <= 0
                      then raise Sidecar_bad;
                      if i > 0 && i mod 4096 = 0 then
                        ignore
                          (madvise_dontneed_ba map blob_off
                             (tok_off.(i) - blob_off))
                    done;
                    if !pos <> blob_end then
                      raise Sidecar_bad;
                    let scratch_n = max 1 n_slots in
                    let pk =
                      { pk_name = name; pk_table = table;
                        pk_columns = columns;
                        pk_tokenizer = tokenizer;
                        pk_map = map; pk_map_len = size;
                        pk_blob_off = blob_off;
                        pk_blob_len = blob_len;
                        pk_trust_stat = trust_stat;
                        pk_sidecar_stat = sidecar_stat;
                        pk_n_slots = n_slots;
                        pk_n_docs = !n_docs;
                        pk_total_len = !total_len;
                        pk_doc_len = doc_len;
                        pk_doc_ord = doc_ord;
                        pk_tok_off = tok_off;
                        pk_tok_len = tok_len;
                        pk_ent_off = ent_off;
                        pk_ent_len = ent_len;
                        pk_tf = Array.make scratch_n 0.0;
                        pk_present =
                          Bytes.make scratch_n '\000';
                        pk_doc_ids = Array.make scratch_n 0;
                        pk_stamp = Array.make scratch_n 0;
                        pk_epoch = 0;
                        pk_rest_off =
                          Array.make scratch_n (-1);
                        pk_hot = [] }
                    in
                    (* the checksum + scans faulted the
                       whole file; drop the clean pages
                       so residency is on-demand again *)
                    ignore
                      (madvise_dontneed_ba map 0 size);
                    (* phase 304: a sidecar swapped or
                       shrunk during the scan must not
                       be adopted even if every touched
                       page happened to stay resident *)
                    if
                      packed_stat_of path
                      = Some sidecar_stat
                    then Some pk
                    else None
                  end
                end
              end
          end
          in
          (match mmap_guard map create_body with
           | Some result -> result
           | None -> None)
        with _ -> None)
    | _ -> None

let packed_doc_len pk did =
  Int32.to_int (Bytes.get_int32_le pk.pk_doc_len (4 * did))

let packed_doc_ord pk did =
  Int32.to_int (Bytes.get_int32_le pk.pk_doc_ord (4 * did))

(* Directory lookup: index of [token] or the
   lower-bound insertion point. *)
let packed_token_index pk token =
  let byte i =
    Char.code (Bigarray.Array1.unsafe_get pk.pk_map i)
  in
  let cmp_slice_token off len =
    let tlen = String.length token in
    let rec go i =
      if i >= len && i >= tlen then 0
      else if i >= len then -1
      else if i >= tlen then 1
      else begin
        let a = byte (off + i) in
        let b = Char.code token.[i] in
        if a <> b then compare a b else go (i + 1)
      end
    in
    go 0
  in
  let lo = ref 0 in
  let hi = ref (Array.length pk.pk_tok_off) in
  while !lo < !hi do
    let mid = (!lo + !hi) / 2 in
    if
      cmp_slice_token pk.pk_tok_off.(mid) pk.pk_tok_len.(mid)
      < 0
    then lo := mid + 1
    else hi := mid
  done;
  let i = !lo in
  if
    i < Array.length pk.pk_tok_off
    && cmp_slice_token pk.pk_tok_off.(i) pk.pk_tok_len.(i)
       = 0
  then Some i
  else None

let packed_prefix_range pk prefix =
  let byte i =
    Char.code (Bigarray.Array1.unsafe_get pk.pk_map i)
  in
  let plen = String.length prefix in
  let cmp_slice_prefix off len =
    let rec go i =
      if i >= len && i >= plen then 0
      else if i >= len then -1
      else if i >= plen then 1
      else begin
        let a = byte (off + i) in
        let b = Char.code prefix.[i] in
        if a <> b then compare a b else go (i + 1)
      end
    in
    go 0
  in
  let lo = ref 0 in
  let hi = ref (Array.length pk.pk_tok_off) in
  while !lo < !hi do
    let mid = (!lo + !hi) / 2 in
    if
      cmp_slice_prefix pk.pk_tok_off.(mid)
        pk.pk_tok_len.(mid)
      < 0
    then lo := mid + 1
    else hi := mid
  done;
  let first = !lo in
  let has_prefix i =
    pk.pk_tok_len.(i) >= plen
    &&
    let rec go j =
      j >= plen
      || (byte (pk.pk_tok_off.(i) + j)
          = Char.code prefix.[j]
          && go (j + 1))
    in
    go 0
  in
  let last = ref first in
  while
    !last < Array.length pk.pk_tok_off && has_prefix !last
  do
    incr last
  done;
  (first, !last)

(* Packed single-leaf evaluation.  Fills
   [pk_tf]/[pk_present]/[pk_doc_ids] and returns
   the present-doc count (df, orphan dids
   included, as [leaf_info]); the caller clears
   the scratch by touched did.  Raises
   [Sidecar_bad] on malformed packed bytes. *)
let packed_eval_leaf pk leaf initial weights =
  let map = pk.pk_map in
  let byte i = Char.code (Bigarray.Array1.unsafe_get map i) in
  let weights_arr = Array.of_list weights in
  let weight_of col =
    if col >= 0 && col < Array.length weights_arr then
      weights_arr.(col)
    else 1.0
  in
  let ncols = max 1 (List.length pk.pk_columns) in
  let doc_count = ref 0 in
  let note_present did =
    if Bytes.unsafe_get pk.pk_present did = '\000' then begin
      Bytes.unsafe_set pk.pk_present did '\001';
      pk.pk_doc_ids.(!doc_count) <- did;
      incr doc_count
    end
  in
  (* entry-stream cursor shared by the decoders *)
  let pos = ref 0 in
  let ent_end = ref 0 in
  let varint () =
    if !pos >= !ent_end then raise Sidecar_bad;
    let b = byte !pos in
    if b < 128 then begin
      incr pos;
      b
    end
    else begin
      let rec go shift acc =
        if shift >= 63 || !pos >= !ent_end then
          raise Sidecar_bad;
        let b = byte !pos in
        incr pos;
        let acc = acc lor ((b land 127) lsl shift) in
        if acc < 0 then raise Sidecar_bad;
        if b land 128 = 0 then acc else go (shift + 7) acc
      in
      go 0 0
    end
  in
  let begin_entries ti =
    pos := pk.pk_ent_off.(ti);
    ent_end := !pos + pk.pk_ent_len.(ti);
    pk.pk_epoch <- pk.pk_epoch + 1;
    let n_entries = varint () in
    if n_entries < 0 || n_entries > pk.pk_blob_len then
      raise Sidecar_bad;
    n_entries
  in
  let entry_head () =
    let did = varint () in
    if did >= pk.pk_n_slots then raise Sidecar_bad;
    if pk.pk_stamp.(did) = pk.pk_epoch then
      raise Sidecar_bad;
    pk.pk_stamp.(did) <- pk.pk_epoch;
    let n_per_col = varint () in
    if n_per_col > 64 then raise Sidecar_bad;
    (did, n_per_col)
  in
  (* decode one entry's segments as weighted tf,
     [nan] when no kept occurrence; accumulation
     order is [entry_tf]'s exactly *)
  let entry_tf n_per_col =
    let weighted = ref 0.0 in
    let kept_any = ref false in
    for _ = 1 to n_per_col do
      let col = varint () in
      if col >= ncols then raise Sidecar_bad;
      let n_pos = varint () in
      if n_pos > !ent_end - !pos then raise Sidecar_bad;
      let w = weight_of col in
      let prev = ref 0 in
      for i = 0 to n_pos - 1 do
        let delta = varint () in
        let p =
          if i = 0 then delta
          else begin
            if delta < 1 then raise Sidecar_bad;
            !prev + delta
          end
        in
        prev := p;
        if (not initial) || p = 0 then begin
          weighted := !weighted +. w;
          kept_any := true
        end
      done
    done;
    if !kept_any then !weighted else nan
  in
  let add_token_tf ti accumulate =
    let n_entries = begin_entries ti in
    for _ = 1 to n_entries do
      let did, n_per_col = entry_head () in
      let weighted = entry_tf n_per_col in
      if weighted = weighted then begin
        note_present did;
        if accumulate then
          pk.pk_tf.(did) <- pk.pk_tf.(did) +. weighted
        else pk.pk_tf.(did) <- weighted
      end
    done;
    if !pos <> !ent_end then raise Sidecar_bad
  in
  (match leaf with
   | Term token -> (
       match packed_token_index pk token with
       | None -> ()
       | Some ti -> add_token_tf ti false)
   | Prefix prefix ->
       let first, last = packed_prefix_range pk prefix in
       for ti = first to last - 1 do
         add_token_tf ti true
       done
   | Phrase ([ only ], true) ->
       let first, last = packed_prefix_range pk only in
       for ti = first to last - 1 do
         add_token_tf ti true
       done
   | Phrase ([], _) -> ()
   | Phrase (_ :: _, true) ->
       (* prefix-last phrase: caller falls back *)
       raise Sidecar_bad
   | Phrase (first :: rest, false) -> begin
       match packed_token_index pk first with
       | None -> ()
       | Some first_ti ->
           let n_rest = List.length rest in
           (* per rest token: did -> offset (int32
              units) into a positions buffer holding
              [col; n_pos; pos...] segments, or -1.
              The first rest token reuses the
              retained [pk_rest_off]; further rest
              tokens allocate transient offset
              arrays (cleared by touched did). *)
           let rest_data =
             List.mapi
               (fun j token ->
                 let offs =
                   if j = 0 then pk.pk_rest_off
                   else Array.make (max 1 pk.pk_n_slots) (-1)
                 in
                 let buf = ref (Bytes.make 4096 '\000') in
                 let buf_len = ref 0 in
                 let touched = ref [] in
                 (match packed_token_index pk token with
                  | None -> ()
                  | Some ti ->
                      let n_entries = begin_entries ti in
                      for _ = 1 to n_entries do
                        let did, n_per_col = entry_head () in
                        let entry_at = !buf_len in
                        let push v =
                          if
                            (!buf_len + 1) * 4
                            > Bytes.length !buf
                          then begin
                            let grown =
                              Bytes.make
                                (2 * Bytes.length !buf)
                                '\000'
                            in
                            Bytes.blit !buf 0 grown 0
                              (!buf_len * 4);
                            buf := grown
                          end;
                          Bytes.set_int32_le !buf
                            (!buf_len * 4) (Int32.of_int v);
                          incr buf_len
                        in
                        push n_per_col;
                        for _ = 1 to n_per_col do
                          let col = varint () in
                          if col >= ncols then
                            raise Sidecar_bad;
                          let n_pos = varint () in
                          if n_pos > !ent_end - !pos then
                            raise Sidecar_bad;
                          push col;
                          push n_pos;
                          let prev = ref 0 in
                          for i = 0 to n_pos - 1 do
                            let delta = varint () in
                            let p =
                              if i = 0 then delta
                              else begin
                                if delta < 1 then
                                  raise Sidecar_bad;
                                !prev + delta
                              end
                            in
                            (* phase 305: positions ride
                               int32 in the rest buffer; a
                               crafted sidecar varint past
                               2^31-1 would wrap negative *)
                            if p < 0 || p > 0x7fffffff then
                              raise Sidecar_bad;
                            prev := p;
                            push p
                          done
                        done;
                        offs.(did) <- entry_at;
                        touched := did :: !touched
                      done;
                      if !pos <> !ent_end then
                        raise Sidecar_bad);
                 (offs, !buf, touched))
               rest
           in
           let rest_contains j did col target =
             let offs, buf, _ = List.nth rest_data j in
             let at = offs.(did) in
             if at < 0 then false
             else begin
               let get k =
                 Int32.to_int
                   (Bytes.get_int32_le buf (4 * k))
               in
               let n_per_col = get at in
               let cur = ref (at + 1) in
               let found = ref false in
               for _ = 1 to n_per_col do
                 if not !found then begin
                   let c = get !cur in
                   let n_pos = get (!cur + 1) in
                   if c = col then begin
                     let i = ref 0 in
                     while
                       (not !found) && !i < n_pos
                       && get (!cur + 2 + !i) <= target
                     do
                       if get (!cur + 2 + !i) = target then
                         found := true;
                       incr i
                     done
                   end;
                   cur := !cur + 2 + n_pos
                 end
               done;
               !found
             end
           in
           let n_entries = begin_entries first_ti in
           for _ = 1 to n_entries do
             let did, n_per_col = entry_head () in
             let all_present =
               List.for_all
                 (fun (offs, _, _) -> offs.(did) >= 0)
                 rest_data
             in
             let weighted = ref 0.0 in
             let kept_any = ref false in
             for _ = 1 to n_per_col do
               let col = varint () in
               if col >= ncols then raise Sidecar_bad;
               let n_pos = varint () in
               if n_pos > !ent_end - !pos then
                 raise Sidecar_bad;
               let w = weight_of col in
               let prev = ref 0 in
               for i = 0 to n_pos - 1 do
                 let delta = varint () in
                 let start =
                   if i = 0 then delta
                   else begin
                     if delta < 1 then raise Sidecar_bad;
                     !prev + delta
                   end
                 in
                 prev := start;
                 if
                   all_present
                   && ((not initial) || start = 0)
                 then begin
                   let rec rest_matches j =
                     j >= n_rest
                     || (rest_contains j did col
                           (start + j + 1)
                         && rest_matches (j + 1))
                   in
                   if rest_matches 0 then begin
                     weighted := !weighted +. w;
                     kept_any := true
                   end
                 end
               done
             done;
             if !kept_any then begin
               note_present did;
               pk.pk_tf.(did) <- !weighted
             end
           done;
           if !pos <> !ent_end then raise Sidecar_bad;
           List.iter
             (fun (offs, _, touched) ->
               List.iter (fun did -> offs.(did) <- -1)
                 !touched)
             rest_data
     end);
  !doc_count

(* Packed search attempt: [Some result] is
   authoritative, [None] falls back to the
   ordinary ensure/decode path. *)
let packed_search mgr db name query limit weights =
  if
    (not (packed_enabled ()))
    || Hashtbl.mem mgr.indexes name
    || List.exists
         (fun w ->
           classify_float w = FP_nan
           || classify_float w = FP_infinite)
         weights
  then None
  else
    match defs db with
    | Error _ -> None
    | Ok all -> (
        match
          List.find_opt (fun (n, _, _) -> n = name) all
        with
        | None -> None
        | Some (_, table, column_spec) -> (
            match tokenizer_of db name with
            | Error _ -> None
            | Ok tokenizer -> (
                match columns_of_string column_spec with
                | Error _ -> None
                | Ok columns -> (
                    match D.table_columns db table with
                    | None -> None
                    | Some table_columns
                      when List.exists
                             (fun column ->
                               not
                                 (List.mem column
                                    table_columns))
                             columns ->
                        None
                    | Some table_columns -> (
                        let trust =
                          D.db_file_stat db mgr.db_path
                        in
                        match trust with
                        | None -> None
                        | Some _ -> (
                            let pk_opt =
                              match
                                Hashtbl.find_opt mgr.packed
                                  name
                              with
                              | Some pk
                                when pk.pk_table = table
                                     && pk.pk_columns
                                        = columns
                                     && pk.pk_tokenizer
                                        = tokenizer
                                     && pk.pk_trust_stat
                                        = trust
                                     && packed_stat_of
                                          (sidecar_path
                                             mgr.db_path)
                                        = Some
                                            pk.pk_sidecar_stat
                                ->
                                  Some pk
                              | Some _ ->
                                  Hashtbl.remove mgr.packed
                                    name;
                                  None
                              | None -> (
                                  match
                                    packed_create mgr name
                                      (Some
                                         ( table, columns,
                                           tokenizer, trust ))
                                  with
                                  | Some pk ->
                                      Hashtbl.replace
                                        mgr.packed name pk;
                                      Some pk
                                  | None -> None)
                            in
                            match pk_opt with
                            | None -> None
                            | Some pk
                              when pk.pk_n_docs
                                   <> D.table_row_count db
                                        table ->
                                Hashtbl.remove mgr.packed name;
                                None
                            | Some pk -> (
                                match
                                  parse_query tokenizer query
                                with
                                | Error _ -> None
                                | Ok (Leaf (leaf, initial))
                                  when
                                    (match leaf with
                                     | Phrase (_ :: _ :: _, true)
                                       ->
                                         false
                                     | _ -> true) ->
                                    if limit <= 0 || pk.pk_n_docs = 0
                                    then
                                      Some
                                        (Ok
                                           ( List.length
                                               table_columns,
                                             [] ))
                                    else begin
                                      let doc_count = ref 0 in
                                      let hot_cap =
                                        match
                                          D.env_keyword
                                            "OPENCODE_DUCK_FTS_PACKED_HOT"
                                        with
                                        | Some "off" -> 0
                                        | Some v -> (
                                            match
                                              int_of_string_opt v
                                            with
                                            | Some n
                                              when n >= 0
                                                   && n <= 64 ->
                                                n
                                            | _ -> 8)
                                        | None -> 8
                                      in
                                      let hot_key =
                                        (query, weights)
                                      in
                                      let outcome =
                                        match
                                          if hot_cap = 0 then
                                            None
                                          else
                                            List.assoc_opt
                                              hot_key pk.pk_hot
                                        with
                                        | Some (ids, tfs) ->
                                            doc_count :=
                                              Array.length ids;
                                            Array.blit ids 0
                                              pk.pk_doc_ids 0
                                              !doc_count;
                                            Array.iteri
                                              (fun k did ->
                                                pk.pk_tf.(did) <-
                                                  tfs.(k))
                                              ids;
                                            `Ok
                                        | None -> (
                                            try
                                              (match
                                                 mmap_guard
                                                   pk.pk_map
                                                   (fun () ->
                                                     packed_eval_leaf
                                                       pk leaf
                                                       initial
                                                       weights)
                                               with
                                               | Some n ->
                                                   doc_count := n
                                               | None ->
                                                   raise
                                                     Sidecar_bad);
                                              if
                                                hot_cap > 0
                                                && !doc_count
                                                   <= 65536
                                              then begin
                                                let ids =
                                                  Array.sub
                                                    pk.pk_doc_ids
                                                    0 !doc_count
                                                in
                                                let tfs =
                                                  Array.map
                                                    (fun did ->
                                                      pk.pk_tf
                                                        .(did))
                                                    ids
                                                in
                                                let kept =
                                                  List.filter
                                                    (fun (k, _) ->
                                                      k <> hot_key)
                                                    pk.pk_hot
                                                in
                                                let total_docs =
                                                  List.fold_left
                                                    (fun acc
                                                         (_, (i, _)) ->
                                                      acc
                                                      + Array
                                                          .length
                                                          i)
                                                    !doc_count
                                                    kept
                                                in
                                                let rec trim
                                                    entries
                                                    total =
                                                  match entries with
                                                  | [] -> []
                                                  | _ :: _
                                                    when
                                                      List.length
                                                        entries
                                                      <= hot_cap
                                                      && total
                                                         <= 131072 ->
                                                      entries
                                                  | entries ->
                                                      let rec
                                                          drop_last
                                                          = function
                                                        | [] -> []
                                                        | [ _ ] ->
                                                            []
                                                        | x :: xs ->
                                                            x
                                                            :: drop_last
                                                                 xs
                                                      in
                                                      let last_docs =
                                                        match
                                                          List.rev
                                                            entries
                                                        with
                                                        | (_, (i, _))
                                                          :: _ ->
                                                            Array
                                                            .length
                                                              i
                                                        | [] -> 0
                                                      in
                                                      trim
                                                        (drop_last
                                                           entries)
                                                        (total
                                                         - last_docs)
                                                in
                                                pk.pk_hot <-
                                                  trim
                                                    ((hot_key,
                                                      (ids, tfs))
                                                     :: kept)
                                                    total_docs
                                              end;
                                              `Ok
                                            with Sidecar_bad ->
                                              `Bad)
                                      in
                                      (* phase 304: sidecar
                                         changed under the
                                         evaluation (shrunk
                                         pages still resident,
                                         or shrunk and regrown)
                                         -- discard the packed
                                         result, fall back *)
                                      let outcome =
                                        if
                                          outcome = `Ok
                                          && packed_stat_of
                                               (sidecar_path
                                                  mgr.db_path)
                                             <> Some
                                                  pk.pk_sidecar_stat
                                        then `Bad
                                        else outcome
                                      in
                                      let cleanup () =
                                        for k = 0 to
                                          !doc_count - 1
                                        do
                                          let did =
                                            pk.pk_doc_ids.(k)
                                          in
                                          Bytes.unsafe_set
                                            pk.pk_present did
                                            '\000';
                                          pk.pk_tf.(did) <- 0.0
                                        done
                                      in
                                      match outcome with
                                      | `Bad ->
                                          cleanup ();
                                          Hashtbl.remove
                                            mgr.packed name;
                                          None
                                      | `Ok ->
                                          let avg_len =
                                            let avg =
                                              float_of_int
                                                pk.pk_total_len
                                              /. float_of_int
                                                   pk.pk_n_docs
                                            in
                                            if avg <= 0.0 then
                                              1.0
                                            else avg
                                          in
                                          let df =
                                            float_of_int
                                              !doc_count
                                          in
                                          let idf =
                                            max 1e-6
                                              (log
                                                 ((float_of_int
                                                     pk.pk_n_docs
                                                   -. df +. 0.5)
                                                  /. (df +. 0.5)))
                                          in
                                          (* bounded top-k
                                             heap, (score,
                                             ord) ascending
                                             as evaluate *)
                                          let heap_cap =
                                            min limit
                                              (max 1 pk.pk_n_docs)
                                          in
                                          let heap_score =
                                            Array.make heap_cap 0.0
                                          in
                                          let heap_ord =
                                            Array.make heap_cap 0
                                          in
                                          let heap_did =
                                            Array.make heap_cap 0
                                          in
                                          let heap_size =
                                            ref 0
                                          in
                                          let heap_swap i j =
                                            let s =
                                              heap_score.(i)
                                            in
                                            heap_score.(i) <-
                                              heap_score.(j);
                                            heap_score.(j) <- s;
                                            let o = heap_ord.(i) in
                                            heap_ord.(i) <-
                                              heap_ord.(j);
                                            heap_ord.(j) <- o;
                                            let d = heap_did.(i) in
                                            heap_did.(i) <-
                                              heap_did.(j);
                                            heap_did.(j) <- d
                                          in
                                          let heap_worse i j =
                                            heap_score.(i)
                                            > heap_score.(j)
                                            || (heap_score.(i)
                                                = heap_score.(j)
                                                && heap_ord.(i)
                                                   > heap_ord.(j))
                                          in
                                          let rec sift_up i =
                                            if i > 0 then begin
                                              let parent =
                                                (i - 1) / 2
                                              in
                                              if
                                                heap_worse i
                                                  parent
                                              then begin
                                                heap_swap i
                                                  parent;
                                                sift_up parent
                                              end
                                            end
                                          in
                                          let rec sift_down i =
                                            let left =
                                              (2 * i) + 1
                                            in
                                            let right =
                                              left + 1
                                            in
                                            let worst = ref i in
                                            if
                                              left < !heap_size
                                              && heap_worse left
                                                   !worst
                                            then worst := left;
                                            if
                                              right < !heap_size
                                              && heap_worse
                                                   right !worst
                                            then worst := right;
                                            if !worst <> i then begin
                                              heap_swap i
                                                !worst;
                                              sift_down !worst
                                            end
                                          in
                                          for k = 0 to
                                            !doc_count - 1
                                          do
                                            let did =
                                              pk.pk_doc_ids.(k)
                                            in
                                            let len =
                                              packed_doc_len pk
                                                did
                                            in
                                            if len >= 0 then begin
                                              let tf =
                                                pk.pk_tf.(did)
                                              in
                                              let contrib =
                                                idf *. tf *. 2.2
                                                /. (tf
                                                    +. 1.2
                                                       *. (0.25
                                                           +. 0.75
                                                              *. float_of_int
                                                                   len
                                                              /. avg_len))
                                              in
                                              let score =
                                                -.contrib
                                              in
                                              let ord =
                                                packed_doc_ord pk
                                                  did
                                              in
                                              if
                                                !heap_size
                                                < heap_cap
                                              then begin
                                                heap_score.(
                                                  !heap_size) <-
                                                  score;
                                                heap_ord.(
                                                  !heap_size) <-
                                                  ord;
                                                heap_did.(
                                                  !heap_size) <-
                                                  did;
                                                incr heap_size;
                                                sift_up
                                                  (!heap_size
                                                   - 1)
                                              end
                                              else if
                                                score
                                                < heap_score.(0)
                                                || (score
                                                    = heap_score.(
                                                        0)
                                                    && ord
                                                       < heap_ord.(
                                                           0))
                                              then begin
                                                heap_score.(0) <-
                                                  score;
                                                heap_ord.(0) <-
                                                  ord;
                                                heap_did.(0) <-
                                                  did;
                                                sift_down 0
                                              end
                                            end
                                          done;
                                          cleanup ();
                                          let hits =
                                            List.init !heap_size
                                              (fun i ->
                                                ( heap_score.(i),
                                                  heap_ord.(i),
                                                  heap_did.(i) ))
                                            |> List.sort
                                                 (fun
                                                   (a, oa, _)
                                                   (b, ob, _) ->
                                                   match
                                                     compare a b
                                                   with
                                                   | 0 ->
                                                       compare oa
                                                         ob
                                                   | order -> order)
                                          in
                                          let ords =
                                            List.map
                                              (fun (_, ord, _) ->
                                                ord)
                                              hits
                                          in
                                          (match
                                             D.rows_at_ordinals_classified
                                               db table ords
                                           with
                                           | Error _ as e ->
                                               Some e
                                           | Ok fetched ->
                                               let by_ord =
                                                 Hashtbl.create
                                                   64
                                               in
                                               List.iter
                                                 (fun (ord, row) ->
                                                   Hashtbl.replace
                                                     by_ord ord
                                                     row)
                                                 fetched;
                                               if
                                                 List.exists
                                                   (fun
                                                     (_, ord, _) ->
                                                     not
                                                       (Hashtbl.mem
                                                          by_ord
                                                          ord))
                                                   hits
                                               then
                                                 Some
                                                   (other
                                                      "fts index ordinal out of range for source table")
                                               else
                                                 Some
                                                   (Ok
                                                      ( List.length
                                                          table_columns,
                                                        List.map
                                                          (fun
                                                            ( score,
                                                              ord,
                                                              _ ) ->
                                                            ( score,
                                                              Hashtbl.find
                                                                by_ord
                                                                ord ))
                                                          hits )))
                                    end
                                | Ok _ -> None)))))))

let search_index db idx table_columns query limit weights =
  Result.bind
    (evaluate_index_gen false idx table_columns query limit
       weights)
    (fun hits ->
      Result.map
        (List.map (fun (score, row, _) -> (score, row)))
        (fill_hit_rows db idx hits))

let with_manager mgr f =
  Mutex.lock mgr.mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock mgr.mutex) f

let search_weighted mgr db name query limit weights =
  with_manager mgr (fun () ->
      (* phase 271: packed mmap form first when no
         decoded index is resident; any doubt
         falls back to ensure/decode exactly *)
      match packed_search mgr db name query limit weights with
      | Some result -> result
      | None -> (
          match ensure_index mgr db name with
          | Error _ as e -> e
          | Ok (idx, table_columns) ->
              Result.map
                (fun hits -> (List.length table_columns, hits))
                (search_index db idx table_columns query limit
                   weights)))

let search mgr db name query limit =
  search_weighted mgr db name query limit []

(* ---- snippet / highlight (phase 205) ---- *)

(* Merge overlapping token intervals [pos, pos+len);
   merely adjacent intervals stay separate marks
   ([alpha] [beta], not [alpha beta]). *)
let merge_intervals intervals =
  let sorted =
    List.sort
      (fun (a, _) (b, _) -> compare a b)
      intervals
  in
  let rec go acc = function
    | [] -> List.rev acc
    | (lo, hi) :: rest -> (
        match acc with
        | (alo, ahi) :: tail when lo < ahi ->
            go ((alo, max ahi hi) :: tail) rest
        | _ -> go ((lo, hi) :: acc) rest)
  in
  go [] sorted

(* Render [text] byte range [lo, hi) with marks on
   the given token intervals (already clipped to
   the rendered window).  [spans] is the column's
   tokenize_spans array. *)
let render_marked text spans lo hi intervals open_mark close_mark =
  let buf = Buffer.create (hi - lo + 16) in
  let cursor = ref lo in
  List.iter
    (fun (tlo, thi) ->
      let _, byte_lo, _ = spans.(tlo) in
      let byte_hi =
        let rec max_hi i acc =
          if i >= thi then acc
          else
            let _, _, h = spans.(i) in
            max_hi (i + 1) (max acc h)
        in
        max_hi tlo 0
      in
      if byte_lo > !cursor then
        Buffer.add_substring buf text !cursor (byte_lo - !cursor);
      Buffer.add_string buf open_mark;
      Buffer.add_substring buf text byte_lo (byte_hi - byte_lo);
      Buffer.add_string buf close_mark;
      cursor := byte_hi)
    intervals;
  if hi > !cursor then
    Buffer.add_substring buf text !cursor (hi - !cursor);
  Buffer.contents buf

let marks_in_column marks col =
  List.filter_map
    (fun (id, (c, pos, len)) ->
      if c = col then Some (id, pos, len) else None)
    marks

let highlight_column tokenizer text marks col open_mark
    close_mark =
  let spans =
    Array.of_list (tokenize_spans_with tokenizer text)
  in
  let intervals =
    merge_intervals
      (List.map
         (fun (_, pos, len) -> (pos, pos + len))
         (marks_in_column marks col))
  in
  render_marked text spans 0 (String.length text) intervals
    open_mark close_mark

(* Best snippet window in one column: candidate
   starts are the column start, a marked
   occurrence's start, and a start centering a
   marked occurrence, clamped so the window fits;
   the winner covers the most distinct leaves,
   preferring a column-start window whose first
   mark is not its first token, then the earliest
   start.  Returns (distinct, bonus, start). *)
let snippet_window ntok marks col tokens =
  let col_marks = marks_in_column marks col in
  let max_start = max 0 (ntok - tokens) in
  let clamp s = max 0 (min max_start s) in
  let candidates =
    List.sort_uniq compare
      (0
       :: List.concat_map
            (fun (_, pos, len) ->
              [ clamp pos; clamp (pos - ((tokens - len) / 2)) ])
            col_marks)
  in
  let score start =
    let overlapping =
      List.filter
        (fun (_, pos, len) ->
          pos < start + tokens && pos + len > start)
        col_marks
    in
    let distinct =
      List.length
        (List.sort_uniq compare
           (List.map (fun (id, _, _) -> id) overlapping))
    in
    let bonus =
      if
        start = 0 && ntok > tokens
        && List.exists (fun (_, pos, _) -> pos > 0) overlapping
        && not (List.exists (fun (_, pos, _) -> pos = 0) overlapping)
      then 1
      else 0
    in
    (distinct, bonus, start)
  in
  List.fold_left
    (fun best start ->
      let candidate = score start in
      if
        (fun (d, b, _) -> (d, b)) candidate
        > (fun (d, b, _) -> (d, b)) best
      then candidate
      else best)
    (score 0) candidates

let snippet_column tokenizer text marks col open_mark close_mark
    ellipsis tokens =
  let spans =
    Array.of_list (tokenize_spans_with tokenizer text)
  in
  let ntok = Array.length spans in
  if ntok = 0 then text
  else begin
    let _, _, start = snippet_window ntok marks col tokens in
    let stop = min ntok (start + tokens) in
    let lo =
      if start = 0 then 0
      else (fun (_, l, _) -> l) spans.(start)
    in
    let hi =
      if stop = ntok then String.length text
      else (fun (_, _, h) -> h) spans.(stop - 1)
    in
    let intervals =
      merge_intervals
        (List.filter_map
           (fun (_, pos, len) ->
             let ilo = max pos start in
             let ihi = min (pos + len) stop in
             if ilo < ihi then Some (ilo, ihi) else None)
           (marks_in_column marks col))
    in
    (if start > 0 then ellipsis else "")
    ^ render_marked text spans lo hi intervals open_mark
        close_mark
    ^ if stop < ntok then ellipsis else ""
  end

(* Indexed-column texts of one hit row, in index
   order. *)
let column_texts idx table_columns row =
  List.map
    (fun column ->
      match column_index table_columns column with
      | Some col_idx -> cell_text row col_idx
      | None -> "")
    idx.columns

let snippet mgr db name query limit col open_mark close_mark
    ellipsis tokens =
  with_manager mgr (fun () ->
      match ensure_index mgr db name with
      | Error _ as e -> e
      | Ok (idx, table_columns) ->
          let ncols = List.length idx.columns in
          if col >= ncols then
            other "column index out of range"
          else
            let tokens = max 1 (min 64 tokens) in
            Result.map
              (fun hits ->
                ( List.length table_columns,
                  List.map
                    (fun (score, row, marks) ->
                      let texts =
                        column_texts idx table_columns row
                      in
                      let text =
                        if col >= 0 then
                          snippet_column idx.tokenizer
                            (List.nth texts col)
                            marks col open_mark close_mark
                            ellipsis tokens
                        else begin
                          (* pick the column whose best
                             window covers the most
                             distinct leaves (bonus as in
                             snippet_window, then earliest
                             column) *)
                          let best =
                            List.fold_left
                              (fun best c ->
                                let ntok =
                                  List.length
                                    (tokenize_spans_with
                                       idx.tokenizer
                                       (List.nth texts c))
                                in
                                let distinct, bonus, start =
                                  snippet_window ntok marks c
                                    tokens
                                in
                                (* column tie-breaks
                                   (phase 207, sqlite
                                   snippet probes):
                                   mark instances inside
                                   the chosen window (not
                                   the whole column: a
                                   column with more
                                   far-apart marks does
                                   not outrank an earlier
                                   column), then window
                                   fullness (a column
                                   shorter than the
                                   window ranks below a
                                   full window) *)
                                let instances =
                                  List.length
                                    (List.filter
                                       (fun (_, pos, len) ->
                                         pos < start + tokens
                                         && pos + len > start)
                                       (marks_in_column marks
                                          c))
                                in
                                let fullness = min ntok tokens in
                                let key =
                                  ( distinct, bonus, instances,
                                    fullness )
                                in
                                match best with
                                | None -> Some (key, c)
                                | Some (best_key, _)
                                  when key > best_key ->
                                    Some (key, c)
                                | some -> some)
                              None
                              (List.init ncols (fun c -> c))
                          in
                          match best with
                          | None -> ""
                          | Some (_, c) ->
                              snippet_column idx.tokenizer
                                (List.nth texts c)
                                marks c open_mark close_mark
                                ellipsis tokens
                        end
                      in
                      (score, row, text))
                    hits ))
              (Result.bind
                 (evaluate_index idx table_columns query limit
                    [])
                 (fill_hit_rows db idx)))

let highlight mgr db name query limit col open_mark close_mark =
  with_manager mgr (fun () ->
      match ensure_index mgr db name with
      | Error _ as e -> e
      | Ok (idx, table_columns) ->
          let ncols = List.length idx.columns in
          Result.map
            (fun hits ->
              ( List.length table_columns,
                List.map
                  (fun (score, row, marks) ->
                    let text =
                      if col < 0 || col >= ncols then ""
                      else
                        highlight_column idx.tokenizer
                          (List.nth
                             (column_texts idx table_columns row)
                             col)
                          marks col open_mark close_mark
                    in
                    (score, row, text))
                  hits ))
            (Result.bind
                 (evaluate_index idx table_columns query limit
                    [])
                 (fill_hit_rows db idx)))

type stats = {
  tokenizer : tokenizer;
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
            { tokenizer = idx.tokenizer;
              docs = idx.n_docs;
              terms =
                Hashtbl.length idx.postings
                + (match idx.lazy_postings with
                   | Some lz -> lazy_dir_count lz
                   | None -> 0);
              last_added = idx.last_added;
              last_removed = idx.last_removed;
              source = idx.source; persisted = mgr.persisted })

(* Build/persist now (fts_create path). *)
let refresh mgr db name =
  with_manager mgr (fun () ->
      mgr.force_persist <- true;
      Fun.protect
        ~finally:(fun () -> mgr.force_persist <- false)
        (fun () ->
          match ensure_index mgr db name with
          | Ok _ ->
              (* a cache-hit refresh still owes a
                 deferred persist *)
              if not mgr.persisted then persist mgr;
              Ok ()
          | Error _ as e -> e))

(* Phase 268: overlapped build for a just-created
   index whose registry commit is still in flight
   in the daemon: sync from the explicit
   definition with the sidecar persist suppressed
   (see [suppress_persist]); the daemon's
   post-commit [refresh_deferred] persists.  The
   source rows are the acked file state -- the
   registry commit does not touch the source
   table -- so the built index and fingerprint
   are the post-commit ones; only the trust stat
   is pre-commit, and the deferred refresh
   upgrades it before persisting. *)
let build_explicit mgr db name table column_spec
    tokenizer_spec =
  match columns_of_string column_spec with
  | Error _ as e -> e
  | Ok columns -> (
      match tokenizer_of_string tokenizer_spec with
      | Error _ as e -> e
      | Ok tokenizer ->
          with_manager mgr (fun () ->
              mgr.suppress_persist <- true;
              Fun.protect
                ~finally:(fun () ->
                  mgr.suppress_persist <- false)
                (fun () ->
                  Result.map
                    (fun _ -> ())
                    (ensure_index_def mgr db name table
                       columns tokenizer))))

(* Phase 268: post-commit half of the overlapped
   build: ensure without forcing the full sync
   (the incremental delta-0 path proves the
   overlapped build current), then persist if the
   suppressed build still owes it. *)
let refresh_deferred mgr db name =
  with_manager mgr (fun () ->
      match ensure_index mgr db name with
      | Ok _ ->
          if not mgr.persisted then persist mgr;
          Ok ()
      | Error _ as e -> e)

let forget mgr name =
  with_manager mgr (fun () ->
      load_sidecar mgr;
      Hashtbl.remove mgr.indexes name;
      Hashtbl.remove mgr.saved name;
      Hashtbl.remove mgr.packed name;
      Hashtbl.remove mgr.preencoded name;
      persist mgr)

(* Phase 270: demote materialized indexes back
   to the lazy sidecar form.  A build leaves
   every posting cell, the docs map and the
   build scratch resident (helper Pss ~20.6MiB
   on the 20k-doc shape), while the same index
   decoded from its sidecar keeps only the blob
   plus directory and decodes touched tokens on
   demand (helper Pss ~14.6MiB load-only, same
   shape) -- the ~6MiB gap is the largest slice
   of the process-tree Pss excess over sqlite.
   Demotion drops the in-memory indexes and
   forces the next [ensure_index] to re-decode
   lazily from the persisted sidecar; it is
   only taken when that sidecar provably
   carries the current indexes ([persisted],
   no suppressed/deferred persist owed), so
   the reload is a decode, never a rebuild --
   and even if the file moved meanwhile, the
   ordinary trust/fingerprint checks re-diff
   to exact, so demotion cannot stale a
   search.  Callers run it at idle points
   (helper idle slice, daemon post-commit) so
   a read-your-writes search right after the
   build still hits the materialized index;
   the first search after an idle demotion
   pays the sidecar decode (~31ms end to end
   on the 20k shape), then stays lazy.
   The lazy form itself still retains the
   decoded docs/blob/directory (~14.6MiB
   helper Pss), so [demote_idle ~lazy_ok:true]
   -- taken by the helper only after a longer
   idle bound -- drops that too (helper Pss
   ~3.3MiB, the empty-manager floor); spaced
   searches past that bound pay the decode
   again, the disclosed trade for the steady
   tree.  OPENCODE_DUCK_FTS_DEMOTE=off
   disables (A/B / rollback). *)
(* Phase 271: demotion target is the packed mmap
   form when it can be created (checksum-verified
   sidecar with a trust stat matching the index),
   so the first search after demotion evaluates
   packed entries instead of paying the sidecar
   heap decode; creation failure keeps the
   phase-270 floor demotion on the idle path.
   The packed form itself demotes to the empty
   floor after the longer lazy idle bound
   ([lazy_ok]), exactly as the lazy decoded form
   did.  Caller holds [mgr.mutex]. *)
let demote_locked (mgr : manager) ~require_packed =
  if
    mgr.persisted
    && not mgr.suppress_persist
    && Hashtbl.length mgr.indexes > 0
    && Hashtbl.fold
         (fun _ idx acc -> acc && idx.pending_persist = 0)
         mgr.indexes true
  then begin
    let all_packed =
      Hashtbl.fold
        (fun name idx acc ->
          match
            packed_create mgr name
              (Some
                 ( idx.table, idx.columns, idx.tokenizer,
                   idx.trust_stat ))
          with
          | Some pk ->
              Hashtbl.replace mgr.packed name pk;
              acc
          | None -> false)
        mgr.indexes true
    in
    if require_packed && not all_packed then false
    else begin
      Hashtbl.clear mgr.indexes;
      Hashtbl.clear mgr.saved;
      mgr.sidecar_loaded <- false;
      true
    end
  end
  else false

let demote_idle (mgr : manager) ~lazy_ok =
  if D.env_is_off "OPENCODE_DUCK_FTS_DEMOTE"
  then false
  else
    with_manager mgr (fun () ->
        if Hashtbl.length mgr.indexes > 0 then
          demote_locked mgr ~require_packed:false
        else if
          lazy_ok && Hashtbl.length mgr.packed > 0
        then begin
          Hashtbl.clear mgr.packed;
          true
        end
        else false)

let demote_materialized mgr = demote_idle mgr ~lazy_ok:false

let has_materialized (mgr : manager) =
  with_manager mgr (fun () ->
      Hashtbl.fold
        (fun _ idx acc ->
          acc || idx.lazy_postings = None)
        mgr.indexes false)

let has_packed (mgr : manager) =
  with_manager mgr (fun () -> Hashtbl.length mgr.packed > 0)

(* Phase 271: after a search served from a
   materialized index, demote to packed at once
   (helper frame loop, after the reply) instead
   of waiting for an idle slice that a steady
   search burst may never grant: the hot peak's
   duration is bounded to the build plus one
   read-your-writes search, and later searches
   evaluate packed.  Only when packed creation
   succeeds for every resident index -- a shape
   that cannot pack keeps the materialized index
   and the idle demotion.  Knob:
   OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH=off;
   the helper counts materialized searches
   against OPENCODE_DUCK_FTS_DEMOTE_AFTER_
   SEARCHES (default 8) before calling this. *)
let demote_after_search (mgr : manager) =
  if
    D.env_is_off "OPENCODE_DUCK_FTS_DEMOTE"
    || D.env_is_off "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH"
  then false
  else
    with_manager mgr (fun () ->
        if
          Hashtbl.fold
            (fun _ idx acc ->
              acc || idx.lazy_postings = None)
            mgr.indexes false
        then demote_locked mgr ~require_packed:true
        else false)

(* ---- registry create/drop (shared daemon/embedded) ---- *)

(* Returns [Ok changed]: false when the same
   definition already exists (idempotent).  A
   [None] tokenizer is unspecified: a new index
   gets the bare unicode61 default (rd1 since
   phase 215) and an existing index keeps its
   tokenizer (a pre-215 legacy index keeps rd2);
   an explicit tokenizer differing from an
   existing index's is a different-definition
   error (drop and recreate to change tokenizer,
   which is also the legacy-rd2 -> rd1 migration
   path).  A new index always stores a
   [_duck_fts_tok] row carrying its rd (bare
   forms store the explicit rd1 pin), so it can
   never be read back as a legacy registration. *)
let create_gen db name table column tokenizer_opt =
  match columns_of_string column with
  | Error _ as e -> e
  | Ok columns -> (
      match D.table_columns db table with
      | None -> other ("no such table: " ^ table)
      | Some table_columns
        when List.exists
               (fun column -> not (List.mem column table_columns))
               columns ->
          other
            ("no such column: "
            ^ List.find
                (fun column -> not (List.mem column table_columns))
                columns)
      | Some _ -> (
          let spec = String.concat "," columns in
          match defs db with
          | Error _ as e -> e
          | Ok all -> (
              match List.find_opt (fun (n, _, _) -> n = name) all with
              | Some (_, t, c) when t = table && c = spec -> (
                  match tokenizer_opt with
                  | None -> Ok false
                  | Some tokenizer -> (
                      match tokenizer_of db name with
                      | Error _ as e -> e
                      | Ok existing when existing = tokenizer ->
                          Ok false
                      | Ok _ ->
                          other
                            ("fts index exists with different \
                              definition: " ^ name)))
              | Some _ ->
                  other
                    ("fts index exists with different definition: "
                     ^ name)
              | None ->
                  let ensure table_name columns =
                    if D.table_columns db table_name <> None then
                      Ok ()
                    else
                      D.create_table_classified db table_name columns
                  in
                  (match
                     ensure registry
                       [ "name"; "src_table"; "src_column" ]
                   with
                   | Error _ as e -> e
                   | Ok () -> (
                       match
                         D.insert_classified db registry
                           [ D.Text name; D.Text table;
                             D.Text spec ]
                       with
                       | Error _ as e -> e
                       | Ok () -> (
                           let tokenizer =
                             match tokenizer_opt with
                             | Some tokenizer -> tokenizer
                             | None -> Unicode61
                           in
                           match
                             ensure tok_registry
                               [ "name"; "tokenizer" ]
                           with
                           | Error _ as e -> e
                           | Ok () ->
                               Result.map
                                 (fun () -> true)
                                 (D.insert_classified db
                                    tok_registry
                                    [ D.Text name;
                                      D.Text
                                        (registry_string_of_tokenizer
                                           tokenizer) ])))))))

let create db name table column =
  create_gen db name table column None

let create_with_tokenizer db name table column spec =
  match tokenizer_of_string spec with
  | Error _ as e -> e
  | Ok tokenizer ->
      create_gen db name table column (Some tokenizer)

let drop db name =
  let drop_tok () =
    if D.table_columns db tok_registry = None then Ok 0
    else
      D.delete_where_classified db tok_registry (function
        | D.Text n :: _ -> n = name
        | _ -> false)
  in
  if D.table_columns db registry = None then
    Result.map (fun _ -> 0) (drop_tok ())
  else
    match
      D.delete_where_classified db registry (function
        | D.Text n :: _ -> n = name
        | _ -> false)
    with
    | Error _ as e -> e
    | Ok n -> Result.map (fun _ -> n) (drop_tok ())

(* ---- embedded convenience ----

   Phase 251: embedded calls used to build a fresh
   manager per call, paying sidecar load + full
   row digest + sync on every search (about 550ms
   on the 20k-row bench shape, vs about 8ms for a
   reused manager and about 30ms for sqlite FTS5).
   Managers are now cached per db_path in a small
   LRU (4 paths); correctness does not depend on
   the cache: [ensure_index] revalidates table /
   columns / tokenizer, the db mutation stamp and
   db identity on every call, and diffs live rows
   against the index whenever anything changed, so
   inserts, deletes and a reloaded db value at the
   same path are all seen.  The sidecar remains a
   cache only.  Set
   OPENCODE_DUCK_FTS_EMBEDDED_CACHE=off to restore
   the fresh-manager-per-call behaviour. *)

let embedded_cache : (string * manager) list ref = ref []
let embedded_cache_mutex = Mutex.create ()
let embedded_cache_max = 4

let embedded_manager db_path =
  match D.env_keyword "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" with
  | Some "off" -> create_manager db_path
  | _ ->
      Mutex.lock embedded_cache_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock embedded_cache_mutex)
        (fun () ->
          match
            List.find_opt (fun (p, _) -> p = db_path)
              !embedded_cache
          with
          | Some (_, mgr) ->
              embedded_cache :=
                (db_path, mgr)
                :: List.filter
                     (fun (p, _) -> p <> db_path)
                     !embedded_cache;
              mgr
          | None ->
              let mgr = create_manager db_path in
              let kept =
                List.filteri
                  (fun i _ -> i < embedded_cache_max - 1)
                  !embedded_cache
              in
              embedded_cache := (db_path, mgr) :: kept;
              mgr)

let search_embedded ~db_path db name query limit =
  search (embedded_manager db_path) db name query limit

let search_embedded_weighted ~db_path db name query limit weights =
  search_weighted (embedded_manager db_path) db name query limit
    weights

let stats_embedded ~db_path db name =
  stats (embedded_manager db_path) db name

let snippet_embedded ~db_path db name query limit col open_mark
    close_mark ellipsis tokens =
  snippet (embedded_manager db_path) db name query limit col
    open_mark close_mark ellipsis tokens

let highlight_embedded ~db_path db name query limit col open_mark
    close_mark =
  highlight (embedded_manager db_path) db name query limit col
    open_mark close_mark

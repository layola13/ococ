(* par737: YAML bare-tag scalar node on the following line
   (par736 residual). Frontmatter is gray-matter 4.0.3 over
   js-yaml 3.15.2 (core/src/config/markdown.ts; bun.lock pins
   both). A node may sit on the indented line after a bare
   anchor/tag (or an empty/comment-only value), and the tag
   resolves on that scalar's text exactly as on the same line
   (par730-par736): !!int over 1.0 is the explicit-tag parse
   error, !!str over ~ is "~", !!binary over 0012 constructs a
   Buffer and over ~ errors, !!float over 0x10 errors. The
   markdown.ts sanitize retry cannot recover these: the
   top-level value (!!int) contains no colon and indented lines
   pass through unchanged. Before this, every indented scalar
   node after a bare tag/anchor/empty value made the whole
   frontmatter unparseable; collections on the following line
   already worked. Anchor and tag may split across the two
   lines; a duplicated property is a parse error.
   Residual, not this section: verbatim-tag sanitize literal
   recovery on resolve failure, a colon-bearing comment after
   a bare tag, alias+tag rendering (same-line !!str *a reads
   as the literal "*a"), and a scalar after an empty sequence
   dash. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par737: " ^ name)

(* The JSON form of frontmatter field [x], or None when the whole
   frontmatter is unparseable. A Buffer renders as null. *)
let field_json body =
  match
    Instructions.parse_markdown ("---\nname: n\n" ^ body ^ "\n---\nB\n")
  with
  | Some (frontmatter, _) -> (
      match List.assoc_opt "x" frontmatter.Instructions.fields with
      | Some parsed -> Some (Json.to_string (Instructions.yaml_to_json parsed))
      | None -> None)
  | None -> None

let () =
  (* bare scalar tags resolve on the next line's scalar text *)
  check "int next line" (field_json "x: !!int\n  12" = Some "12");
  check "int float text errors" (field_json "x: !!int\n  1.0" = None);
  check "int exponent errors" (field_json "x: !!int\n  1e3" = None);
  check "str tilde" (field_json "x: !!str\n  ~" = Some {|"~"|});
  check "str leading zeros" (field_json "x: !!str\n  0012" = Some {|"0012"|});
  check "str plain" (field_json "x: !!str\n  hello" = Some {|"hello"|});
  check "str quoted" (field_json "x: !!str\n  \"hi\"" = Some {|"hi"|});
  check "binary leading zeros buffer"
    (field_json "x: !!binary\n  0012" = Some "null");
  check "binary tilde errors" (field_json "x: !!binary\n  ~" = None);
  check "binary false errors" (field_json "x: !!binary\n  false" = None);
  check "float hex errors" (field_json "x: !!float\n  0x10" = None);
  check "float leading zero decimal"
    (field_json "x: !!float\n  010" = Some "10");
  check "null tilde" (field_json "x: !!null\n  ~" = Some "null");
  check "null quoted empty errors"
    (field_json "x: !!null\n  \"\"" = None);
  check "bool true" (field_json "x: !!bool\n  true" = Some "true");
  check "bool yes errors" (field_json "x: !!bool\n  yes" = None);
  check "timestamp date"
    (field_json "x: !!timestamp\n  2020-01-01"
     = Some {|"2020-01-01T00:00:00.000Z"|});
  check "timestamp junk errors"
    (field_json "x: !!timestamp\n  notadate" = None);
  check "non-specific tag" (field_json "x: !\n  12" = Some {|"12"|});
  check "verbatim known tag"
    (field_json "x: !<tag:yaml.org,2002:int>\n  12" = Some "12");
  check "unknown tag errors" (field_json "x: !unknown\n  hello" = None);
  (* collection tags on a scalar node still fail the resolve *)
  check "seq scalar errors" (field_json "x: !!seq\n  hello" = None);
  check "map scalar errors" (field_json "x: !!map\n  hello" = None);
  (* untagged, anchored and comment-only values *)
  check "untagged plain" (field_json "x:\n  hello" = Some {|"hello"|});
  check "untagged quoted" (field_json "x:\n  \"hi\"" = Some {|"hi"|});
  check "anchored plain" (field_json "x: &a\n  hello" = Some {|"hello"|});
  check "comment then scalar" (field_json "x: # c\n  hello" = Some {|"hello"|});
  check "tag comment then scalar" (field_json "x: !!int # c\n  12" = Some "12");
  check "tag comment alone is empty node"
    (field_json "x: !!str # c" = Some {|""|});
  (* anchor and tag split across lines; duplicates error *)
  check "tag then anchor"
    (field_json "a: !!int\n  &b 12\nx: *b" = Some "12");
  check "anchor then tag"
    (field_json "a: &b\n  !!int 12\nx: *b" = Some "12");
  check "duplicate tag errors"
    (field_json "x: !!int\n  !!str 12" = None);
  check "duplicate anchor errors"
    (field_json "x: &a\n  &b 12" = None);
  (* plain continuation folds; siblings and items stop it *)
  check "continuation same indent"
    (field_json "x: !!str\n  hello\n  world" = Some {|"hello world"|});
  check "continuation deeper indent"
    (field_json "x: !!str\n  hello\n    world" = Some {|"hello world"|});
  check "sibling key stops"
    (field_json "x: !!str\n  hello\ny: world" = Some {|"hello"|});
  check "nested map value"
    (field_json "x:\n  y: !!str\n    hello\n  z: 1"
     = Some {|{"y":"hello","z":1}|});
  check "sequence item tag"
    (field_json "x:\n  - !!int\n    12" = Some "[12]");
  check "sequence item stops at dash"
    (field_json "x:\n  - !!str\n    hello\n  - world"
     = Some {|["hello","world"]|});
  (* block scalar node on the following line *)
  check "tagged block scalar"
    (field_json "x: !!str\n  |-\n    hi" = Some {|"hi"|});
  check "untagged block scalar"
    (field_json "x:\n  |-\n    hi" = Some {|"hi"|});
  (* collections and same-line scalars are unchanged *)
  check "seq block next line" (field_json "x: !!seq\n  - 1" = Some "[1]");
  check "map block next line"
    (field_json "x: !!map\n  a: 1" = Some {|{"a":1}|});
  check "str block seq still errors"
    (field_json "x: !!str\n  - 1\n  - 2" = None);
  check "same line int" (field_json "x: !!int 12" = Some "12");
  check "bare tag alone still empty" (field_json "x: !!str" = Some {|""|});
  print_endline "par737 ok"

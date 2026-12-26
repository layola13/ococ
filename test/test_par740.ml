(* par740: YAML verbatim-tag block scalar sanitize recovery
   (par735-par739 residual). Frontmatter is gray-matter 4.0.3
   over js-yaml 3.15.2 (core/src/config/markdown.ts; bun.lock
   pins both). When the whole frontmatter fails to parse,
   markdown.ts sanitize rewrites a top-level simple-key line
   whose value contains a colon and which is invalid YAML on
   its own as a block scalar holding the literal value, with
   the following lines unchanged. A verbatim tag supplies the
   colon, so a block scalar under a known verbatim tag whose
   resolve fails on the content (int/float/bool/timestamp/null,
   or a collection tag on a scalar node) recovers as the
   literal header line plus the content lines dedented by the
   two spaces sanitize inserts, trailing blanks stripped by
   its |-; an unknown verbatim tag recovers the same way, and
   is a plain parse error where sanitize cannot reach it
   (nested, sequence item). The header line alone is the same
   tag over an empty block scalar: !!str, !!binary and !
   resolve the empty string, so an invalid verbatim !!binary
   block never reaches sanitize and stays an error, while
   !!null over the empty string does not resolve (par735) and
   recovers. A shorthand tag reaches the recovery only
   through a colon in the header comment, and an invalid
   header is invalid alone whatever the tag.
   Before this, the block-scalar path had no sanitize
   recovery: a verbatim !!int block over hello made the whole
   frontmatter unparseable, and an unknown verbatim tag
   silently kept just the block content, nested occurrences
   included.
   Residual, not this section: verbatim-tag flow and
   following-line sanitize recovery, collection-tag sanitize
   recovery, and alias+tag rendering. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par740: " ^ name)

(* The JSON form of frontmatter field [x], or None when the whole
   frontmatter is unparseable. *)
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
  (* known verbatim scalar tags: resolve failure recovers literal *)
  check "verbatim int block hello"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:int> |-\nhello"|});
  check "verbatim float block hello"
    (field_json "x: !<tag:yaml.org,2002:float> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:float> |-\nhello"|});
  check "verbatim bool block number"
    (field_json "x: !<tag:yaml.org,2002:bool> |-\n  1"
     = Some {|"!<tag:yaml.org,2002:bool> |-\n1"|});
  check "verbatim timestamp block hello"
    (field_json "x: !<tag:yaml.org,2002:timestamp> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:timestamp> |-\nhello"|});
  check "verbatim null block hello"
    (field_json "x: !<tag:yaml.org,2002:null> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:null> |-\nhello"|});
  check "verbatim null block empty"
    (field_json "x: !<tag:yaml.org,2002:null> |-"
     = Some {|"!<tag:yaml.org,2002:null> |-"|});
  check "verbatim int block empty"
    (field_json "x: !<tag:yaml.org,2002:int> |-"
     = Some {|"!<tag:yaml.org,2002:int> |-"|});
  check "verbatim int folded block"
    (field_json "x: !<tag:yaml.org,2002:int> >-\n  hello\n  world"
     = Some {|"!<tag:yaml.org,2002:int> >-\nhello\nworld"|});
  (* content lines keep their shape past the two-space dedent *)
  check "verbatim int block two lines"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n  hello\n  world"
     = Some {|"!<tag:yaml.org,2002:int> |-\nhello\nworld"|});
  check "verbatim int block indent four"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n    hello"
     = Some {|"!<tag:yaml.org,2002:int> |-\n  hello"|});
  check "verbatim int block blank interior"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n  hello\n\n  world"
     = Some {|"!<tag:yaml.org,2002:int> |-\nhello\n\nworld"|});
  check "verbatim int block trailing blanks stripped"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n  hello\n\n"
     = Some {|"!<tag:yaml.org,2002:int> |-\nhello"|});
  check "verbatim int block next key kept"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n  hello\ny: 1"
     = Some {|"!<tag:yaml.org,2002:int> |-\nhello"|});
  check "verbatim int block indent one still error"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n hello" = None);
  (* anchored: the literal keeps the anchor text, the anchor
     itself is dropped by the sanitize rewrite *)
  check "anchored verbatim int block"
    (field_json "x: &a !<tag:yaml.org,2002:int> |-\n  hello"
     = Some {|"&a !<tag:yaml.org,2002:int> |-\nhello"|});
  check "anchored verbatim int block alias after"
    (field_json "x: &a !<tag:yaml.org,2002:int> |-\n  hello\ny: *a"
     = None);
  (* known verbatim collection tags on a scalar node recover *)
  check "verbatim seq block hello"
    (field_json "x: !<tag:yaml.org,2002:seq> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:seq> |-\nhello"|});
  check "verbatim set block hello"
    (field_json "x: !<tag:yaml.org,2002:set> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:set> |-\nhello"|});
  check "verbatim map block hello"
    (field_json "x: !<tag:yaml.org,2002:map> |-\n  hello"
     = Some {|"!<tag:yaml.org,2002:map> |-\nhello"|});
  (* unknown verbatim tags recover at top level, error nested *)
  check "unknown verbatim block"
    (field_json "x: !<a:b> |-\n  hello" = Some {|"!<a:b> |-\nhello"|});
  check "unknown verbatim block nested"
    (field_json "x:\n  y: !<a:b> |-\n    hello" = None);
  check "unknown verbatim block seq item"
    (field_json "x:\n  - !<a:b> |-\n    hello" = None);
  check "unknown verbatim no colon block"
    (field_json "x: !<foo> |-\n  hello" = None);
  check "unknown verbatim comment colon block"
    (field_json "x: !<foo> |- # a:b\n  hello"
     = Some {|"!<foo> |- # a:b\nhello"|});
  (* nested known verbatim failure: sanitize cannot reach it *)
  check "verbatim int block nested"
    (field_json "x:\n  y: !<tag:yaml.org,2002:int> |-\n    hello"
     = None);
  check "verbatim int block seq item"
    (field_json "x:\n  - !<tag:yaml.org,2002:int> |-\n    hello"
     = None);
  (* line alone valid: no sanitize, failure stays an error *)
  check "verbatim binary block invalid"
    (field_json "x: !<tag:yaml.org,2002:binary> |-\n  hello!" = None);
  check "shorthand binary comment colon block invalid"
    (field_json "x: !!binary |- # a:b\n  hello!" = None);
  (* shorthand tags reach recovery through a header comment colon *)
  check "shorthand int comment colon block"
    (field_json "x: !!int |- # a:b\n  hello"
     = Some {|"!!int |- # a:b\nhello"|});
  check "shorthand null comment colon block"
    (field_json "x: !!null |- # a:b\n  hello"
     = Some {|"!!null |- # a:b\nhello"|});
  check "shorthand int block no colon still error"
    (field_json "x: !!int |-\n  hello" = None);
  (* an invalid header is invalid alone whatever the tag *)
  check "verbatim int invalid header"
    (field_json "x: !<tag:yaml.org,2002:int> |foo\n  hello"
     = Some {|"!<tag:yaml.org,2002:int> |foo\nhello"|});
  check "untagged invalid header comment colon"
    (field_json "x: |foo # a:b\n  hello"
     = Some {|"|foo # a:b\nhello"|});
  check "untagged invalid header no colon"
    (field_json "x: |foo\n  hello" = None);
  (* resolving content is untouched: no sanitize on success *)
  check "verbatim int block resolves"
    (field_json "x: !<tag:yaml.org,2002:int> |-\n  12" = Some "12");
  check "verbatim str block content"
    (field_json "x: !<tag:yaml.org,2002:str> |-\n  hello"
     = Some {|"hello"|});
  check "verbatim binary block resolves"
    (field_json "x: !<tag:yaml.org,2002:binary> |-\n  aGk="
     = Some "null");
  check "verbatim null block tilde"
    (field_json "x: !<tag:yaml.org,2002:null> |-\n  ~" = Some "null");
  check "bang block content" (field_json "x: ! |-\n  hello" = Some {|"hello"|});
  check "untagged block content"
    (field_json "x: |-\n  hello" = Some {|"hello"|});
  print_endline "par740 ok"

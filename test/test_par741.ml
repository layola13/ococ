(* par741: YAML verbatim-tag flow collection sanitize recovery
   (par740 residual). Frontmatter is gray-matter 4.0.3 over
   js-yaml 3.15.2 (core/src/config/markdown.ts; bun.lock pins
   both). When the whole frontmatter fails to parse,
   markdown.ts sanitize rewrites a top-level simple-key line
   whose value contains a colon and which is invalid YAML on
   its own as a block scalar holding the literal value, with
   the following lines unchanged. A verbatim tag supplies the
   colon and keeps the value from starting with [ or { (which
   sanitize would leave alone), so a verbatim tag on a flow
   collection that fails -- a scalar tag's kind mismatch, a
   collection tag's failed resolve, an unknown tag, invalid
   flow syntax or trailing junk -- recovers as the literal
   line, plus any following blank or indented lines dedented
   by the two spaces sanitize inserts, trailing blanks
   stripped by its |-; a following line indented by one
   leaves a stray line and stays an error. An unclosed flow
   first line is invalid on its own, so a failing multi-line
   or unclosed verbatim flow recovers the same way (the next
   top-level key is preserved), while a multi-line flow that
   resolves is untouched. Nested occurrences never reach
   sanitize: an unknown verbatim tag on a nested flow
   collection is a plain parse error, as a known one already
   was. The sanitize rewrite drops anchors, including any
   defined inside the flow collection.
   Before this, a verbatim collection tag failing on a flow
   collection and any verbatim tag on a multi-line flow
   collection made the whole frontmatter unparseable, and an
   unknown verbatim tag on a nested flow collection silently
   kept the literal text (or the collection, multi-line).
   Residual, not this section: following-line sanitize
   recovery, shorthand collection-tag and other non-verbatim
   flow sanitize recovery, a valid multi-line verbatim flow
   in a document failing elsewhere (sanitize rewrites its
   first line blindly), and alias+tag rendering. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par741: " ^ name)

(* The JSON form of frontmatter field [x] (or [y]), or None when
   the whole frontmatter is unparseable. *)
let field_json name body =
  match
    Instructions.parse_markdown ("---\nname: n\n" ^ body ^ "\n---\nB\n")
  with
  | Some (frontmatter, _) -> (
      match List.assoc_opt name frontmatter.Instructions.fields with
      | Some parsed -> Some (Json.to_string (Instructions.yaml_to_json parsed))
      | None -> None)
  | None -> None

let x body = field_json "x" body
let y body = field_json "y" body

let () =
  (* known verbatim collection tags failing on a flow collection *)
  check "verbatim seq flow map"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1}"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1}"|});
  check "verbatim set flow seq"
    (x "x: !<tag:yaml.org,2002:set> [1]"
     = Some {|"!<tag:yaml.org,2002:set> [1]"|});
  check "verbatim set flow map"
    (x "x: !<tag:yaml.org,2002:set> {a: 1}"
     = Some {|"!<tag:yaml.org,2002:set> {a: 1}"|});
  check "verbatim omap duplicate"
    (x "x: !<tag:yaml.org,2002:omap> [{a: 1}, {a: 2}]"
     = Some {|"!<tag:yaml.org,2002:omap> [{a: 1}, {a: 2}]"|});
  check "verbatim omap scalar item"
    (x "x: !<tag:yaml.org,2002:omap> [a]"
     = Some {|"!<tag:yaml.org,2002:omap> [a]"|});
  check "verbatim omap flow map"
    (x "x: !<tag:yaml.org,2002:omap> {a: 1}"
     = Some {|"!<tag:yaml.org,2002:omap> {a: 1}"|});
  check "verbatim pairs flow map"
    (x "x: !<tag:yaml.org,2002:pairs> {a: 1}"
     = Some {|"!<tag:yaml.org,2002:pairs> {a: 1}"|});
  (* invalid flow syntax and trailing junk under a verbatim tag *)
  check "verbatim seq invalid flow"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1, b}"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1, b}"|});
  check "verbatim seq mismatched flow"
    (x "x: !<tag:yaml.org,2002:seq> [1}"
     = Some {|"!<tag:yaml.org,2002:seq> [1}"|});
  check "verbatim seq trailing junk"
    (x "x: !<tag:yaml.org,2002:seq> [1] junk"
     = Some {|"!<tag:yaml.org,2002:seq> [1] junk"|});
  check "verbatim int trailing junk"
    (x "x: !<tag:yaml.org,2002:int> [1] junk"
     = Some {|"!<tag:yaml.org,2002:int> [1] junk"|});
  (* unknown verbatim tags on a flow collection *)
  check "unknown verbatim flow seq"
    (x "x: !<a:b> [1, 2]" = Some {|"!<a:b> [1, 2]"|});
  check "unknown verbatim flow map"
    (x "x: !<a:b> {a: 1}" = Some {|"!<a:b> {a: 1}"|});
  check "unknown verbatim no colon flow" (x "x: !<foo> [1]" = None);
  check "unknown verbatim comment colon flow"
    (x "x: !<foo> [1] # a:b" = Some {|"!<foo> [1] # a:b"|});
  (* anchors are dropped by the sanitize rewrite *)
  check "anchored verbatim seq flow map"
    (x "x: &a !<tag:yaml.org,2002:seq> {a: 1}"
     = Some {|"&a !<tag:yaml.org,2002:seq> {a: 1}"|});
  check "anchored verbatim seq alias after"
    (x "x: &a !<tag:yaml.org,2002:seq> {a: 1}\ny: *a" = None);
  check "tag anchor verbatim seq alias after"
    (x "x: !<tag:yaml.org,2002:seq> &a {a: 1}\ny: *a" = None);
  check "inner anchor alias after"
    (x "x: !<tag:yaml.org,2002:int> [&a 1]\ny: *a" = None);
  check "anchored unknown verbatim alias after"
    (x "x: &a !<a:b> [1]\ny: *a" = None);
  (* following indented lines join the literal, dedented by two *)
  check "verbatim seq flow map extra line"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1}\n  extra"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1}\nextra"|});
  check "verbatim seq flow map indent four extra"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1}\n    extra"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1}\n  extra"|});
  check "verbatim seq flow map indent one extra"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1}\n extra" = None);
  check "verbatim seq flow map next key kept"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1}\ny: 1"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1}"|});
  (* multi-line flow: the first line alone is invalid *)
  check "verbatim int flow multiline"
    (x "x: !<tag:yaml.org,2002:int> [1,\n  2]"
     = Some {|"!<tag:yaml.org,2002:int> [1,\n2]"|});
  check "unknown verbatim flow multiline"
    (x "x: !<a:b> [1,\n  2]" = Some {|"!<a:b> [1,\n2]"|});
  check "verbatim seq flow map multiline"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1,\n  b: 2}"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1,\nb: 2}"|});
  check "verbatim set flow multiline"
    (x "x: !<tag:yaml.org,2002:set> [1,\n  2]"
     = Some {|"!<tag:yaml.org,2002:set> [1,\n2]"|});
  check "verbatim int flow multiline indent four"
    (x "x: !<tag:yaml.org,2002:int> [1,\n    2]"
     = Some {|"!<tag:yaml.org,2002:int> [1,\n  2]"|});
  check "verbatim int flow multiline blank interior"
    (x "x: !<tag:yaml.org,2002:int> [1,\n\n  2]"
     = Some {|"!<tag:yaml.org,2002:int> [1,\n\n2]"|});
  check "verbatim int flow multiline trailing blank"
    (x "x: !<tag:yaml.org,2002:int> [1,\n  2]\n"
     = Some {|"!<tag:yaml.org,2002:int> [1,\n2]"|});
  check "verbatim int flow multiline extra line"
    (x "x: !<tag:yaml.org,2002:int> [1,\n  2]\n  extra"
     = Some {|"!<tag:yaml.org,2002:int> [1,\n2]\nextra"|});
  check "verbatim int flow multiline indent one"
    (x "x: !<tag:yaml.org,2002:int> [1,\n 2]" = None);
  check "verbatim int flow multiline indent zero"
    (x "x: !<tag:yaml.org,2002:int> [1,\n2]" = None);
  check "verbatim seq flow invalid multiline"
    (x "x: !<tag:yaml.org,2002:seq> [{a: 1, b},\n  2]"
     = Some {|"!<tag:yaml.org,2002:seq> [{a: 1, b},\n2]"|});
  (* unclosed flow: the next top-level key survives *)
  check "verbatim int flow unclosed next key"
    (x "x: !<tag:yaml.org,2002:int> [1,\ny: 1"
     = Some {|"!<tag:yaml.org,2002:int> [1,"|});
  check "verbatim int flow unclosed next key value"
    (y "x: !<tag:yaml.org,2002:int> [1,\ny: 1" = Some "1");
  check "verbatim seq flow unclosed next key"
    (x "x: !<tag:yaml.org,2002:seq> {a: 1,\ny: 1"
     = Some {|"!<tag:yaml.org,2002:seq> {a: 1,"|});
  check "unknown verbatim flow unclosed next key"
    (x "x: !<a:b> [1,\ny: 1" = Some {|"!<a:b> [1,"|});
  check "verbatim int flow unclosed indented"
    (x "x: !<tag:yaml.org,2002:int> [1,\n  2\ny: 1"
     = Some {|"!<tag:yaml.org,2002:int> [1,\n2"|});
  (* nested occurrences: sanitize cannot reach them *)
  check "verbatim seq flow map nested"
    (x "x:\n  y: !<tag:yaml.org,2002:seq> {a: 1}" = None);
  check "verbatim seq flow map seq item"
    (x "x:\n  - !<tag:yaml.org,2002:seq> {a: 1}" = None);
  check "unknown verbatim flow nested"
    (x "x:\n  y: !<a:b> [1]" = None);
  check "unknown verbatim flow seq item" (x "x:\n  - !<a:b> [1]" = None);
  check "unknown verbatim flow multiline nested"
    (x "x:\n  y: !<a:b> [1,\n    2]" = None);
  check "verbatim int flow multiline nested"
    (x "x:\n  y: !<tag:yaml.org,2002:int> [1,\n    2]" = None);
  check "unknown verbatim inside flow" (x "x: [!<a:b> 1]" = None);
  check "verbatim seq inside flow"
    (x "x: [!<tag:yaml.org,2002:seq> {a: 1}]" = None);
  check "dashed key no sanitize"
    (x "my-key: !<tag:yaml.org,2002:seq> {a: 1}\nx: 1" = None);
  check "dashed key unknown verbatim no sanitize"
    (x "my-key: !<a:b> [1]\nx: 1" = None);
  (* resolving flow collections are untouched *)
  check "verbatim seq flow resolves"
    (x "x: !<tag:yaml.org,2002:seq> [1, 2]" = Some "[1,2]");
  check "verbatim seq flow multiline resolves"
    (x "x: !<tag:yaml.org,2002:seq> [1,\n  2]" = Some "[1,2]");
  check "verbatim seq flow indent zero resolves"
    (x "x: !<tag:yaml.org,2002:seq> [1,\n2]" = Some "[1,2]");
  check "verbatim map flow seq resolves"
    (x "x: !<tag:yaml.org,2002:map> [1]" = Some "[1]");
  check "verbatim set flow resolves"
    (x "x: !<tag:yaml.org,2002:set> {a: null}" = Some {|{"a":null}|});
  check "verbatim pairs repeats resolve"
    (x "x: !<tag:yaml.org,2002:pairs> [{a: 1}, {a: 2}]"
     = Some {|[{"a":1},{"a":2}]|});
  check "verbatim seq flow comment resolves"
    (x "x: !<tag:yaml.org,2002:seq> [1] # hi" = Some "[1]");
  check "anchored verbatim seq alias resolves"
    (y "x: &a !<tag:yaml.org,2002:seq> [1]\ny: *a" = Some "[1]");
  (* a valid closed line alone is not rewritten for a stray
     indented line, but a valid multi-line flow whose first
     line alone is invalid is *)
  check "verbatim seq flow valid extra line"
    (x "x: !<tag:yaml.org,2002:seq> [1]\n  extra" = None);
  check "verbatim seq flow multiline valid extra line"
    (x "x: !<tag:yaml.org,2002:seq> [1,\n  2]\n  extra"
     = Some {|"!<tag:yaml.org,2002:seq> [1,\n2]\nextra"|});
  print_endline "par741 ok"

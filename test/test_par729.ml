(* par729: YAML scalar explicit tags on collections in frontmatter
   (GAP-AUDIT Remaining B, YAML edges; par728 residual).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). The js-yaml
   loader rejects a node whose kind does not match the explicit
   tag's kind ("unacceptable node kind for !<...> tag"), so a
   scalar tag (str/int/float/bool/null/timestamp/binary) on a
   sequence or mapping node is a parse error, not the collection
   kept as-is and not the flow text as a string.
   markdown.ts then retries through sanitize: a top-level
   simple-key line whose value contains a colon is rewritten as
   a block scalar, so x: !!int {a: b} recovers as the literal
   string, while x: !!str [1, 2] (no colon in the value) stays
   unparseable. Nested or indented occurrences never reach
   sanitize and stay errors.
   Before this, !!str [1, 2] read as the string "[1, 2]",
   !!int/!!bool/!!float on a collection kept the collection,
   and !!null/!!binary on a collection read as null/Buffer. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par729: " ^ name)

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
  (* scalar tag on a flow collection, no colon: parse error *)
  check "str flow seq" (field_json "x: !!str [1, 2]" = None);
  check "str empty seq" (field_json "x: !!str []" = None);
  check "int flow seq" (field_json "x: !!int [1, 2]" = None);
  check "bool flow seq" (field_json "x: !!bool [true]" = None);
  check "float flow seq" (field_json "x: !!float [1.5]" = None);
  check "null flow seq" (field_json "x: !!null [1]" = None);
  check "binary flow seq" (field_json "x: !!binary [1]" = None);
  check "timestamp flow seq" (field_json "x: !!timestamp [1]" = None);
  (* colon in the value: sanitize recovers the literal text *)
  check "int flow map sanitize"
    (field_json "x: !!int {a: b}" = Some {|"!!int {a: b}"|});
  check "str flow map sanitize"
    (field_json "x: !!str {a: b}" = Some {|"!!str {a: b}"|});
  check "str seq of map sanitize"
    (field_json "x: !!str [{a: b}]" = Some {|"!!str [{a: b}]"|});
  check "verbatim str seq sanitize"
    (field_json "x: !<tag:yaml.org,2002:str> [1, 2]"
     = Some {|"!<tag:yaml.org,2002:str> [1, 2]"|});
  (* a dashed key is outside the sanitize entry pattern *)
  check "dashed key no sanitize"
    (field_json "my-key: !!int {a: b}\nx: 1" = None);
  (* block collections under a scalar tag: parse error *)
  check "str block seq" (field_json "x: !!str\n  - 1\n  - 2" = None);
  check "int block map" (field_json "x: !!int\n  a: b" = None);
  check "null block seq" (field_json "x: !!null\n  - 1" = None);
  (* nested occurrences: parse error, no sanitize *)
  check "nested in seq" (field_json "x: [!!str [1, 2]]" = None);
  check "nested in map" (field_json "x: {y: !!int [1]}" = None);
  check "nested indented map"
    (field_json "x:\n  y: !!int {a: b}" = None);
  check "nested seq item"
    (field_json "x:\n  - !!int {a: b}" = None);
  (* scalar tags on scalars are unchanged *)
  check "str scalar" (field_json "x: !!str 12" = Some {|"12"|});
  check "str empty" (field_json "x: !!str" = Some {|""|});
  check "int scalar" (field_json "x: !!int 12" = Some "12");
  check "bool scalar" (field_json "x: !!bool true" = Some "true");
  check "null empty" (field_json "x: !!null" = Some "null");
  check "null tilde" (field_json "x: !!null ~" = Some "null");
  (* untagged and collection-tagged collections are unchanged *)
  check "plain list" (field_json "x: [1, 2]" = Some "[1,2]");
  check "seq tag list" (field_json "x: !!seq [1, 2]" = Some "[1,2]");
  check "map tag map" (field_json "x: !!map {a: 1}" = Some {|{"a":1}|});
  check "anchored flow seq item"
    (field_json "x:\n  - &a {a: 1}\n  - *a"
     = Some {|[{"a":1},{"a":1}]|});
  check "tagged flow seq item"
    (field_json "x:\n  - !!seq [1]" = Some "[[1]]");
  print_endline "par729 ok"

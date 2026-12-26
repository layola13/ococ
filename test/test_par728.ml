(* par728: YAML collection explicit tags in frontmatter
   (GAP-AUDIT Remaining B, YAML edges: set/omap tags).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both), whose
   default schema carries the seq/map/set/omap/pairs types.
   Their resolve runs on the constructed data whatever node kind
   carried the tag, and a failed resolve is a parse error:
   - !!set keeps a mapping whose values are all null (an empty
     node constructs {}), anything else errors;
   - !!omap keeps a sequence of single-key mappings with no
     repeated key, !!pairs allows repeats (empty node -> []);
   - !!seq/!!map on an empty node construct []/{}; !!map keeps
     any object, an array included.
   Before this, set/omap/pairs dropped to YOther (JSON null,
   losing the data) and an empty !!seq/!!map node was a parse
   error; a tag that failed to resolve on a block node or
   nested in a flow collection also leaked through as a null
   field instead of failing the frontmatter. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par728: " ^ name)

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
  (* !!set: flow, block, empty, verbatim *)
  check "set flow"
    (field_json "x: !!set {a: null, b: null}" = Some {|{"a":null,"b":null}|});
  check "set block"
    (field_json "x: !!set\n  a: null\n  b:" = Some {|{"a":null,"b":null}|});
  check "set empty node" (field_json "x: !!set" = Some "{}");
  check "set null scalar" (field_json "x: !!set ~" = Some "{}");
  check "set verbatim"
    (field_json "x: !<tag:yaml.org,2002:set> {a: null}"
     = Some {|{"a":null}|});
  check "set array of nulls stays array"
    (field_json "x: !!set [null, null]" = Some "[null,null]");
  (* !!set failures are parse errors, not null fields *)
  check "set non-null value flow" (field_json "x: !!set {a: 1}" = None);
  check "set non-null value block"
    (field_json "x: !!set\n  a: 1" = None);
  check "set scalar" (field_json "x: !!set hello" = None);
  check "set nested in flow" (field_json "x: {y: !!set {a: 1}}" = None);
  check "set nested in sequence"
    (field_json "x: [!!set {a: 1}]" = None);
  (* !!omap / !!pairs *)
  check "omap flow"
    (field_json "x: !!omap [{a: 1}, {b: 2}]" = Some {|[{"a":1},{"b":2}]|});
  check "omap block"
    (field_json "x: !!omap\n  - a: 1\n  - b: 2"
     = Some {|[{"a":1},{"b":2}]|});
  check "omap empty node" (field_json "x: !!omap" = Some "[]");
  check "pairs empty node" (field_json "x: !!pairs" = Some "[]");
  check "pairs repeated key"
    (field_json "x: !!pairs [{a: 1}, {a: 2}]" = Some {|[{"a":1},{"a":2}]|});
  check "omap repeated key errors"
    (field_json "x: !!omap [{a: 1}, {a: 2}]" = None);
  check "omap two-key item errors"
    (field_json "x: !!omap [{a: 1, b: 2}]" = None);
  check "omap empty item errors" (field_json "x: !!omap [{}]" = None);
  check "omap scalar item errors" (field_json "x: !!omap [a]" = None);
  check "omap mapping errors" (field_json "x: !!omap {a: 1}" = None);
  check "pairs block repeated key"
    (field_json "x: !!pairs\n  - a: 1\n  - a: 2"
     = Some {|[{"a":1},{"a":2}]|});
  (* !!seq / !!map empty node and object keeping *)
  check "seq empty node" (field_json "x: !!seq" = Some "[]");
  check "map empty node" (field_json "x: !!map" = Some "{}");
  check "seq null scalar" (field_json "x: !!seq ~" = Some "[]");
  check "map array stays array" (field_json "x: !!map [1, 2]" = Some "[1,2]");
  check "seq mapping errors" (field_json "x: !!seq {a: 1}" = None);
  check "seq block mapping errors"
    (field_json "x: !!seq\n  a: 1" = None);
  check "map scalar errors" (field_json "x: !!map hello" = None);
  (* untagged collections are unchanged *)
  check "plain map" (field_json "x: {a: 1}" = Some {|{"a":1}|});
  check "plain list" (field_json "x: [1, 2]" = Some "[1,2]");
  print_endline "par728 ok"

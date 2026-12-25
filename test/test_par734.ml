(* par734: YAML flow plain scalar colon in frontmatter
   (par727-733 residual). Checking the !!bool / !!null /
   !!timestamp explicit-tag resolve across plain, quoted, flow
   and block paths: bool and null already resolve on the scalar
   text in every path (their valid spellings are exactly the
   ones the untagged plain resolution produces, and quoted,
   block and flow-quoted text reaches the same check), and so
   does a block or quoted timestamp. The gap is the flow plain
   scalar itself: js-yaml's readPlainScalar only ends a plain
   scalar at a colon followed by a blank or a flow indicator,
   so a timestamp with a time of day is one scalar inside a
   flow collection, tagged or not, and the explicit
   !!timestamp tag then resolves it as a Date (par727
   normalization included). A colon followed by a space still
   ends the scalar, so [!!bool true:foo] is the scalar
   "true:foo" and fails the bool resolve, while a colon-space
   inside a would-be timestamp stays unparseable.
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both).
   Before this, the flow plain reader stopped at every colon,
   so [!!timestamp 2020-01-01T10:00:00Z], the untagged form,
   {y: !!timestamp 2020-01-01T10:00:00Z}, a sexagesimal
   [!!int 1:30] and a plain [http://example.com] were all
   unparseable frontmatter.
   Not dual-serve rechecked: the colon rule is js-yaml's plain
   scalar scanning, applied through the par727 timestamp and
   par730 explicit-tag paths. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par734: " ^ name)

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
  (* a timestamp with a time of day is one flow plain scalar *)
  check "flow seq tagged timestamp"
    (field_json "x: [!!timestamp 2020-01-01T10:00:00Z]"
     = Some {|["2020-01-01T10:00:00.000Z"]|});
  check "flow seq untagged timestamp"
    (field_json "x: [2020-01-01T10:00:00Z]"
     = Some {|["2020-01-01T10:00:00.000Z"]|});
  check "flow map tagged timestamp"
    (field_json "x: {y: !!timestamp 2020-01-01T10:00:00Z}"
     = Some {|{"y":"2020-01-01T10:00:00.000Z"}|});
  check "flow timestamp offset normalized"
    (field_json "x: [!!timestamp 2020-01-01T10:00:00+05:00]"
     = Some {|["2020-01-01T05:00:00.000Z"]|});
  check "flow timestamp fraction and offset"
    (field_json "x: [!!timestamp 2020-01-01T10:00:00.5+05:30]"
     = Some {|["2020-01-01T04:30:00.500Z"]|});
  check "flow timestamp space separator"
    (field_json "x: [2020-01-01 10:00:00, true]"
     = Some {|["2020-01-01T10:00:00.000Z",true]|});
  check "nested flow timestamp"
    (field_json "x: [[!!timestamp 2020-01-01T10:00:00Z]]"
     = Some {|[["2020-01-01T10:00:00.000Z"]]|});
  check "anchored flow timestamp"
    (field_json "x: [!!timestamp &a 2020-01-01T10:00:00Z, *a]"
     = Some {|["2020-01-01T10:00:00.000Z","2020-01-01T10:00:00.000Z"]|});
  check "verbatim flow timestamp"
    (field_json
       "x: [!<tag:yaml.org,2002:timestamp> 2020-01-01T10:00:00Z]"
     = Some {|["2020-01-01T10:00:00.000Z"]|});
  check "flow quoted timestamp"
    (field_json "x: [!!timestamp \"2020-01-01T10:00:00Z\"]"
     = Some {|["2020-01-01T10:00:00.000Z"]|});
  (* other colon-bearing flow plain scalars resolve as before,
     now that the scalar is read whole *)
  check "flow sexagesimal int"
    (field_json "x: [!!int 1:30]" = Some "[90]");
  check "flow sexagesimal float"
    (field_json "x: [!!float 1:30.5]" = Some "[90.5]");
  check "flow sexagesimal untagged"
    (field_json "x: [1:30]" = Some "[90]");
  check "flow plain url"
    (field_json "x: [http://example.com]"
     = Some {|["http://example.com"]|});
  check "flow map plain colon value"
    (field_json "x: {y: a:b}" = Some {|{"y":"a:b"}|});
  (* a colon followed by a space still ends the scalar, and a
     colon glued to other text makes the whole scalar fail the
     explicit-tag resolve *)
  check "flow bool colon text still error"
    (field_json "x: [!!bool true:foo]" = None);
  check "flow null colon text still error"
    (field_json "x: [!!null null:foo]" = None);
  check "flow timestamp colon space still error"
    (field_json "x: [2020-01-01T10: 00:00]" = None);
  check "flow timestamp without seconds still error"
    (field_json "x: [!!timestamp 2020-01-01T10:00]" = None);
  (* !!bool and !!null resolve on the scalar text in flow,
     quoted and block paths, unchanged *)
  check "flow bool and null"
    (field_json "x: [!!bool true, !!null ~, !!bool \"false\", !!null \"null\"]"
     = Some "[true,null,false,null]");
  check "flow bool yes still error"
    (field_json "x: [!!bool yes]" = None);
  check "flow empty nodes"
    (field_json "x: [!!null, 1]" = Some "[null,1]");
  check "flow bool empty node still error"
    (field_json "x: [!!bool]" = None);
  check "block strip bool"
    (field_json "x: !!bool |-\n  true" = Some "true");
  check "block clip bool still error"
    (field_json "x: !!bool |\n  true" = None);
  check "block strip null"
    (field_json "x: !!null |-\n  ~" = Some "null");
  check "block strip timestamp"
    (field_json "x: !!timestamp |-\n  2020-01-01T10:00:00Z"
     = Some {|"2020-01-01T10:00:00.000Z"|});
  (* top-level and mapping behaviour is unchanged *)
  check "top timestamp"
    (field_json "x: !!timestamp 2020-01-01T10:00:00+05:00"
     = Some {|"2020-01-01T05:00:00.000Z"|});
  check "flow map plain entry"
    (field_json "x: {y: 1}" = Some {|{"y":1}|});
  check "flow int hex still error for float"
    (field_json "x: [!!float 0x10]" = None);
  print_endline "par734 ok"

(* par730: YAML scalar explicit tags on mismatched scalars and
   the non-specific tag in frontmatter (par729 residual).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). The js-yaml
   loader runs the explicit tag type's resolve on the scalar
   text and throws "cannot resolve a node with !<...> explicit
   tag" when it does not match, whatever the text would resolve
   as untagged: !!null hello, !!int true, !!bool 1 and an empty
   !!int node are parse errors, not the untagged value kept.
   markdown.ts then retries through sanitize: a top-level
   simple-key line whose value contains a colon recovers as the
   literal text, so x: !!null hello: world is that string,
   while x: !!null hello (no colon) stays unparseable. Nested
   or indented occurrences never reach sanitize.
   The non-specific tag ! resolves by node kind: a scalar is a
   string keeping its raw text (! 123, ! ~), a collection keeps
   its kind. Before this, ! 123 read as the number 123,
   !!null hello as null, !!int true as true and !!bool 1 as 1. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par730: " ^ name)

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
  (* !!null only resolves null text *)
  check "null hello" (field_json "x: !!null hello" = None);
  check "null number" (field_json "x: !!null 123" = None);
  check "null bool" (field_json "x: !!null true" = None);
  check "null quoted hello" (field_json "x: !!null \"hello\"" = None);
  check "null quoted tilde" (field_json "x: !!null \"~\"" = Some "null");
  (* an empty string is not null text (par735) *)
  check "null quoted empty" (field_json "x: !!null \"\"" = None);
  check "null empty" (field_json "x: !!null" = Some "null");
  check "null tilde" (field_json "x: !!null ~" = Some "null");
  (* !!int / !!float only resolve numeric text of their kind *)
  check "int bool" (field_json "x: !!int true" = None);
  check "int hello" (field_json "x: !!int hello" = None);
  check "int float text" (field_json "x: !!int 1.5" = None);
  check "int quoted float" (field_json "x: !!int \"1.5\"" = None);
  check "int exponent" (field_json "x: !!int \"1e3\"" = None);
  check "int inf" (field_json "x: !!int .inf" = None);
  check "int empty" (field_json "x: !!int" = None);
  check "int null" (field_json "x: !!int ~" = None);
  check "int date" (field_json "x: !!int 2020-01-01" = None);
  check "int scalar" (field_json "x: !!int 12" = Some "12");
  check "int quoted" (field_json "x: !!int \"12\"" = Some "12");
  check "int hex" (field_json "x: !!int 0x1e" = Some "30");
  check "float bool" (field_json "x: !!float true" = None);
  check "float empty" (field_json "x: !!float" = None);
  check "float int text" (field_json "x: !!float 12" = Some "12");
  check "float scalar" (field_json "x: !!float 1.5" = Some "1.5");
  (* !!bool only resolves boolean text *)
  check "bool number" (field_json "x: !!bool 1" = None);
  check "bool hello" (field_json "x: !!bool hello" = None);
  check "bool empty" (field_json "x: !!bool" = None);
  check "bool null" (field_json "x: !!bool ~" = None);
  check "bool scalar" (field_json "x: !!bool true" = Some "true");
  check "bool quoted" (field_json "x: !!bool \"false\"" = Some "false");
  (* !!timestamp mismatch stays an error *)
  check "timestamp number" (field_json "x: !!timestamp 123" = None);
  check "timestamp empty" (field_json "x: !!timestamp" = None);
  (* colon in the value: sanitize recovers the literal text *)
  check "null colon sanitize"
    (field_json "x: !!null hello: world"
     = Some {|"!!null hello: world"|});
  check "int colon sanitize"
    (field_json "x: !!int true: yes" = Some {|"!!int true: yes"|});
  check "verbatim int bool sanitize"
    (field_json "x: !<tag:yaml.org,2002:int> true"
     = Some {|"!<tag:yaml.org,2002:int> true"|});
  (* nested or indented mismatches: parse error, no sanitize *)
  check "nested in seq" (field_json "x: [!!int true]" = None);
  check "nested in map" (field_json "x: {y: !!null hello}" = None);
  check "nested indented map"
    (field_json "x:\n  y: !!null hello: world" = None);
  check "nested seq item"
    (field_json "x:\n  - !!bool 1" = None);
  (* non-specific tag: scalar is a string, collection keeps kind *)
  check "bang number" (field_json "x: ! 123" = Some {|"123"|});
  check "bang float raw" (field_json "x: ! 1.50" = Some {|"1.50"|});
  check "bang bool" (field_json "x: ! true" = Some {|"true"|});
  check "bang tilde" (field_json "x: ! ~" = Some {|"~"|});
  check "bang hello" (field_json "x: ! hello" = Some {|"hello"|});
  check "bang empty" (field_json "x: !" = Some {|""|});
  check "bang seq" (field_json "x: ! [1, 2]" = Some "[1,2]");
  check "bang map" (field_json "x: ! {a: 1}" = Some {|{"a":1}|});
  check "bang block seq"
    (field_json "x: !\n  - 1\n  - 2" = Some "[1,2]");
  check "bang nested in seq"
    (field_json "x: [! 123, ! true]" = Some {|["123","true"]|});
  (* par727-729 behaviour is unchanged *)
  check "str flow seq still error" (field_json "x: !!str [1, 2]" = None);
  check "int flow map sanitize"
    (field_json "x: !!int {a: b}" = Some {|"!!int {a: b}"|});
  check "set flow"
    (field_json "x: !!set {a: null}" = Some {|{"a":null}|});
  check "seq empty node" (field_json "x: !!seq" = Some "[]");
  print_endline "par730 ok"

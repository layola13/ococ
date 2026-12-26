(* par732: YAML plain !!int resolve on the scalar text in
   frontmatter (par730 residual).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). The js-yaml
   loader runs the explicit tag type's resolve on the scalar
   text, plain or quoted alike (par730), so !!int 1.0 and
   !!int 1e3 are the explicit-tag parse error even though the
   untagged plain scalar is the integer-valued number 1 / 1000:
   the int type resolves decimal, hex, binary, octal and
   sexagesimal integer text, not float or exponent text.
   markdown.ts then retries through sanitize: a top-level
   simple-key line whose value contains a colon recovers as the
   literal text, so x: !!int 1:30.0 is that string, while
   x: !!int 1.0 (no colon) stays unparseable. Nested or indented
   occurrences never reach sanitize.
   Before this, a plain scalar was resolved untagged first and
   only its numeric value checked, so !!int 1.0 read as 1 and
   !!int 1e3 as 1000; the quoted forms already errored.
   Not dual-serve rechecked: the resolve rule is js-yaml's int
   type semantics, applied through the par730 explicit-tag
   error path, as with !!binary in par731. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par732: " ^ name)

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
  (* plain float / exponent text does not resolve as int *)
  check "plain 1.0" (field_json "x: !!int 1.0" = None);
  check "plain 2.00" (field_json "x: !!int 2.00" = None);
  check "plain -1.0" (field_json "x: !!int -1.0" = None);
  check "plain +1.0" (field_json "x: !!int +1.0" = None);
  check "plain 1e3" (field_json "x: !!int 1e3" = None);
  check "plain 1E3" (field_json "x: !!int 1E3" = None);
  check "plain 1e+3" (field_json "x: !!int 1e+3" = None);
  check "plain 10e-1" (field_json "x: !!int 10e-1" = None);
  check "plain trailing comment" (field_json "x: !!int 1.0 # hi" = None);
  check "verbatim plain 1.0"
    (field_json "x: !<tag:yaml.org,2002:int> 1.0"
     = Some {|"!<tag:yaml.org,2002:int> 1.0"|});
  (* integer text still resolves, in every integer form *)
  check "plain decimal" (field_json "x: !!int 12" = Some "12");
  check "plain negative" (field_json "x: !!int -12" = Some "-12");
  check "plain plus" (field_json "x: !!int +12" = Some "12");
  check "plain zero" (field_json "x: !!int 0" = Some "0");
  check "plain underscores" (field_json "x: !!int 1_000" = Some "1000");
  check "plain hex" (field_json "x: !!int 0x1e" = Some "30");
  check "plain hex exponent letter"
    (field_json "x: !!int 0x1e3" = Some "483");
  check "plain binary" (field_json "x: !!int 0b101" = Some "5");
  check "plain octal" (field_json "x: !!int 010" = Some "8");
  check "plain trailing comment ok"
    (field_json "x: !!int 12 # hi" = Some "12");
  check "anchored plain 1.0" (field_json "x: &a !!int 1.0" = None);
  check "anchored plain ok" (field_json "x: !!int &a 12" = Some "12");
  (* colon in the value: sanitize recovers the literal text *)
  check "sexagesimal float sanitize"
    (field_json "x: !!int 1:30.0" = Some {|"!!int 1:30.0"|});
  check "comment colon sanitize"
    (field_json "x: !!int 1.0 # a: b" = Some {|"!!int 1.0 # a: b"|});
  (* nested or indented mismatches: parse error, no sanitize *)
  check "nested in seq" (field_json "x: [!!int 1.0]" = None);
  check "nested exponent in seq" (field_json "x: [!!int 1e3]" = None);
  check "nested in map" (field_json "x: {y: !!int 1.0}" = None);
  check "nested indented map"
    (field_json "x:\n  y: !!int 1.0" = None);
  check "nested seq item" (field_json "x:\n  - !!int 1e3" = None);
  check "nested ok in seq"
    (field_json "x: [!!int 12, !!int 0x1e]" = Some "[12,30]");
  check "nested ok in map"
    (field_json "x: {y: !!int 12}" = Some {|{"y":12}|});
  check "nested anchored plain 1.0"
    (field_json "x: [!!int &a 1.0]" = None);
  check "nested anchored plain ok"
    (field_json "x: [!!int &a 12, *a]" = Some "[12,12]");
  (* untagged and other-tag behaviour is unchanged *)
  check "untagged 1.0" (field_json "x: 1.0" = Some "1");
  check "untagged 1e3" (field_json "x: 1e3" = Some "1000");
  check "float plain 1.0" (field_json "x: !!float 1.0" = Some "1");
  check "int quoted float still error"
    (field_json "x: !!int \"1.0\"" = None);
  check "int bool still error" (field_json "x: !!int true" = None);
  check "binary plain still resolves"
    (field_json "x: !!binary aGk=" = Some "null");
  print_endline "par732 ok"

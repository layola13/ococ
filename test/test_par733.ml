(* par733: YAML plain/quoted !!float resolve on the scalar text
   in frontmatter (par732 residual).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). The js-yaml
   loader runs the explicit tag type's resolve on the scalar
   text, plain or quoted alike (par730), and the float type
   resolves decimal float text only: it does not recognise the
   0x/0b prefixes the int type does, and it constructs a
   leading-zero integer as decimal, so !!float 0x10 and
   !!float 0b101 are the explicit-tag parse error while
   !!float 010 is 10, not octal 8. markdown.ts then retries
   through sanitize: a top-level simple-key line whose value
   contains a colon recovers as the literal text, so
   x: !!float 0x10: y is that string, while x: !!float 0x10
   (no colon) stays unparseable. Nested or indented occurrences
   never reach sanitize.
   Before this, !!float went through the untagged number rules,
   which accept hex, binary and octal, so !!float 0x10 read as
   16, !!float 0b101 as 5 and !!float 010 as 8, plain, quoted
   and flow-nested alike.
   Not dual-serve rechecked: the resolve rule is js-yaml's float
   type semantics, applied through the par730 explicit-tag
   error path, as with !!int in par732. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par733: " ^ name)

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
  (* hex / binary text does not resolve as float *)
  check "plain hex" (field_json "x: !!float 0x10" = None);
  check "plain binary" (field_json "x: !!float 0b101" = None);
  check "plain negative hex" (field_json "x: !!float -0x10" = None);
  check "plain plus binary" (field_json "x: !!float +0b101" = None);
  check "quoted hex" (field_json "x: !!float \"0x10\"" = None);
  check "quoted binary" (field_json "x: !!float \"0b101\"" = None);
  check "single-quoted hex" (field_json "x: !!float '0x10'" = None);
  check "plain trailing comment" (field_json "x: !!float 0x10 # hi" = None);
  check "verbatim plain hex"
    (field_json "x: !<tag:yaml.org,2002:float> 0x10"
     = Some {|"!<tag:yaml.org,2002:float> 0x10"|});
  check "anchored plain hex" (field_json "x: &a !!float 0x10" = None);
  (* leading zeros construct as decimal, not octal *)
  check "plain leading zero" (field_json "x: !!float 010" = Some "10");
  check "plain negative leading zero"
    (field_json "x: !!float -010" = Some "-10");
  check "plain plus leading zero" (field_json "x: !!float +010" = Some "10");
  check "plain zero eight" (field_json "x: !!float 08" = Some "8");
  check "quoted leading zero" (field_json "x: !!float \"010\"" = Some "10");
  check "plain leading zero comment"
    (field_json "x: !!float 010 # hi" = Some "10");
  check "anchored plain ok" (field_json "x: !!float &a 010" = Some "10");
  (* colon in the value: sanitize recovers the literal text *)
  check "colon value sanitize"
    (field_json "x: !!float 0x10: y" = Some {|"!!float 0x10: y"|});
  check "comment colon sanitize"
    (field_json "x: !!float 0x10 # a: b" = Some {|"!!float 0x10 # a: b"|});
  (* nested or indented mismatches: parse error, no sanitize *)
  check "nested in seq" (field_json "x: [!!float 0x10]" = None);
  check "nested binary in seq" (field_json "x: [!!float 0b101]" = None);
  check "nested in map" (field_json "x: {y: !!float 0x10}" = None);
  check "nested indented map"
    (field_json "x:\n  y: !!float 0x10" = None);
  check "nested seq item" (field_json "x:\n  - !!float 0b101" = None);
  check "nested quoted in seq" (field_json "x: [!!float \"0x10\"]" = None);
  check "nested ok in seq"
    (field_json "x: [!!float 010, !!float 1.5]" = Some "[10,1.5]");
  check "nested ok in map"
    (field_json "x: {y: !!float 010}" = Some {|{"y":10}|});
  check "nested anchored plain hex"
    (field_json "x: [!!float &a 0x10]" = None);
  check "nested anchored plain ok"
    (field_json "x: [!!float &a 010, *a]" = Some "[10,10]");
  (* decimal float text still resolves, in every float form;
     .inf/.nan keep the existing yaml_to_json rendering *)
  check "plain integer" (field_json "x: !!float 12" = Some "12");
  check "plain negative" (field_json "x: !!float -12" = Some "-12");
  check "plain fraction" (field_json "x: !!float 1.5" = Some "1.5");
  check "plain 1.0" (field_json "x: !!float 1.0" = Some "1");
  check "plain exponent" (field_json "x: !!float 1e3" = Some "1000");
  check "plain leading dot" (field_json "x: !!float .5" = Some "0.5");
  check "plain trailing dot" (field_json "x: !!float 5." = Some "5");
  check "plain inf" (field_json "x: !!float .inf" = Some "inf");
  check "plain negative inf" (field_json "x: !!float -.inf" = Some "-inf");
  check "plain plus inf" (field_json "x: !!float +.inf" = Some "inf");
  check "plain nan" (field_json "x: !!float .nan" = Some "nan");
  check "quoted inf" (field_json "x: !!float \".inf\"" = Some "inf");
  check "quoted nan" (field_json "x: !!float \".nan\"" = Some "nan");
  check "plain underscores"
    (field_json "x: !!float 1_000.5" = Some "1000.5");
  check "sexagesimal float indented"
    (field_json "x:\n  y: !!float 1:30.5" = Some {|{"y":90.5}|});
  (* untagged and other-tag behaviour is unchanged *)
  check "untagged leading zero" (field_json "x: 010" = Some "8");
  check "untagged hex" (field_json "x: 0x10" = Some "16");
  check "int leading zero still octal"
    (field_json "x: !!int 010" = Some "8");
  check "int hex still resolves" (field_json "x: !!int 0x10" = Some "16");
  check "float bool still error" (field_json "x: !!float true" = None);
  check "binary plain still resolves"
    (field_json "x: !!binary aGk=" = Some "null");
  print_endline "par733 ok"

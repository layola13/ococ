(* par731: YAML !!binary content resolve in frontmatter
   (par730 residual).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). The
   js-yaml binary type resolves only canonical base64 --
   groups of four alphabet characters, the last group
   optionally two characters and "==" or three and "=", line
   breaks (only) removed first -- and an empty node as an
   empty Buffer. Text it cannot resolve is the explicit-tag
   parse error of par730, whatever the text would resolve as
   untagged, so !!binary false, !!binary ~ and !!binary 12
   are errors while !!binary true, !!binary null and
   !!binary 0012 are Buffers (JSON null here, as before).
   markdown.ts then retries through sanitize: a top-level
   simple-key line whose value contains a colon recovers as
   the literal text. Nested or indented occurrences never
   reach sanitize.
   Before this, any scalar under !!binary read as a Buffer.
   Not dual-serve rechecked: the resolve rule is js-yaml's
   binary type semantics, applied through the par730
   explicit-tag error path. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par731: " ^ name)

(* The JSON form of frontmatter field [x], or None when the whole
   frontmatter is unparseable. A Buffer reads as JSON null. *)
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
  (* canonical base64 resolves as a Buffer *)
  check "plain" (field_json "x: !!binary aGVsbG8=" = Some "null");
  check "plain unpadded group" (field_json "x: !!binary aGVsbG8h" = Some "null");
  check "two and pad" (field_json "x: !!binary ab==" = Some "null");
  check "three and pad" (field_json "x: !!binary abc=" = Some "null");
  check "empty node" (field_json "x: !!binary" = Some "null");
  check "comment only" (field_json "x: !!binary # hi" = Some "null");
  check "quoted" (field_json "x: !!binary \"aGk=\"" = Some "null");
  check "quoted empty" (field_json "x: !!binary \"\"" = Some "null");
  check "quoted plus slash" (field_json {|x: !!binary "+/+/"|} = Some "null");
  check "trailing comment" (field_json "x: !!binary aGk= # hi" = Some "null");
  (* the scalar text resolves, not its untagged value *)
  check "true text" (field_json "x: !!binary true" = Some "null");
  check "null text" (field_json "x: !!binary null" = Some "null");
  check "leading zeros" (field_json "x: !!binary 0012" = Some "null");
  check "false text" (field_json "x: !!binary false" = None);
  check "tilde text" (field_json "x: !!binary ~" = None);
  check "short number" (field_json "x: !!binary 12" = None);
  check "exponent text" (field_json "x: !!binary 1e3" = None);
  check "float text" (field_json "x: !!binary 1.0" = None);
  check "date text" (field_json "x: !!binary 2020-01-01" = None);
  (* non-canonical base64 does not resolve *)
  check "missing padding" (field_json "x: !!binary aGVsbG8" = None);
  check "short padding" (field_json "x: !!binary ab=" = None);
  check "padding only" (field_json "x: !!binary ===" = None);
  check "inner padding" (field_json "x: !!binary ab=c" = None);
  check "bad character" (field_json "x: !!binary hello!" = None);
  check "quoted bad character"
    (field_json "x: !!binary \"hello!\"" = None);
  check "urlsafe alphabet" (field_json {|x: !!binary "-_-_"|} = None);
  check "space inside" (field_json "x: !!binary aGVs bG8=" = None);
  check "folded plain" (field_json "x: !!binary aGVs\n  bG8=" = None);
  (* block scalars: line breaks are removed, spaces are not *)
  check "block literal"
    (field_json "x: !!binary |\n  aGVs\n  bG8=" = Some "null");
  check "block literal invalid"
    (field_json "x: !!binary |\n  hello!" = None);
  check "block folded space"
    (field_json "x: !!binary >\n  aGVs\n  bG8=" = None);
  (* an alias node under a tag is a js-yaml parse error,
     whatever its content (par743 supersedes the
     aliased-content model this section first shipped) *)
  check "alias valid"
    (field_json "a: &a aGk=\nx: !!binary *a" = None);
  check "alias invalid"
    (field_json "a: &a hello!\nx: !!binary *a" = None);
  check "alias true"
    (field_json "a: &a true\nx: !!binary *a" = None);
  check "alias false" (field_json "a: &a false\nx: !!binary *a" = None);
  check "alias number"
    (field_json "a: &a 1234\nx: !!binary *a" = None);
  check "alias short number"
    (field_json "a: &a 12\nx: !!binary *a" = None);
  (* colon in the value: sanitize recovers the literal text *)
  check "colon sanitize"
    (field_json "x: !!binary aGVs:bG8="
     = Some {|"!!binary aGVs:bG8="|});
  check "quoted colon sanitize"
    (field_json {|x: !!binary "a:b"|} = Some {|"!!binary \"a:b\""|});
  check "verbatim sanitize"
    (field_json "x: !<tag:yaml.org,2002:binary> hello!"
     = Some {|"!<tag:yaml.org,2002:binary> hello!"|});
  check "verbatim valid"
    (field_json "x: !<tag:yaml.org,2002:binary> aGk=" = Some "null");
  (* nested or indented mismatches: parse error, no sanitize *)
  check "nested in seq" (field_json "x: [!!binary hello!]" = None);
  check "nested valid in seq"
    (field_json "x: [!!binary aGk=]" = Some "[null]");
  check "nested in map" (field_json "x: {y: !!binary false}" = None);
  check "nested indented map"
    (field_json "x:\n  y: !!binary hello!" = None);
  check "nested seq item" (field_json "x:\n  - !!binary false" = None);
  (* par727-730 behaviour is unchanged *)
  check "binary flow seq still error"
    (field_json "x: !!binary [1]" = None);
  check "int bool still error" (field_json "x: !!int true" = None);
  check "str scalar" (field_json "x: !!str 12" = Some {|"12"|});
  check "set flow"
    (field_json "x: !!set {a: null}" = Some {|{"a":null}|});
  print_endline "par731 ok"

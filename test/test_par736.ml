(* par736: YAML !!binary resolve on plain scalar text inside
   flow collections (par731 residual). Frontmatter is
   gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). The
   js-yaml binary type resolves on the scalar text itself:
   only canonical base64 constructs a Buffer, anything else
   is the explicit-tag parse error of par730, in flow
   collections as on the top-level plain path (par731).
   par732/par733 captured the plain text for !!int/!!float in
   parse_flow, but !!binary still went through the untagged
   resolution first, so [!!binary ~] read as an empty Buffer
   (the null value re-applied), [!!binary 1e3] as a Buffer
   (1000 renders as four base64 characters) and
   [!!binary 0012] as a parse error (10 renders two
   characters), where js-yaml errors on the first two and
   constructs a Buffer for the third. Quoted, aliased, empty
   and collection nodes keep the yaml_apply_tag path.
   Residual, not this section: a bare scalar on the following
   line, verbatim-tag block/flow sanitize recovery, and
   alias+tag content rendering (par731 model). *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par736: " ^ name)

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
  (* plain text that is not canonical base64 errors in flow,
     whatever it resolves as untagged *)
  check "flow seq tilde" (field_json "x: [!!binary ~]" = None);
  check "flow seq exponent" (field_json "x: [!!binary 1e3]" = None);
  check "flow seq false" (field_json "x: [!!binary false]" = None);
  check "flow seq short number" (field_json "x: [!!binary 12]" = None);
  check "flow seq float" (field_json "x: [!!binary 1.0]" = None);
  check "flow seq date" (field_json "x: [!!binary 2020-01-01]" = None);
  check "flow seq bad character" (field_json "x: [!!binary hello!]" = None);
  check "flow seq missing padding"
    (field_json "x: [!!binary aGVsbG8]" = None);
  check "flow seq colon text" (field_json "x: [!!binary a:b]" = None);
  check "flow map tilde" (field_json "x: {y: !!binary ~}" = None);
  check "flow map exponent" (field_json "x: {y: !!binary 1e3}" = None);
  check "nested flow seq tilde" (field_json "x: [[!!binary ~]]" = None);
  check "flow map seq exponent"
    (field_json "x: {y: [!!binary 1e3]}" = None);
  check "verbatim flow tilde"
    (field_json "x: [!<tag:yaml.org,2002:binary> ~]" = None);
  check "anchor first flow tilde"
    (field_json "x: [&a !!binary ~]" = None);
  check "tag anchor flow tilde"
    (field_json "x: [!!binary &a ~]" = None);
  (* plain canonical base64 constructs a Buffer in flow *)
  check "flow seq plain" (field_json "x: [!!binary aGVsbG8=]" = Some "[null]");
  check "flow seq leading zeros"
    (field_json "x: [!!binary 0012]" = Some "[null]");
  check "flow seq true text" (field_json "x: [!!binary true]" = Some "[null]");
  check "flow seq null text" (field_json "x: [!!binary null]" = Some "[null]");
  check "flow seq two and pad" (field_json "x: [!!binary ab==]" = Some "[null]");
  check "flow map leading zeros"
    (field_json "x: {y: !!binary 0012}" = Some {|{"y":null}|});
  check "verbatim flow leading zeros"
    (field_json "x: [!<tag:yaml.org,2002:binary> 0012]" = Some "[null]");
  check "tag anchor flow then alias"
    (field_json "x: [!!binary &a 0012, *a]" = Some "[null,null]");
  check "flow seq mixed"
    (field_json "x: [1, !!binary aGk=, two]" = Some {|[1,null,"two"]|});
  (* empty, quoted and aliased nodes keep their paths *)
  check "flow empty node" (field_json "x: [!!binary, 1]" = Some "[null,1]");
  check "flow quoted" (field_json "x: [!!binary \"aGk=\"]" = Some "[null]");
  check "flow quoted tilde" (field_json "x: [!!binary \"~\"]" = None);
  (* an alias node under a tag errors in flow too (par743) *)
  check "flow alias true"
    (field_json "a: &a true\nx: [!!binary *a]" = None);
  check "flow alias false"
    (field_json "a: &a false\nx: [!!binary *a]" = None);
  check "flow alias string"
    (field_json "a: &a \"aGk=\"\nx: [!!binary *a]" = None);
  (* top-level plain and other tags are unchanged *)
  check "top tilde still error" (field_json "x: !!binary ~" = None);
  check "top leading zeros still buffer"
    (field_json "x: !!binary 0012" = Some "null");
  check "flow int still text" (field_json "x: [!!int 1.0]" = None);
  check "flow float still text" (field_json "x: [!!float 0x10]" = None);
  check "flow untagged tilde" (field_json "x: [~]" = Some "[null]");
  print_endline "par736 ok"

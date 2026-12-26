(* par735: YAML !!null resolve on scalar text in frontmatter
   (par730 residual). Frontmatter is gray-matter 4.0.3 over
   js-yaml 3.15.2 (core/src/config/markdown.ts; bun.lock pins
   both). The js-yaml null type's resolveYamlNull accepts an
   empty node (data === null) and otherwise only the scalar
   texts "~", "null", "Null" and "NULL": an empty string is
   not null text, so !!null "" and an empty block scalar are
   the explicit-tag parse error of par730, on the plain,
   quoted, flow and block paths alike. markdown.ts sanitize
   still recovers a top-level line whose value contains a
   colon (a verbatim tag, a colon in the quoted text or in a
   trailing comment) as the literal text; nested or indented
   occurrences never reach sanitize.
   Before this, the YString branch of yaml_apply_tag listed ""
   among the resolving texts, so !!null "" (par730 asserted
   it), !!null '' and an empty !!null block scalar all read
   as null instead of failing the explicit-tag resolve.
   Residual, not this section: a bare scalar on the following
   line (x: !!null then an indented ~, and the untagged form
   alike) is unparseable here, where js-yaml reads it; and a
   verbatim tag on a block or flow node that fails its resolve
   does not get the sanitize literal recovery here. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par735: " ^ name)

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
  (* an empty string is not null text, on any scalar path *)
  check "quoted empty" (field_json "x: !!null \"\"" = None);
  check "single quoted empty" (field_json "x: !!null ''" = None);
  check "anchored quoted empty" (field_json "x: !!null &a \"\"" = None);
  check "anchor first quoted empty" (field_json "x: &a !!null \"\"" = None);
  check "flow seq quoted empty" (field_json "x: [!!null \"\"]" = None);
  check "flow map quoted empty" (field_json "x: {y: !!null ''}" = None);
  check "nested map quoted empty"
    (field_json "x:\n  y: !!null \"\"" = None);
  check "nested seq quoted empty"
    (field_json "x:\n  - !!null \"\"" = None);
  check "block literal strip empty" (field_json "x: !!null |-" = None);
  check "block folded strip empty" (field_json "x: !!null >-" = None);
  check "block literal clip empty" (field_json "x: !!null |" = None);
  check "block folded clip empty" (field_json "x: !!null >" = None);
  check "block empty before next key"
    (field_json "x: !!null |-\ny: 1" = None);
  check "nested block empty"
    (field_json "x:\n  y: !!null |-" = None);
  (* an empty node is still null, as are the null spellings *)
  check "empty node" (field_json "x: !!null" = Some "null");
  check "empty node comment" (field_json "x: !!null # hi" = Some "null");
  check "plain tilde" (field_json "x: !!null ~" = Some "null");
  check "plain null" (field_json "x: !!null null" = Some "null");
  check "plain Null" (field_json "x: !!null Null" = Some "null");
  check "plain NULL" (field_json "x: !!null NULL" = Some "null");
  check "quoted tilde" (field_json "x: !!null \"~\"" = Some "null");
  check "quoted null" (field_json "x: !!null \"null\"" = Some "null");
  check "quoted Null" (field_json "x: !!null 'Null'" = Some "null");
  check "quoted NULL" (field_json "x: !!null \"NULL\"" = Some "null");
  check "flow plain and quoted"
    (field_json "x: [!!null ~, !!null Null, !!null \"NULL\"]"
     = Some "[null,null,null]");
  check "flow empty node" (field_json "x: [!!null, 1]" = Some "[null,1]");
  check "block strip tilde"
    (field_json "x: !!null |-\n  ~" = Some "null");
  check "block strip Null"
    (field_json "x: !!null |-\n  Null" = Some "null");
  (* other text still fails the resolve, quoted or not *)
  check "plain foo" (field_json "x: !!null foo" = None);
  check "plain zero" (field_json "x: !!null 0" = None);
  check "quoted foo" (field_json "x: !!null \"foo\"" = None);
  check "quoted zero" (field_json "x: !!null \"0\"" = None);
  check "quoted space" (field_json "x: !!null \" \"" = None);
  check "quoted padded null" (field_json "x: !!null \" null\"" = None);
  check "quoted trailing space" (field_json "x: !!null \"null \"" = None);
  check "block clip tilde" (field_json "x: !!null |\n  ~" = None);
  check "flow plain foo" (field_json "x: [!!null foo]" = None);
  (* an alias node under a tag is a js-yaml parse error
     (par743 supersedes the par731 aliased-content model) *)
  check "alias empty string"
    (field_json "a: &a \"\"\nx: !!null *a" = None);
  check "alias quoted null"
    (field_json "a: &a \"null\"\nx: !!null *a" = None);
  check "alias tilde" (field_json "a: &a ~\nx: !!null *a" = None);
  check "alias zero" (field_json "a: &a 0\nx: !!null *a" = None);
  (* colon in the value: sanitize recovers the literal text *)
  check "quoted colon sanitize"
    (field_json {|x: !!null "a: b"|}
     = Some {|"!!null \"a: b\""|});
  check "comment colon sanitize"
    (field_json "x: !!null \"\" # a: b"
     = Some {|"!!null \"\" # a: b"|});
  check "verbatim quoted empty sanitize"
    (field_json "x: !<tag:yaml.org,2002:null> \"\""
     = Some {|"!<tag:yaml.org,2002:null> \"\""|});
  check "verbatim quoted tilde"
    (field_json "x: !<tag:yaml.org,2002:null> \"~\"" = Some "null");
  check "verbatim plain Null"
    (field_json "x: !<tag:yaml.org,2002:null> Null" = Some "null");
  (* untagged and other-tag behaviour is unchanged *)
  check "untagged quoted empty" (field_json "x: \"\"" = Some {|""|});
  check "untagged empty node" (field_json "x:" = Some "null");
  check "untagged block empty" (field_json "x: |-" = Some {|""|});
  check "str quoted empty" (field_json "x: !!str \"\"" = Some {|""|});
  check "bool quoted empty still error"
    (field_json "x: !!bool \"\"" = None);
  print_endline "par735 ok"

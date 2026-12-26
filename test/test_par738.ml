(* par738: YAML !!float sexagesimal resolve on scalar text
   (par733/par734 residual). Frontmatter is gray-matter 4.0.3
   over js-yaml 3.15.2 (core/src/config/markdown.ts; bun.lock
   pins both). The js-yaml float type's sexagesimal form is
   [-+]?[0-9][0-9_]*(:[0-5]?[0-9])+\.[0-9_]*: the fraction
   dot is required and each base-60 group after the first is
   below 60, so !!float 1:30 and !!float 1:60.5 do not resolve
   at all, even though the untagged scalar and !!int 1:30
   construct 90 through the int type's sexagesimal form.
   A failed explicit-tag resolve is the par730 parse error;
   markdown.ts sanitize then recovers a top-level simple-key
   line whose value contains a colon (which every sexagesimal
   spelling does) as the literal text, while nested, flow,
   block-scalar and following-line occurrences stay errors.
   Before this, !!float went through yaml_number's sexagesimal
   branch, which accepts any colon-separated digit/dot parts:
   !!float 1:30 read as 90 and !!float 1:60.5 as 120.5.
   Residual, not this section: untagged/!!int sexagesimal
   group range (1:60), verbatim-tag block/flow sanitize
   recovery, and alias+tag rendering. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par738: " ^ name)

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
  (* no fraction dot: the float type does not resolve, and the
     colon in the value lets sanitize recover the literal *)
  check "plain no dot sanitize"
    (field_json "x: !!float 1:30" = Some {|"!!float 1:30"|});
  check "plain three groups sanitize"
    (field_json "x: !!float 1:2:3" = Some {|"!!float 1:2:3"|});
  check "plain negative no dot sanitize"
    (field_json "x: !!float -1:30" = Some {|"!!float -1:30"|});
  check "plain quoted no dot sanitize"
    (field_json "x: !!float \"1:30\"" = Some {|"!!float \"1:30\""|});
  check "anchored no dot sanitize"
    (field_json "x: &a !!float 1:30" = Some {|"&a !!float 1:30"|});
  check "verbatim no dot sanitize"
    (field_json "x: !<tag:yaml.org,2002:float> 1:30"
     = Some {|"!<tag:yaml.org,2002:float> 1:30"|});
  (* nested occurrences: parse error, no sanitize *)
  check "nested indented map"
    (field_json "x:\n  y: !!float 1:30" = None);
  check "nested seq item" (field_json "x:\n  - !!float 1:30" = None);
  check "flow seq no dot" (field_json "x: [!!float 1:30]" = None);
  check "flow map no dot" (field_json "x: {y: !!float 1:30}" = None);
  check "nested flow seq no dot"
    (field_json "x: [[!!float 1:30]]" = None);
  check "flow quoted no dot" (field_json "x: [!!float \"1:30\"]" = None);
  check "verbatim flow no dot"
    (field_json "x: [!<tag:yaml.org,2002:float> 1:30]" = None);
  check "block scalar no dot"
    (field_json "x: !!float |-\n  1:30" = None);
  check "following line no dot"
    (field_json "x: !!float\n  1:30" = None);
  check "alias string no dot"
    (field_json "a: &a \"1:30\"\nx: !!float *a" = None);
  check "flow alias string no dot"
    (field_json "a: &a \"1:30\"\nx: [!!float *a]" = None);
  (* base-60 groups stay below 60, dot placement is fixed *)
  check "group sixty sanitize"
    (field_json "x: !!float 1:60.5" = Some {|"!!float 1:60.5"|});
  check "flow group sixty" (field_json "x: [!!float 1:60.5]" = None);
  check "flow group ninety-nine"
    (field_json "x: [!!float 1:99.5]" = None);
  check "flow middle group sixty"
    (field_json "x: [!!float 1:60:30.5]" = None);
  check "flow dot in first group"
    (field_json "x: [!!float 1.5:30]" = None);
  check "flow two dots" (field_json "x: [!!float 1:30.5.5]" = None);
  check "flow exponent after sexagesimal"
    (field_json "x: [!!float 1:30.5e3]" = None);
  check "flow underscore in group"
    (field_json "x: [!!float 1:3_0.5]" = None);
  (* sexagesimal with a fraction still constructs *)
  check "plain fraction" (field_json "x: !!float 1:30.5" = Some "90.5");
  check "plain canonical"
    (field_json "x: !!float 190:20:30.15" = Some "685230.15");
  check "plain negative fraction"
    (field_json "x: !!float -1:30.5" = Some "-90.5");
  check "plain plus fraction"
    (field_json "x: !!float +1:30.5" = Some "90.5");
  check "plain zero first group"
    (field_json "x: !!float 0:30.5" = Some "30.5");
  check "plain empty fraction"
    (field_json "x: !!float 1:30." = Some "90");
  check "plain underscore first group"
    (field_json "x: !!float 1_0:30.5" = Some "630.5");
  check "plain underscore fraction"
    (field_json "x: !!float 1:30.5_0" = Some "90.5");
  check "flow single digit group"
    (field_json "x: [!!float 1:5.5]" = Some "[65.5]");
  check "flow fraction" (field_json "x: [!!float 1:30.5]" = Some "[90.5]");
  check "quoted fraction"
    (field_json "x: !!float \"1:30.5\"" = Some "90.5");
  check "block scalar fraction"
    (field_json "x: !!float |-\n  1:30.5" = Some "90.5");
  check "following line fraction"
    (field_json "x: !!float\n  1:30.5" = Some "90.5");
  (* int and untagged sexagesimal, decimal float: unchanged *)
  check "int sexagesimal" (field_json "x: !!int 1:30" = Some "90");
  check "flow int sexagesimal"
    (field_json "x: [!!int 1:30]" = Some "[90]");
  check "untagged sexagesimal" (field_json "x: 1:30" = Some "90");
  check "untagged sexagesimal fraction"
    (field_json "x: 1:30.5" = Some "90.5");
  check "float int text" (field_json "x: !!float 12" = Some "12");
  check "float leading zero" (field_json "x: !!float 010" = Some "10");
  check "float exponent" (field_json "x: !!float 1e3" = Some "1000");
  check "float hex still error" (field_json "x: !!float 0x10" = None);
  print_endline "par738 ok"

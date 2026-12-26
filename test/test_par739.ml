(* par739: YAML untagged / !!int sexagesimal group range
   (par738 residual). Frontmatter is gray-matter 4.0.3 over
   js-yaml 3.15.2 (core/src/config/markdown.ts; bun.lock pins
   both). The js-yaml int type's sexagesimal form is
   [-+]?[1-9][0-9_]*(:[0-5]?[0-9])+: each base-60 group after
   the first is below 60 (one digit, or two with the first
   below 6), and the first group starts with a non-zero digit.
   The float type's form (par738) is
   [-+]?[0-9][0-9_]*(:[0-5]?[0-9])+\.[0-9_]*, so an untagged
   scalar resolves as a number only through one of the two:
   1:60, 1:99, 1:2:60, 1:60.5 and 0:30 resolve as neither and
   stay plain strings, while 0:30.5 constructs through float.
   An explicit !!int tag on such text is the par730
   explicit-tag parse error; markdown.ts sanitize then recovers
   a top-level simple-key line whose value contains a colon
   (which every sexagesimal spelling does) as the literal text,
   while nested, flow, block-scalar and following-line
   occurrences stay errors.
   Before this, yaml_number's sexagesimal branch accepted any
   colon-separated digit/dot parts: untagged and !!int 1:60
   read as 120, 1:99 as 159 and 1:60.5 as 120.5.
   Residual, not this section: verbatim-tag block/flow sanitize
   recovery, and alias+tag rendering. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par739: " ^ name)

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
  (* untagged out-of-range groups: plain strings, not numbers *)
  check "untagged group sixty" (field_json "x: 1:60" = Some {|"1:60"|});
  check "untagged group ninety-nine"
    (field_json "x: 1:99" = Some {|"1:99"|});
  check "untagged last group sixty"
    (field_json "x: 1:2:60" = Some {|"1:2:60"|});
  check "untagged middle group sixty"
    (field_json "x: 1:60:30" = Some {|"1:60:30"|});
  check "untagged negative group sixty"
    (field_json "x: -1:60" = Some {|"-1:60"|});
  check "untagged plus group sixty"
    (field_json "x: +1:60" = Some {|"+1:60"|});
  check "untagged fraction group sixty"
    (field_json "x: 1:60.5" = Some {|"1:60.5"|});
  check "untagged three digit group"
    (field_json "x: 1:005" = Some {|"1:005"|});
  check "untagged underscore in group"
    (field_json "x: 1:3_0" = Some {|"1:3_0"|});
  check "untagged zero first group no dot"
    (field_json "x: 0:30" = Some {|"0:30"|});
  check "untagged leading zero first group no dot"
    (field_json "x: 01:30" = Some {|"01:30"|});
  check "untagged dot in first group"
    (field_json "x: 1.5:30" = Some {|"1.5:30"|});
  check "untagged two dots" (field_json "x: 1:30.5.5" = Some {|"1:30.5.5"|});
  check "untagged empty group before dot"
    (field_json "x: 1:.5" = Some {|"1:.5"|});
  check "untagged flow group sixty"
    (field_json "x: [1:60]" = Some {|["1:60"]|});
  check "untagged flow map group sixty"
    (field_json "x: {y: 1:60}" = Some {|{"y":"1:60"}|});
  check "untagged nested group sixty"
    (field_json "x:\n  y: 1:60" = Some {|{"y":"1:60"}|});
  check "untagged seq item group sixty"
    (field_json "x:\n  - 1:60" = Some {|["1:60"]|});
  (* explicit !!int out-of-range: sanitize literal at top level *)
  check "int group sixty sanitize"
    (field_json "x: !!int 1:60" = Some {|"!!int 1:60"|});
  check "int group ninety-nine sanitize"
    (field_json "x: !!int 1:99" = Some {|"!!int 1:99"|});
  check "int last group sixty sanitize"
    (field_json "x: !!int 1:2:60" = Some {|"!!int 1:2:60"|});
  check "int negative group sixty sanitize"
    (field_json "x: !!int -1:60" = Some {|"!!int -1:60"|});
  check "int quoted group sixty sanitize"
    (field_json "x: !!int \"1:60\"" = Some {|"!!int \"1:60\""|});
  check "int anchored group sixty sanitize"
    (field_json "x: &a !!int 1:60" = Some {|"&a !!int 1:60"|});
  check "int verbatim group sixty sanitize"
    (field_json "x: !<tag:yaml.org,2002:int> 1:60"
     = Some {|"!<tag:yaml.org,2002:int> 1:60"|});
  check "int zero first group sanitize"
    (field_json "x: !!int 0:30" = Some {|"!!int 0:30"|});
  check "int underscore in group sanitize"
    (field_json "x: !!int 1:3_0" = Some {|"!!int 1:3_0"|});
  (* nested occurrences: parse error, no sanitize *)
  check "int nested indented map"
    (field_json "x:\n  y: !!int 1:60" = None);
  check "int nested seq item" (field_json "x:\n  - !!int 1:60" = None);
  check "int flow seq group sixty"
    (field_json "x: [!!int 1:60]" = None);
  check "int flow map group sixty"
    (field_json "x: {y: !!int 1:60}" = None);
  check "int nested flow seq group sixty"
    (field_json "x: [[!!int 1:60]]" = None);
  check "int flow quoted group sixty"
    (field_json "x: [!!int \"1:60\"]" = None);
  check "int verbatim flow group sixty"
    (field_json "x: [!<tag:yaml.org,2002:int> 1:60]" = None);
  check "int block scalar group sixty"
    (field_json "x: !!int |-\n  1:60" = None);
  check "int following line group sixty"
    (field_json "x: !!int\n  1:60" = None);
  check "int alias string group sixty"
    (field_json "a: &a \"1:60\"\nx: !!int *a" = None);
  check "int flow alias string group sixty"
    (field_json "a: &a \"1:60\"\nx: [!!int *a]" = None);
  (* in-range sexagesimal still constructs *)
  check "untagged sexagesimal" (field_json "x: 1:30" = Some "90");
  check "untagged group fifty-nine" (field_json "x: 1:59" = Some "119");
  check "untagged single digit group" (field_json "x: 1:5" = Some "65");
  check "untagged zero group" (field_json "x: 1:00" = Some "60");
  check "untagged three groups" (field_json "x: 1:2:3" = Some "3723");
  check "untagged canonical" (field_json "x: 190:20:30" = Some "685230");
  check "untagged negative" (field_json "x: -1:30" = Some "-90");
  check "untagged plus" (field_json "x: +1:30" = Some "90");
  check "untagged underscore first group"
    (field_json "x: 1_0:30" = Some "630");
  check "untagged fraction" (field_json "x: 1:30.5" = Some "90.5");
  check "untagged empty fraction" (field_json "x: 1:30." = Some "90");
  check "untagged zero first group fraction"
    (field_json "x: 0:30.5" = Some "30.5");
  check "untagged flow sexagesimal"
    (field_json "x: [1:30]" = Some "[90]");
  check "int sexagesimal" (field_json "x: !!int 1:30" = Some "90");
  check "int group fifty-nine" (field_json "x: !!int 1:59" = Some "119");
  check "int canonical" (field_json "x: !!int 190:20:30" = Some "685230");
  check "int negative" (field_json "x: !!int -1:30" = Some "-90");
  check "int underscore first group"
    (field_json "x: !!int 1_0:30" = Some "630");
  check "int flow sexagesimal"
    (field_json "x: [!!int 1:30]" = Some "[90]");
  check "int quoted sexagesimal"
    (field_json "x: !!int \"1:30\"" = Some "90");
  check "int block scalar sexagesimal"
    (field_json "x: !!int |-\n  1:30" = Some "90");
  check "int following line sexagesimal"
    (field_json "x: !!int\n  1:30" = Some "90");
  (* neighbouring forms unchanged *)
  check "float sexagesimal fraction"
    (field_json "x: !!float 1:30.5" = Some "90.5");
  check "float sexagesimal no dot still sanitize"
    (field_json "x: !!float 1:30" = Some {|"!!float 1:30"|});
  check "int decimal" (field_json "x: !!int 12" = Some "12");
  check "untagged decimal" (field_json "x: 12" = Some "12");
  check "untagged time-like string"
    (field_json "x: 12:34:56" = Some "45296");
  print_endline "par739 ok"

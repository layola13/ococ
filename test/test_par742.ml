(* par742: YAML verbatim-tag following-line sanitize recovery
   (par740 residual: the two verbatim-residual comments in
   parse_value -- a tag followed by a colon-bearing comment, and
   an unknown tag over a scalar on the following line).
   Frontmatter is gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both). When the
   whole frontmatter fails to parse, markdown.ts sanitize
   rewrites a top-level simple-key line whose value contains a
   colon and which is invalid YAML on its own as a block scalar
   holding the literal value, with the following lines
   unchanged. A bare tag line is invalid on its own exactly
   when the tag does not resolve an empty node: !!int, !!float,
   !!bool and !!timestamp (verbatim spellings included, the tag
   supplying the colon) and any unknown tag (a verbatim tag
   supplies its own colon, a shorthand or colon-free verbatim
   tag needs one in the trailing comment). Those recover as
   the literal tag line plus the following indented lines
   dedented by the two spaces sanitize inserts, trailing
   blanks stripped by its |-; the anchor, if any, is dropped
   by the rewrite. !!str, !!binary, !!null, ! and the
   collection tags resolve the empty node, so their
   following-line failures never reach sanitize and stay
   errors, as do nested, sequence-item and dashed-key
   occurrences and a shorthand tag with no colon anywhere.
   Before this, a verbatim !!int over hello on the next line
   made the whole frontmatter unparseable, an unknown verbatim
   tag silently kept just the following scalar (nested
   included), and a tag with a colon-bearing comment kept just
   the tag line, dropping the following scalar.
   Residual, not this section: verbatim-tag flow sanitize
   recovery, collection-tag sanitize recovery, and alias+tag
   rendering. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par742: " ^ name)

(* The JSON form of frontmatter field [key], or None when the
   whole frontmatter is unparseable or the field is absent. *)
let field_json_key key body =
  match
    Instructions.parse_markdown ("---\nname: n\n" ^ body ^ "\n---\nB\n")
  with
  | Some (frontmatter, _) -> (
      match List.assoc_opt key frontmatter.Instructions.fields with
      | Some parsed -> Some (Json.to_string (Instructions.yaml_to_json parsed))
      | None -> None)
  | None -> None

let field_json body = field_json_key "x" body

let () =
  (* known verbatim scalar tags over a following scalar *)
  check "verbatim int following hello"
    (field_json "x: !<tag:yaml.org,2002:int>\n  hello"
     = Some {|"!<tag:yaml.org,2002:int>\nhello"|});
  check "verbatim float following hello"
    (field_json "x: !<tag:yaml.org,2002:float>\n  hello"
     = Some {|"!<tag:yaml.org,2002:float>\nhello"|});
  check "verbatim bool following number"
    (field_json "x: !<tag:yaml.org,2002:bool>\n  1"
     = Some {|"!<tag:yaml.org,2002:bool>\n1"|});
  check "verbatim timestamp following hello"
    (field_json "x: !<tag:yaml.org,2002:timestamp>\n  hello"
     = Some {|"!<tag:yaml.org,2002:timestamp>\nhello"|});
  check "verbatim int following quoted"
    (field_json "x: !<tag:yaml.org,2002:int>\n  \"hello\""
     = Some {|"!<tag:yaml.org,2002:int>\n\"hello\""|});
  check "verbatim int following block scalar"
    (field_json "x: !<tag:yaml.org,2002:int>\n  |-\n    hello"
     = Some {|"!<tag:yaml.org,2002:int>\n|-\n  hello"|});
  check "verbatim int following seq"
    (field_json "x: !<tag:yaml.org,2002:int>\n  - 1\n  - 2"
     = Some {|"!<tag:yaml.org,2002:int>\n- 1\n- 2"|});
  check "verbatim int following map"
    (field_json "x: !<tag:yaml.org,2002:int>\n  y: 1"
     = Some {|"!<tag:yaml.org,2002:int>\ny: 1"|});
  check "verbatim int following flow"
    (field_json "x: !<tag:yaml.org,2002:int>\n  [1, 2]"
     = Some {|"!<tag:yaml.org,2002:int>\n[1, 2]"|});
  check "verbatim int alone"
    (field_json "x: !<tag:yaml.org,2002:int>"
     = Some {|"!<tag:yaml.org,2002:int>"|});
  check "verbatim int alone next key"
    (field_json "x: !<tag:yaml.org,2002:int>\ny: 1"
     = Some {|"!<tag:yaml.org,2002:int>"|});
  check "verbatim int alone next key kept"
    (field_json_key "y" "x: !<tag:yaml.org,2002:int>\ny: 1" = Some "1");
  (* following lines keep their shape past the two-space dedent *)
  check "following two lines"
    (field_json "x: !<tag:yaml.org,2002:int>\n  hello\n  world"
     = Some {|"!<tag:yaml.org,2002:int>\nhello\nworld"|});
  check "following deeper continuation"
    (field_json "x: !<tag:yaml.org,2002:int>\n  hello\n    world"
     = Some {|"!<tag:yaml.org,2002:int>\nhello\n  world"|});
  check "following indent four"
    (field_json "x: !<tag:yaml.org,2002:int>\n    hello"
     = Some {|"!<tag:yaml.org,2002:int>\n  hello"|});
  check "following indent three"
    (field_json "x: !<tag:yaml.org,2002:int>\n   hello"
     = Some {|"!<tag:yaml.org,2002:int>\n hello"|});
  check "following indent one still error"
    (field_json "x: !<tag:yaml.org,2002:int>\n hello" = None);
  check "following blank before scalar"
    (field_json "x: !<tag:yaml.org,2002:int>\n\n  hello"
     = Some {|"!<tag:yaml.org,2002:int>\n\nhello"|});
  check "following blank interior"
    (field_json "x: !<tag:yaml.org,2002:int>\n  hello\n\n  world"
     = Some {|"!<tag:yaml.org,2002:int>\nhello\n\nworld"|});
  check "following trailing blanks stripped"
    (field_json "x: !<tag:yaml.org,2002:int>\n  hello\n\n"
     = Some {|"!<tag:yaml.org,2002:int>\nhello"|});
  check "following indented comment is content"
    (field_json "x: !<tag:yaml.org,2002:int>\n  # c:d\n  hello"
     = Some {|"!<tag:yaml.org,2002:int>\n# c:d\nhello"|});
  check "following dedented comment strands scalar"
    (field_json "x: !<tag:yaml.org,2002:int>\n# c\n  hello" = None);
  check "following next key kept"
    (field_json_key "y" "x: !<tag:yaml.org,2002:int>\n  hello\ny: 1"
     = Some "1");
  check "following nonprintable still error"
    (field_json "x: !<tag:yaml.org,2002:int>\n  hel\001lo" = None);
  (* a stray indented line after a resolving scalar fails the
     whole parse, so sanitize recovers the literal too *)
  check "resolving scalar stray entry"
    (field_json "x: !<tag:yaml.org,2002:int>\n  12\n  y: 1"
     = Some {|"!<tag:yaml.org,2002:int>\n12\ny: 1"|});
  check "resolving scalar stray indent one"
    (field_json "x: !<tag:yaml.org,2002:int>\n  12\n hello" = None);
  (* anchors: kept in the literal text, dropped by the rewrite *)
  check "anchored verbatim int following"
    (field_json "x: &a !<tag:yaml.org,2002:int>\n  hello"
     = Some {|"&a !<tag:yaml.org,2002:int>\nhello"|});
  check "anchored recovery alias after"
    (field_json "x: &a !<tag:yaml.org,2002:int>\n  hello\ny: *a" = None);
  check "inner anchor recovery"
    (field_json "x: !<tag:yaml.org,2002:int>\n  &a hello"
     = Some {|"!<tag:yaml.org,2002:int>\n&a hello"|});
  check "inner anchor recovery alias after"
    (field_json "x: !<tag:yaml.org,2002:int>\n  &a hello\ny: *a" = None);
  check "recovery restores earlier anchor"
    (field_json_key "y"
       "a: &a 1\nx: &a !<tag:yaml.org,2002:int>\n  hello\ny: *a"
     = Some "1");
  check "duplicate inner tag recovers"
    (field_json "x: !<tag:yaml.org,2002:int>\n  !!str hello"
     = Some {|"!<tag:yaml.org,2002:int>\n!!str hello"|});
  check "duplicate inner anchor recovers"
    (field_json "x: &a !<tag:yaml.org,2002:int>\n  &b hello"
     = Some {|"&a !<tag:yaml.org,2002:int>\n&b hello"|});
  (* unknown tags over a following scalar *)
  check "unknown verbatim following"
    (field_json "x: !<a:b>\n  hello" = Some {|"!<a:b>\nhello"|});
  check "unknown verbatim following seq"
    (field_json "x: !<a:b>\n  - 1" = Some {|"!<a:b>\n- 1"|});
  check "unknown verbatim alone"
    (field_json "x: !<a:b>" = Some {|"!<a:b>"|});
  check "unknown verbatim comment no colon"
    (field_json "x: !<a:b> # c\n  hello" = Some {|"!<a:b> # c\nhello"|});
  check "unknown verbatim no colon following"
    (field_json "x: !<foo>\n  hello" = None);
  check "unknown verbatim comment colon following"
    (field_json "x: !<foo> # a:b\n  hello"
     = Some {|"!<foo> # a:b\nhello"|});
  check "unknown shorthand comment colon following"
    (field_json "x: !foo # a:b\n  hello" = Some {|"!foo # a:b\nhello"|});
  check "unknown shorthand no colon following"
    (field_json "x: !foo\n  hello" = None);
  (* a tag with a colon-bearing comment: shorthand tags reach
     the recovery only through that colon *)
  check "shorthand int comment colon following"
    (field_json "x: !!int # a:b\n  hello" = Some {|"!!int # a:b\nhello"|});
  check "shorthand float comment colon following"
    (field_json "x: !!float # a:b\n  hello"
     = Some {|"!!float # a:b\nhello"|});
  check "shorthand bool comment colon following"
    (field_json "x: !!bool # a:b\n  1" = Some {|"!!bool # a:b\n1"|});
  check "shorthand timestamp comment colon following"
    (field_json "x: !!timestamp # a:b\n  hello"
     = Some {|"!!timestamp # a:b\nhello"|});
  check "shorthand int comment colon alone"
    (field_json "x: !!int # a:b\ny: 1" = Some {|"!!int # a:b"|});
  check "shorthand int comment colon seq"
    (field_json "x: !!int # a:b\n  - 1" = Some {|"!!int # a:b\n- 1"|});
  check "verbatim int comment following"
    (field_json "x: !<tag:yaml.org,2002:int> # c\n  hello"
     = Some {|"!<tag:yaml.org,2002:int> # c\nhello"|});
  check "shorthand int no colon following still error"
    (field_json "x: !!int\n  hello" = None);
  check "shorthand int comment no colon following still error"
    (field_json "x: !!int # c\n  hello" = None);
  (* tags resolving the empty node never reach sanitize *)
  check "verbatim null following hello still error"
    (field_json "x: !<tag:yaml.org,2002:null>\n  hello" = None);
  check "verbatim binary following invalid still error"
    (field_json "x: !<tag:yaml.org,2002:binary>\n  hello!" = None);
  check "verbatim str following seq still error"
    (field_json "x: !<tag:yaml.org,2002:str>\n  - 1" = None);
  check "verbatim seq following scalar still error"
    (field_json "x: !<tag:yaml.org,2002:seq>\n  hello" = None);
  check "verbatim map following scalar still error"
    (field_json "x: !<tag:yaml.org,2002:map>\n  hello" = None);
  check "shorthand null comment colon following still error"
    (field_json "x: !!null # a:b\n  hello" = None);
  check "shorthand binary comment colon following still error"
    (field_json "x: !!binary # a:b\n  hello!" = None);
  check "shorthand str comment colon seq still error"
    (field_json "x: !!str # a:b\n  - 1" = None);
  check "shorthand seq comment colon scalar still error"
    (field_json "x: !!seq # a:b\n  hello" = None);
  check "bang comment colon seq kept"
    (field_json "x: ! # a:b\n  - 1" = Some "[1]");
  (* nested, sequence-item and dashed-key occurrences error *)
  check "verbatim int following nested"
    (field_json "x:\n  y: !<tag:yaml.org,2002:int>\n    hello" = None);
  check "verbatim int following seq item"
    (field_json "x:\n  - !<tag:yaml.org,2002:int>\n    hello" = None);
  check "unknown verbatim following nested"
    (field_json "x:\n  y: !<a:b>\n    hello" = None);
  check "unknown verbatim following seq item"
    (field_json "x:\n  - !<a:b>\n    hello" = None);
  check "shorthand comment colon nested"
    (field_json "x:\n  y: !!int # a:b\n    hello" = None);
  check "shorthand comment colon seq item"
    (field_json "x:\n  - !!int # a:b\n    hello" = None);
  check "verbatim int following dashed key"
    (field_json "my-key: !<tag:yaml.org,2002:int>\n  hello\nx: 1" = None);
  check "verbatim int following explicit key"
    (field_json "? x\n: !<tag:yaml.org,2002:int>\n  hello" = None);
  check "inner unknown verbatim following empty"
    (field_json "x:\n  !<a:b> hello" = None);
  check "inner unknown verbatim following comment colon"
    (field_json "x: # a:b\n  !<a:b> hello" = None);
  (* resolving following nodes are untouched *)
  check "verbatim int following resolves"
    (field_json "x: !<tag:yaml.org,2002:int>\n  12" = Some "12");
  check "shorthand comment colon resolves"
    (field_json "x: !!int # a:b\n  12" = Some "12");
  check "verbatim int dedented comment resolves"
    (field_json "x: !<tag:yaml.org,2002:int>\n# c\n  12" = Some "12");
  check "verbatim str following"
    (field_json "x: !<tag:yaml.org,2002:str>\n  hello"
     = Some {|"hello"|});
  check "verbatim binary following resolves"
    (field_json "x: !<tag:yaml.org,2002:binary>\n  aGk=" = Some "null");
  check "verbatim null following tilde"
    (field_json "x: !<tag:yaml.org,2002:null>\n  ~" = Some "null");
  check "verbatim seq following seq"
    (field_json "x: !<tag:yaml.org,2002:seq>\n  - 1" = Some "[1]");
  check "verbatim str alone" (field_json "x: !<tag:yaml.org,2002:str>" = Some {|""|});
  check "verbatim null alone"
    (field_json "x: !<tag:yaml.org,2002:null>" = Some "null");
  check "verbatim seq alone"
    (field_json "x: !<tag:yaml.org,2002:seq>" = Some "[]");
  check "anchored resolving alias after"
    (field_json_key "y" "x: &a !<tag:yaml.org,2002:int>\n  12\ny: *a"
     = Some "12");
  check "inner anchor resolving alias after"
    (field_json_key "y" "x: !<tag:yaml.org,2002:int>\n  &a 12\ny: *a"
     = Some "12");
  (* par743 supersede: a tag on an alias node is a js-yaml
     parse error, so the following-line alias recovers literal
     instead of resolving the aliased value. *)
  check "alias following recovers"
    (field_json "a: &a 12\nx: !<tag:yaml.org,2002:int>\n  *a"
     = Some {|"!<tag:yaml.org,2002:int>\n*a"|});
  check "alias following undefined recovers"
    (field_json "x: !<tag:yaml.org,2002:int>\n  *missing"
     = Some {|"!<tag:yaml.org,2002:int>\n*missing"|});
  print_endline "par742 ok"

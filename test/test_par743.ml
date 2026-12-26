(* par743: YAML alias-node properties and anchor redefinition
   (par740 residual: alias+tag rendering). Frontmatter is
   gray-matter 4.0.3 over js-yaml 3.15.2
   (core/src/config/markdown.ts; bun.lock pins both).

   An alias node carries no properties of its own: js-yaml
   throws "alias node should not have any properties" for a
   tag or an anchor on *alias, in block, flow, sequence-item,
   following-line, merge-value and mapping-key positions,
   whatever the tag would resolve the aliased value as. This
   supersedes the par731/par735/par736 model where !!binary /
   !!null resolved on the aliased content, and the par737
   residual where same-line !!str *a read as the literal "*a".
   markdown.ts sanitize then retries a top-level simple-key
   line whose value contains a colon and which is invalid
   YAML on its own as a |- block scalar holding the literal
   value: a verbatim tag supplies the colon, as does a colon
   in a trailing comment, for any property the alias carries
   (collection and unknown tags, a bare anchor, none -- an
   undefined alias or trailing junk recovers the same way),
   with following indented lines joining the block dedented
   by two. The rewrite drops any anchor on the line; an
   earlier definition of that name stays in force, and a
   node that fails to resolve registers no anchor.

   Redefining an anchor name is not an error: an alias reads
   the most recent preceding definition, and an alias already
   read keeps the value it read, in block, flow and nested
   positions. A bare alias key renders as the aliased scalar.
   A trailing comment may follow a plain alias.

   Residual, not this section: a duplicated anchor/tag
   property on one node (same line), a self-referential
   anchored collection (js-yaml builds a circular object),
   String() coercion of a non-scalar alias key, an anchored
   or tagged plain mapping key, and verbatim-tag
   following-line / flow sanitize recovery (par740). *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par743: " ^ name)

(* The JSON form of frontmatter field [x], or None when the
   whole frontmatter is unparseable. *)
let field_json body =
  match
    Instructions.parse_markdown ("---\nname: n\n" ^ body ^ "\n---\nB\n")
  with
  | Some (frontmatter, _) -> (
      match List.assoc_opt "x" frontmatter.Instructions.fields with
      | Some parsed -> Some (Json.to_string (Instructions.yaml_to_json parsed))
      | None -> None)
  | None -> None

(* The JSON form of all frontmatter fields. *)
let doc_json body =
  match
    Instructions.parse_markdown ("---\n" ^ body ^ "\n---\nB\n")
  with
  | Some (frontmatter, _) ->
      Some
        (Json.to_string
           (Instructions.yaml_to_json
              (Instructions.YMap frontmatter.Instructions.fields)))
  | None -> None

let () =
  (* plain alias, comment, undefined, trailing junk *)
  check "plain alias" (field_json "a: &a hello\nx: *a" = Some {|"hello"|});
  check "alias comment"
    (field_json "a: &a hello\nx: *a # c" = Some {|"hello"|});
  check "alias collection"
    (field_json "a: &a [1, 2]\nx: *a" = Some "[1,2]");
  check "undefined alias" (field_json "x: *missing" = None);
  check "undefined alias colon comment literal"
    (field_json "x: *missing # a:b" = Some {|"*missing # a:b"|});
  check "undefined alias colon name literal"
    (field_json "x: *missing:foo" = Some {|"*missing:foo"|});
  check "alias trailing junk"
    (field_json "a: &a hello\nx: *a junk" = None);
  check "alias trailing junk colon literal"
    (field_json "a: &a hello\nx: *a junk:foo"
     = Some {|"*a junk:foo"|});
  (* a tag on an alias errors, whatever the tag *)
  check "str alias" (field_json "a: &a hello\nx: !!str *a" = None);
  check "int alias" (field_json "a: &a 12\nx: !!int *a" = None);
  check "float alias" (field_json "a: &a 1.5\nx: !!float *a" = None);
  check "bool alias" (field_json "a: &a true\nx: !!bool *a" = None);
  check "null alias" (field_json "a: &a ~\nx: !!null *a" = None);
  check "timestamp alias"
    (field_json "a: &a 2020-01-01\nx: !!timestamp *a" = None);
  check "binary alias" (field_json "a: &a aGk=\nx: !!binary *a" = None);
  check "seq alias" (field_json "a: &a [1]\nx: !!seq *a" = None);
  check "map alias" (field_json "a: &a {p: 1}\nx: !!map *a" = None);
  check "set alias" (field_json "a: &a {p: ~}\nx: !!set *a" = None);
  check "omap alias" (field_json "a: &a [{p: 1}]\nx: !!omap *a" = None);
  check "pairs alias" (field_json "a: &a [{p: 1}]\nx: !!pairs *a" = None);
  check "bang alias" (field_json "a: &a hello\nx: ! *a" = None);
  check "unknown tag alias" (field_json "a: &a hello\nx: !foo *a" = None);
  check "unknown verbatim no colon alias"
    (field_json "a: &a hello\nx: !<foo> *a" = None);
  (* an anchor on an alias errors, in either property order *)
  check "anchor alias"
    (field_json "a: &a hello\nx: &b *a\ny: *b" = None);
  check "anchor tag alias"
    (field_json "a: &a hello\nx: &b !!str *a" = None);
  check "tag anchor alias"
    (field_json "a: &a hello\nx: !!str &b *a" = None);
  (* verbatim tags supply the sanitize colon: literal recovery *)
  check "verbatim str alias literal"
    (field_json "a: &a hello\nx: !<tag:yaml.org,2002:str> *a"
     = Some {|"!<tag:yaml.org,2002:str> *a"|});
  check "verbatim int alias literal"
    (field_json "a: &a 12\nx: !<tag:yaml.org,2002:int> *a"
     = Some {|"!<tag:yaml.org,2002:int> *a"|});
  check "unknown verbatim alias literal"
    (field_json "a: &a hello\nx: !<a:b> *a" = Some {|"!<a:b> *a"|});
  check "undefined verbatim alias literal"
    (field_json "x: !<a:b> *missing" = Some {|"!<a:b> *missing"|});
  check "verbatim alias keeps earlier anchor"
    (doc_json "a: &a hello\nx: !<tag:yaml.org,2002:str> *a\ny: *a"
     = Some
         {|{"a":"hello","x":"!<tag:yaml.org,2002:str> *a","y":"hello"}|});
  check "verbatim alias anchor dropped"
    (field_json
       "a: &a hello\nx: &b !<tag:yaml.org,2002:str> *a\ny: *b"
     = None);
  check "sanitize literal keeps earlier definition"
    (doc_json "a: &a old\nx: &a !<tag:yaml.org,2002:str> *a\ny: *a"
     = Some {|{"a":"old","x":"&a !<tag:yaml.org,2002:str> *a","y":"old"}|});
  check "failed node registers no anchor"
    (field_json "x: &a !<tag:yaml.org,2002:int> hello\ny: *a" = None);
  (* a colon in the trailing comment recovers any property *)
  check "str alias colon comment literal"
    (field_json "a: &a hello\nx: !!str *a # a:b"
     = Some {|"!!str *a # a:b"|});
  check "anchor alias colon comment literal"
    (field_json "a: &a hello\nx: &b *a # a:b" = Some {|"&b *a # a:b"|});
  check "bang alias colon comment literal"
    (field_json "a: &a hello\nx: ! *a # a:b" = Some {|"! *a # a:b"|});
  check "seq alias colon comment literal"
    (field_json "a: &a hello\nx: !!seq *a # a:b"
     = Some {|"!!seq *a # a:b"|});
  check "unknown tag alias colon comment literal"
    (field_json "a: &a hello\nx: !foo *a # a:b"
     = Some {|"!foo *a # a:b"|});
  check "unknown verbatim alias colon comment literal"
    (field_json "a: &a hello\nx: !<foo> *a # a:b"
     = Some {|"!<foo> *a # a:b"|});
  check "non-simple key no sanitize"
    (field_json "a: &a hello\nmy-key: !<a:b> *a\nx: 1" = None);
  (* following indented lines join the sanitize block *)
  check "verbatim alias following line"
    (field_json "a: &a hello\nx: !<a:b> *a\n  cont"
     = Some {|"!<a:b> *a\ncont"|});
  check "verbatim alias following indent four"
    (field_json "a: &a hello\nx: !<a:b> *a\n    cont"
     = Some {|"!<a:b> *a\n  cont"|});
  check "verbatim alias following blank interior"
    (field_json "a: &a hello\nx: !<a:b> *a\n\n  cont"
     = Some {|"!<a:b> *a\n\ncont"|});
  check "verbatim alias following trailing blanks"
    (field_json "a: &a hello\nx: !<a:b> *a\n  cont\n\n\ny: 1"
     = Some {|"!<a:b> *a\ncont"|});
  check "verbatim alias following indent one errors"
    (field_json "a: &a hello\nx: !<a:b> *a\n cont" = None);
  check "verbatim alias next key kept"
    (doc_json "a: &a hello\nx: !<a:b> *a\ny: 1"
     = Some {|{"a":"hello","x":"!<a:b> *a","y":1}|});
  (* nested, sequence, flow, following-line, merge positions *)
  check "nested str alias"
    (field_json "a: &a hello\nx:\n  y: !!str *a" = None);
  check "nested verbatim alias no sanitize"
    (field_json "a: &a hello\nx:\n  y: !<a:b> *a" = None);
  check "seq item str alias"
    (field_json "a: &a hello\nx:\n  - !!str *a" = None);
  check "seq item anchor alias"
    (field_json "a: &a hello\nx:\n  - &b *a" = None);
  check "flow str alias"
    (field_json "a: &a hello\nx: [!!str *a]" = None);
  check "flow anchor alias"
    (field_json "a: &a hello\nx: [&b *a, *b]" = None);
  check "flow tag anchor alias"
    (field_json "a: &a hello\nx: [!!str &b *a]" = None);
  check "flow anchor tag alias"
    (field_json "a: &a hello\nx: [&b !!str *a]" = None);
  check "flow int anchor alias"
    (field_json "a: &a 12\nx: [!!int &b *a]" = None);
  check "flow map value str alias"
    (field_json "a: &a hello\nx: {y: !!str *a}" = None);
  check "flow alias plain still works"
    (field_json "a: &a hello\nx: [*a, *a]"
     = Some {|["hello","hello"]|});
  check "bare tag next line alias"
    (field_json "a: &a hello\nx: !!str\n  *a" = None);
  check "bare anchor next line alias"
    (field_json "a: &a hello\nx: &b\n  *a\ny: *b" = None);
  check "empty value next line tagged alias"
    (field_json "a: &a hello\nx:\n  !!str *a" = None);
  check "bare tag next line anchor alias"
    (field_json "a: &a hello\nx: !!str\n  &b *a" = None);
  check "merge tagged alias"
    (field_json "a: &a {p: 1}\nx:\n  <<: !!map *a" = None);
  check "merge plain alias still works"
    (field_json "a: &a {p: 1}\nx:\n  <<: *a" = Some {|{"p":1}|});
  (* alias mapping keys *)
  check "alias key block"
    (doc_json "a: &a mykey\n*a : 1\nx: 2"
     = Some {|{"a":"mykey","mykey":1,"x":2}|});
  check "alias key flow"
    (field_json "a: &a mykey\nx: {*a: 1}" = Some {|{"mykey":1}|});
  check "alias key explicit"
    (doc_json "a: &a mykey\n? *a\n: 1\nx: 2"
     = Some {|{"a":"mykey","mykey":1,"x":2}|});
  check "tagged alias key block"
    (doc_json "a: &a mykey\n!!str *a : 1\nx: 2" = None);
  check "anchored alias key block"
    (doc_json "a: &a mykey\n&b *a : 1\nx: 2" = None);
  check "tagged alias key flow"
    (field_json "a: &a mykey\nx: {!!str *a: 1}" = None);
  check "tagged alias key explicit"
    (doc_json "a: &a mykey\n? !!str *a\n: 1\nx: 2" = None);
  check "undefined alias key block"
    (doc_json "*missing : 1\nx: 2" = None);
  check "undefined alias key flow"
    (field_json "x: {*missing: 1}" = None);
  (* anchor redefinition: latest definition wins, earlier
     aliases keep the value they read *)
  check "redefine"
    (doc_json "a: &a 1\nb: *a\nc: &a 2\nx: *a"
     = Some {|{"a":1,"b":1,"c":2,"x":2}|});
  check "redefine flow"
    (field_json "x: [&a 1, *a, &a 2, *a]" = Some "[1,1,2,2]");
  check "redefine nested"
    (doc_json "a: &a 1\nb:\n  c: &a 2\nx: *a"
     = Some {|{"a":1,"b":{"c":2},"x":2}|});
  check "redefine seq items"
    (field_json "x:\n  - &a 1\n  - *a\n  - &a 2\n  - *a"
     = Some "[1,1,2,2]");
  check "redefine to collection"
    (doc_json "a: &a 1\nb: *a\nc: &a [2]\nx: *a"
     = Some {|{"a":1,"b":1,"c":[2],"x":[2]}|});
  check "redefine from collection"
    (doc_json "a: &a [1]\nb: *a\nc: &a 2\nx: *a"
     = Some {|{"a":[1],"b":[1],"c":2,"x":2}|});
  check "redefine tagged node"
    (doc_json "a: &a 1\nb: !!str &a 12\nx: *a"
     = Some {|{"a":1,"b":"12","x":"12"}|});
  print_endline "par743 ok"

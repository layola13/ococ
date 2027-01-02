(* Slice 30 differential driver (oracle side): openapi
   (402 lines). Scenario-for-scenario mirror of
   slice30_openapi_rattle.inc (probe scenarios from
   probe_openapi.ml plus extras). Prints hex so non-UTF8
   bytes are exact. Compile beside verbatim copies of
   cat-sla lib/json.ml, lib/openapi.ml, lib/which_util.ml,
   lib/global_paths.ml, the provider_bedrock sha256 extract
   (lines 47-176) and the fake openapi_snapshot /
   web_shell_snapshot stubs in this directory:
   ocamlc -w -a -thread -I +unix -o oracle30_openapi
     unix.cma threads.cma json.ml provider_bedrock.ml
     which_util.ml global_paths.ml openapi_snapshot.ml
     web_shell_snapshot.ml openapi.ml oracle_main30_openapi.ml
   where oracle_main30_openapi.ml is this file plus
   let () = slice30_openapi_run (). *)
module O = Openapi

let s30_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s30_p l s = Printf.printf "%s %s\n" l (s30_hex s)
let s30_pj l j = s30_p l (Json.to_string j)
let s30_pb l b = Printf.printf "%s %b\n" l b
let s30_po l = function None -> s30_p l "<none>" | Some s -> s30_p l s
let s30_j s = Json.parse_exn s
let s30_try_pj l f = try s30_pj l (f ()) with Failure m -> s30_p l ("FAIL:" ^ m)
let s30_try_p l f = try s30_p l (f ()) with Failure m -> s30_p l ("FAIL:" ^ m)

let s30_gz_hello =
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\xcb\x48\xcd\xc9\xc9\x57\x48\xaf\xca\x2c\xe0\x02\x00\x39\x7c\x63\x56\x0b\x00\x00\x00"

let s30_gz_empty =
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00"

let slice30_openapi_run () =
  s30_p "prefix" O.prefix;
  s30_pj "rm1" (Json.Object (O.remove_field "a"
    (match s30_j {|{"a":1,"b":2}|} with Json.Object f -> f | _ -> [])));
  s30_pj "rm2" (Json.Object (O.remove_field "x"
    (match s30_j {|{"a":1}|} with Json.Object f -> f | _ -> [])));
  s30_pj "rm3" (Json.Object (O.remove_field "" []));
  s30_pj "rm-dup" (Json.Object (O.remove_field "a"
    [ ("a", Json.Number "1"); ("b", Json.Number "2"); ("a", Json.Number "3") ]));
  List.iteri (fun i s -> s30_pb (Printf.sprintf "isdesc%d" i) (O.is_description (s30_j s));
     s30_po (Printf.sprintf "desc%d" i) (O.description_of (s30_j s)))
    [ {|{"description":"x"}|}; {|{"description":""}|}; {|{"description":1}|}; {|{"description":"x","a":1}|}; {|{"a":1,"description":"x"}|}; {|{}|}; {|"description"|}; {|[{"description":"x"}]|}; {|{"description":null}|}; {|{"description":true}|}; {|{"Description":"x"}|} ];
  let s30_dup_desc =
    Json.Object [ ("description", Json.String "a"); ("description", Json.String "b") ] in
  s30_pb "isdesc-dup" (O.is_description s30_dup_desc);
  s30_po "desc-dup" (O.description_of s30_dup_desc);
  List.iteri (fun i s -> s30_pj (Printf.sprintf "lift%d" i) (O.lift_parameter (s30_j s)))
    [ {|{"name":"p","schema":{"type":"string","description":"D"}}|}; {|{"name":"p","description":"keep","schema":{"description":"D"}}|}; {|{"name":"p","description":null,"schema":{"description":"D"}}|}; {|{"name":"p","description":0,"schema":{"description":"D"}}|}; {|{"name":"p"}|}; {|{"name":"p","schema":"str"}|}; {|{"name":"p","schema":null}|}; {|{"name":"p","schema":{"type":"string"}}|}; {|{"name":"p","schema":{"description":42}}|}; {|{"name":"p","schema":{"description":""}}|}; {|{"schema":{"allOf":[{"description":"A"},{"type":"string"}],"description":"S"}}|}; {|{"schema":{"allOf":[{"type":"string"},{"description":"A"},{"description":"B"}]}}|}; {|{"schema":{"allOf":[{"description":"A"}]}}|}; {|{"schema":{"allOf":[{"description":"A"},{"type":"string"}]}}|}; {|{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"}]}}|}; {|{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}|}; {|{"schema":{"allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}|}; {|{"schema":{"allOf":"nope","description":"S"}}|}; {|{"schema":{"allOf":[{"description":1},{"type":"string"}],"description":"S"}}|}; {|{"schema":{"allOf":[{"description":"A","x":1}],"description":"S"}}|}; {|{"schema":{"allOf":[],"description":"S"}}|}; {|{"schema":{"allOf":[{"description":"A"},"str"]}}|}; {|{"schema":{"allOf":[{"description":"A"},null]}}|}; {|{"schema":{"allOf":[{"description":"A"},[{"description":"inner"}]]}}|}; {|"param"|}; {|42|}; {|null|}; {|[{"schema":{"description":"D"}}]|}; {|{"z":1,"schema":{"description":"D"},"a":2}|}; {|{"schema":{"description":42,"allOf":[{"description":"A"}]}}|}; {|{"schema":{"allOf":[{"description":"A"},{"description":"B"},{"type":"string"}]}}|}; {|{"schema":[]}|}; {|{"description":"x","schema":{"allOf":[{"description":"A"}]}}|} ];
  s30_pj "lift-dup-schema" (O.lift_parameter (Json.Object
    [ ("schema", Json.Object [ ("description", Json.String "D"); ("type", Json.String "s") ]);
      ("schema", Json.Object [ ("description", Json.String "E") ]) ]));
  s30_pj "lift-dup-schema2" (O.lift_parameter (Json.Object
    [ ("schema", Json.String "first");
      ("schema", Json.Object [ ("description", Json.String "E") ]) ]));
  s30_pj "lift-dup-in-schema" (O.lift_parameter (Json.Object
    [ ("schema", Json.Object
        [ ("description", Json.String "first");
          ("description", Json.String "second");
          ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A1") ] ]);
          ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A2") ] ]) ]) ]));
  List.iteri (fun i s -> s30_pj (Printf.sprintf "lifts%d" i) (O.lift_parameter_descriptions (s30_j s)))
    [ {|{"paths":{"/a":{"get":{"parameters":[{"schema":{"description":"D"}}],"x":1},"post":{"parameters":[]}}}}|}; {|{"paths":{"/a":{"get":{"parameters":"no"}}}}|}; {|{"paths":{"/a":{"get":{}}}}|}; {|{"paths":{"/a":"item"}}|}; {|{"paths":{"/a":{"get":"op"}}}|}; {|{"paths":"no"}|}; {|{"other":1}|}; {|"doc"|}; {|{"paths":{}}|}; {|{"z":0,"paths":{"/a":{"get":{"parameters":[{"name":"p","schema":{"allOf":[{"description":"A"},{"$ref":"#/components/schemas/Foo"}]}}]}}},"a":1}|}; {|{"paths":{"/a":{"get":{"parameters":[1,"x",null]}}}}|} ];
  s30_pj "lifts-dup-paths" (O.lift_parameter_descriptions (Json.Object
    [ ("paths", Json.Object [ ("/a", Json.Object [ ("get", Json.Object
          [ ("parameters", Json.Array [ Json.Object
              [ ("schema", Json.Object [ ("description", Json.String "D") ]) ] ]) ]) ]) ]);
      ("paths", Json.Object []) ]));
  List.iteri (fun i (a, b) -> s30_pb (Printf.sprintf "sw%d" i) (O.starts_with a b))
    [ ({||}, {||}); ({||}, {|x|}); ({|ab|}, {|abc|}); ({|abc|}, {|ab|}); ({|AB|}, {|abc|}); ({|a|}, {|a|}) ];
  List.iteri (fun i s -> s30_po (Printf.sprintf "ref%d" i) (O.ref_name (s30_j s)))
    [ {|"#/components/schemas/Foo"|}; {|"#/components/schemas/"|}; {|"#/components/schemas"|}; {|"#/components/schemas/Foo/Bar"|}; {|"x#/components/schemas/Foo"|}; {|"#/Components/schemas/Foo"|}; {|42|}; {|null|}; {|""|}; {|"#/components/schemas/Foo "|} ];
  List.iteri (fun i s -> s30_pj (Printf.sprintf "ren%d" i) (O.rename_refs (fun n -> if n = "Foo" then "Bar" else n ^ "!") (s30_j s)))
    [ {|{"$ref":"#/components/schemas/Foo"}|}; {|{"$ref":"#/components/schemas/Other","x":{"$ref":"#/components/schemas/Foo"}}|}; {|[{"$ref":"#/components/schemas/Foo"},"#/components/schemas/Foo"]|}; {|{"$ref":42}|}; {|{"$ref":"#/other/Foo"}|}; {|{" $ref":"#/components/schemas/Foo","$ref ":"#/components/schemas/Foo"}|}; {|{"a":"#/components/schemas/Foo"}|}; {|"str"|}; {|42|}; {|{"$ref":"#/components/schemas/"}|} ];
  s30_pj "ren-dup" (O.rename_refs (fun n -> if n = "Foo" then "Bar" else n ^ "!")
    (Json.Object [ ("$ref", Json.String "#/components/schemas/Foo");
                   ("$ref", Json.String "#/components/schemas/Other") ]));
  s30_pj "ren-empty" (O.rename_refs (fun _ -> "") (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_pj "ren-id" (O.rename_refs (fun n -> n) (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  List.iteri (fun i s -> s30_try_pj (Printf.sprintf "can%d" i) (fun () -> O.canonical [] [] (s30_j s)))
    [ {|{"b":1,"a":2,"A":3,"a0":4}|}; {|{"b":{"d":1,"c":2},"a":[{"y":1,"x":2}]}|}; {|{"$ref":"#/components/schemas/Foo"}|}; {|[]|}; {|{}|}; {|{"":1,"a":2}|}; {|{"z":1,"\u00e9":2,"a":3}|}; {|[{"b":1,"a":2},3,"x",null,true]|} ];
  s30_pj "can-dup" (O.canonical [] [] (Json.Object
    [ ("b", Json.Number "1"); ("a", Json.Number "2");
      ("b", Json.Number "3"); ("a", Json.Number "4") ]));
  let s30_inline = [ ("Foo", s30_j {|{"type":"string"}|});
                     ("Bar", s30_j {|{"$ref":"#/components/schemas/Foo","x":1}|}) ] in
  s30_try_pj "can-inline1" (fun () -> O.canonical s30_inline [] (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline2" (fun () -> O.canonical s30_inline [] (s30_j {|{"$ref":"#/components/schemas/Bar"}|}));
  s30_try_pj "can-inline-sibling" (fun () -> O.canonical s30_inline []
    (s30_j {|{"a":{"$ref":"#/components/schemas/Foo"},"b":{"$ref":"#/components/schemas/Foo"}}|}));
  s30_try_pj "can-inline-otherkey" (fun () -> O.canonical s30_inline [] (s30_j {|{"x":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline-missing" (fun () -> O.canonical s30_inline [] (s30_j {|{"$ref":"#/components/schemas/Nope"}|}));
  s30_try_pj "can-inline-self" (fun () -> O.canonical
    [ ("Foo", s30_j {|{"$ref":"#/components/schemas/Foo"}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline-mutual" (fun () -> O.canonical
    [ ("A", s30_j {|{"$ref":"#/components/schemas/B"}|});
      ("B", s30_j {|{"$ref":"#/components/schemas/A"}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/A"}|}));
  s30_try_pj "can-inline-otherkey-rec" (fun () -> O.canonical
    [ ("Foo", s30_j {|{"x":{"$ref":"#/components/schemas/Foo"}}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-inline-dup" (fun () -> O.canonical
    [ ("Foo", s30_j {|{"v":1}|}); ("Foo", s30_j {|{"v":2}|}) ] []
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_pj "can-seen" (fun () -> O.canonical s30_inline [ "Foo" ]
    (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_try_p "shape1" (fun () -> O.shape (s30_j {|{"b":1,"a":"x\ny"}|}));
  s30_try_p "shape-inline" (fun () -> O.shape ~inline:s30_inline (s30_j {|{"$ref":"#/components/schemas/Bar"}|}));
  s30_try_p "shape-num" (fun () -> O.shape (s30_j {|{"v":1.0}|}));
  List.iteri (fun i s ->
    s30_p (Printf.sprintf "ssd%d" i) (O.strip_suffix_digits s);
    s30_p (Printf.sprintf "sud%d" i) (O.strip_underscore_digits s);
    s30_po (Printf.sprintf "enc%d" i) (O.encoded_base s))
    [ {||}; {|123|}; {|a123|}; {|a1b2|}; {|a_1|}; {|Union_|}; {|Union_12|}; {|0|}; {|a_|}; {|a|}; {|_1|}; {|_|}; {|a_1_2|}; {|a__1|}; {|a_1b|}; {|a1|}; {|_123|}; {|a_0|}; {|FooEncoded_2|}; {|FooEncoded_|}; {|Encoded_2|}; {|Encoded|}; {|xEncoded_2x|}; {|Encoded_2_3|}; {|encoded_2|}; {|FooEncoded2|}; {|FooEncoded__2|}; {|_Encoded_1|}; {|a_b_|}; {|a_1_|}; {|__|}; {|FooEncoded_0|}; {|EncodedEncoded_9|} ];
  List.iteri (fun i s -> s30_pj (Printf.sprintf "schemas%d" i) (Json.Object (O.schemas_of (s30_j s)));
     s30_pj (Printf.sprintf "with%d" i) (O.with_schemas (s30_j s) [ ("New", s30_j {|{"type":"string"}|}) ]))
    [ {|{"components":{"schemas":{"Foo":{"type":"string"}},"other":1},"paths":{}}|}; {|{"components":{"other":1}}|}; {|{"components":"no"}|}; {|{"components":{"schemas":"no"}}|}; {|{}|}; {|"doc"|}; {|{"components":{"schemas":{}}}|}; {|{"components":{"schemas":{"B":{},"A":{}}}}|} ];
  let s30_dup_comp = Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object [ ("A", Json.Null) ]);
                                   ("schemas", Json.Object []) ]);
      ("components", Json.Object [ ("schemas", Json.Object [ ("B", Json.Null) ]) ]);
      ("components", Json.String "no") ] in
  s30_pj "schemas-dup" (Json.Object (O.schemas_of s30_dup_comp));
  s30_pj "with-dup" (O.with_schemas s30_dup_comp [ ("New", Json.Null) ]);
  List.iteri (fun i s -> s30_pj (Printf.sprintf "collapse%d" i) (O.collapse_copies (s30_j s)))
    [ {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"}}},"paths":{"/a":{"get":{"responses":{"200":{"content":{"x":{"schema":{"$ref":"#/components/schemas/Foo_1"}}}}}}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"}}}}|}; {|{"components":{"schemas":{"Foo_1":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_0":{"type":"string"},"Foo_01":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"b":1,"a":2},"Foo_1":{"a":2,"b":1}}}}|}; {|{"components":{"schemas":{"Foo":{"v":1},"Foo_1":{"v":1.0}}}}|}; {|{"components":{"schemas":{"Foo":{"$ref":"#/components/schemas/Foo_1"},"Foo_1":{"$ref":"#/components/schemas/Foo"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"},"Foo_1_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"},"Foo_1_2":{"type":"number"}}}}|}; {|{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"number"}}}}|}; {|{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"string"}}}}|}; {|{}|}; {|{"components":{"schemas":"no"}}|}; {|{"components":{"schemas":{"Foo":{"type":"string"}}},"x":{"$ref":"#/components/schemas/Foo_9"}}|}; {|{"components":{"schemas":{"Foo_2":{"type":"string"},"Foo":{"type":"string"}}}}|}; {|{"components":{"schemas":{"A_1":{"type":"string"},"A":{"type":"string"},"B_1":{"type":"number"},"B":{"type":"string"}}}}|} ];
  s30_pj "collapse-dup" (O.collapse_copies (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo_1", Json.Object [ ("type", Json.String "string") ]);
          ("Foo_1", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));
  List.iteri (fun i s -> s30_try_pj (Printf.sprintf "stab%d" i) (fun () -> O.stabilize (s30_j s)))
    [ {|{"components":{"schemas":{"Foo":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"number"}}},"x":{"$ref":"#/components/schemas/Union_1"}}|}; {|{"components":{"schemas":{"Union_1":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Objects_":{},"Objects_3":{"type":"string"},"Arrays_":{},"Arrays_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union":{"type":"string"},"Union_1x":{"type":"string"}}}}|}; {|{"components":{"schemas":{"FooEncoded":{"type":"string"},"FooEncoded_2":{"type":"number"}}}}|}; {|{"components":{"schemas":{"FooEncoded_2":{"type":"number"}}}}|}; {|{"components":{"schemas":{"FooEncoded":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_1"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"},"Union_3":{"$ref":{"type":"string"}}}}}|}; {|{"components":{"schemas":{"Zed":{},"Alpha":{},"Foo":{"type":"string"},"Foo_1":{"type":"string"}}}}|}; {|{"components":{"schemas":"no"}}|}; {|{}|}; {|{"paths":{"/a":{"get":{"x":{"$ref":"#/components/schemas/Union_1"}}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_12":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"BarEncoded_1":{"type":"string"},"BarEncoded":{"type":"number"}}}}|}; {|{"components":{"schemas":{"FooEncoded_1":{"type":"string"},"FooEncoded_2":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Foo"},"Foo":{"type":"string"}}}}|}; {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Missing"}}}}|}; {|{"components":{"schemas":{"Arrays_":{},"Arrays_10":{"items":{"$ref":"#/components/schemas/Arrays_11"}},"Arrays_11":{"type":"string"}}}}|} ];
  s30_try_pj "stab-dup-anon" (fun () -> O.stabilize (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Union_", Json.Object []);
          ("Union_1", Json.Object [ ("type", Json.String "string") ]);
          ("Union_1", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));
  s30_try_pj "stab-dup-plain" (fun () -> O.stabilize (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));
  s30_try_pj "stab-dup-plain-eq" (fun () -> O.stabilize (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo", Json.Object [ ("type", Json.String "string") ]) ]) ]) ]));
  List.iteri (fun i s -> s30_po (Printf.sprintf "b64-%d" i) (O.base64_decode s))
    [ {||}; {|QQ==|}; {|QUE=|}; {|QUFB|}; {|QQ|}; {|QQ=|}; {|QQ==QQ==|}; {|Q===|}; {|=QQ=|}; {|QQ=Q|}; {|QUFB====|}; {|Q Q=|}; {|-_==|}; {|QR==|}; {|Q/==|}; {|qq==|}; {|QUJDRA==|}; {|QUJDREVG|}; {|////|}; {|++++|}; {|0000|}; {|zzzz|}; {|QQ==QQ|}; {|====|}; {|A===|}; {|AB=C|}; {|ABC=|}; {|AB==CD==|}; {|QUJDRA|}; {|QUJDREY=|} ];
  s30_po "b64-nonutf8" (O.base64_decode "\xff\xff\xff\xff");
  s30_po "b64-newline" (O.base64_decode "QQ==\n");
  s30_po "gz-hello" (O.gunzip_text s30_gz_hello);
  s30_po "gz-empty-member" (O.gunzip_text s30_gz_empty);
  s30_po "gz-empty-input" (O.gunzip_text "");
  s30_po "gz-garbage" (O.gunzip_text "not gzip at all");
  s30_po "gz-truncated" (O.gunzip_text (String.sub s30_gz_hello 0 20));
  s30_po "gz-trailing" (O.gunzip_text (s30_gz_hello ^ "junk"));
  s30_po "gz-concat" (O.gunzip_text (s30_gz_hello ^ s30_gz_hello));
  s30_po "gz-concat-empty" (O.gunzip_text (s30_gz_empty ^ s30_gz_hello));
  (match O.document_text () with
   | None -> s30_p "doc" "<none>"
   | Some s -> Printf.printf "doc len=%d sum=%d first=%s last=%s\n"
       (String.length s)
       (String.fold_left (fun a c -> a + Char.code c) 0 s)
       (s30_hex (String.sub s 0 20))
       (s30_hex (String.sub s (String.length s - 20) 20)));
  (match O.document_text () with
   | None -> s30_p "doc2" "<none>"
   | Some s -> Printf.printf "doc2 len=%d\n" (String.length s));
  (match O.web_shell_text () with
   | None -> s30_p "web" "<none>"
   | Some s -> Printf.printf "web len=%d sum=%d first=%s last=%s\n"
       (String.length s)
       (String.fold_left (fun a c -> a + Char.code c) 0 s)
       (s30_hex (String.sub s 0 12))
       (s30_hex (String.sub s (String.length s - 12) 12)));
  (match O.web_shell_text () with
   | None -> s30_p "web2" "<none>"
   | Some s -> Printf.printf "web2 len=%d\n" (String.length s))
let () = slice30_openapi_run ()

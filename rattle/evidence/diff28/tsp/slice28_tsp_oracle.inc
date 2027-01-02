(* Slice 28 differential driver (oracle side); probe scenarios plus x01-x20 counterexamples: tool_schema_projection full module.
   Oracle verbatim json.ml + tool_schema_projection.ml alongside.
   Prints hex so non-UTF8 / escapes are exact. *)
module T = Tool_schema_projection

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let pj l j = p l (Json.to_string j)
let poj l = function None -> p l "<none>" | Some j -> pj l j

let parse s =
  match Json.parse s with
  | Ok j -> j
  | Error e -> failwith (Json.error_to_string e)

let obj fs = Json.Object fs
let str s = Json.String s
let num s = Json.Number s
let arr xs = Json.Array xs

let san_name = function
  | None -> "<none>"
  | Some T.Gemini -> "Gemini"
  | Some T.Moonshot -> "Moonshot"
  | Some T.No_sanitizer -> "No_sanitizer"

let rec show_entries entries =
  String.concat ";"
    (List.map
       (function
         | T.Tool t -> "tool:" ^ t.name ^ "=" ^ Json.to_string t.input_schema
         | T.Namespace ns ->
             "ns:" ^ ns.name ^ "=[" ^ show_entries ns.tools ^ "]")
       entries)

let mc label ?sanitizer ?protocol_sanitizer model schema =
  pj label
    (T.model_compatibility ?sanitizer ?protocol_sanitizer ~model_id:model
       (parse schema))

let rec deep_props n =
  if n = 0 then parse {|{"type":"string","exclusiveMinimum":true,"minimum":5}|}
  else
    obj
      [ ("type", str "object");
        ("properties", obj [ ("a", deep_props (n - 1)) ]);
        ("required", arr [ str "a"; str "missing" ]) ]

let rec deep_arr n =
  if n = 0 then parse {|{"$ref":"#"}|} else arr [ deep_arr (n - 1) ]

let slice28_tsp_run () =
  (* constants / basics *)
  p "c01" (String.concat "," T.schema_maps);
  p "c02" (String.concat "," T.values);
  p "c03" (String.concat "," T.annotation_keywords);
  pb "c04" (T.is_record (parse "{}"));
  pb "c05" (T.is_record (parse "[]"));
  pb "c06" (T.is_record Json.Null);
  pi "c07" (List.length (T.fields (parse {|{"a":1,"a":2}|})));
  pi "c08" (List.length (T.fields (parse "[1]")));
  pj "c09"
    (T.map_values (parse {|{"a":1,"b":2}|}) (fun v k -> arr [ str k; v ]));
  pj "c10" (T.map_values (parse "[1]") (fun v _ -> v));
  pj "c11"
    (T.map_values
       (obj [ ("a", num "1"); ("a", num "2") ])
       (fun v k -> arr [ str k; v ]));

  (* gemini_node *)
  pj "g01" (T.gemini_node (parse {|{"type":"object","properties":{"a":{"type":"string"}}}|}));
  pj "g02" (T.gemini_node (parse {|[{"items":[{"type":"string"}]},5,"x",null,true]|}));
  pj "g03" (T.gemini_node (parse {|{"const":{"items":[{"type":"string"}]},"default":{"exclusiveMinimum":true,"minimum":1},"enum":[{"items":[]}],"examples":[{"items":[]}],"dependentRequired":{"a":["b"]}}|}));
  pj "g04" (T.gemini_node (parse {|{"properties":{"a":{"items":[{"type":"string"}]}},"patternProperties":{"^x":{"items":[]}},"$defs":{"d":{"items":[]}},"definitions":{"e":{"items":[]}},"dependentSchemas":{"f":{"items":[]}},"dependencies":{"h":{"items":[]}}}|}));
  pj "g05" (T.gemini_node (parse {|{"properties":"nope","$defs":[ {"items":[]} ],"dependencies":5}|}));
  pj "g06" (T.gemini_node (parse {|{"properties":{"a":{},"b":{}},"required":["a","c",5,null,"b","a"]}|}));
  pj "g07" (T.gemini_node (parse {|{"required":["a"]}|}));
  pj "g08" (T.gemini_node (parse {|{"properties":[1],"required":["a"]}|}));
  pj "g09" (T.gemini_node (parse {|{"properties":{"a":{}},"required":"a"}|}));
  pj "g10" (T.gemini_node (parse {|{"exclusiveMinimum":true,"minimum":5}|}));
  pj "g11" (T.gemini_node (parse {|{"minimum":5,"exclusiveMinimum":true}|}));
  pj "g12" (T.gemini_node (parse {|{"exclusiveMinimum":true}|}));
  pj "g13" (T.gemini_node (parse {|{"exclusiveMinimum":true,"minimum":"5"}|}));
  pj "g14" (T.gemini_node (parse {|{"exclusiveMinimum":false,"minimum":5}|}));
  pj "g15" (T.gemini_node (parse {|{"exclusiveMinimum":5,"minimum":1}|}));
  pj "g16" (T.gemini_node (parse {|{"exclusiveMaximum":true,"maximum":9.50}|}));
  pj "g17" (T.gemini_node (parse {|{"maximum":9,"exclusiveMaximum":false}|}));
  pj "g18" (T.gemini_node (parse {|{"exclusiveMaximum":"x","maximum":9}|}));
  pj "g19" (T.gemini_node (parse {|{"items":[{"type":"string"},{"type":"number"}]}|}));
  pj "g20" (T.gemini_node (parse {|{"items":{"type":"string"}}|}));
  pj "g21" (T.gemini_node (parse {|{"items":[]}|}));
  pj "g22" (T.gemini_node (parse {|{"items":[{"type":"string"}],"additionalItems":{"type":"boolean"}}|}));
  pj "g23" (T.gemini_node (parse {|{"additionalItems":{"items":[]}}|}));
  pj "g24" (T.gemini_node (parse {|{"items":{"type":"string"},"additionalItems":{"type":"boolean"}}|}));
  pj "g25" (T.gemini_node (parse {|{"type":["string","null"],"anyOf":[{"items":[]},{"exclusiveMinimum":true,"minimum":2}],"allOf":[{"items":[]}],"not":{"items":[]}}|}));
  pj "g26" (T.gemini_node (parse {|{"$ref":"#/$defs/x","description":"keep","items":[]}|}));
  pj "g27"
    (T.gemini_node
       (obj
          [ ("minimum", num "1"); ("minimum", num "2");
            ("exclusiveMinimum", Json.Bool true) ]));
  pj "g28"
    (T.gemini_node
       (obj
          [ ("exclusiveMinimum", Json.Bool false);
            ("exclusiveMinimum", Json.Bool true); ("minimum", num "3") ]));
  pj "g29"
    (T.gemini_node
       (obj
          [ ("properties", obj [ ("a", obj []) ]);
            ("properties", obj [ ("b", obj []) ]);
            ("required", arr [ str "a"; str "b" ]) ]));
  pj "g30" (T.gemini_node (parse {|{"properties":{"a":{"properties":{"b":{}},"required":["b","c"]}},"required":["a"]}|}));
  pj "g31" (T.gemini_node (str "plain"));
  pj "g32" (T.gemini_node (num "1.50e2"));
  pj "g33" (T.gemini_node Json.Null);
  pj "g34" (T.gemini_node (parse {|{"items":[[{"items":[]}]]}|}));
  pj "g35" (T.gemini_node (parse {|{"additionalItems":false,"items":[true]}|}));
  pj "g36" (T.gemini_node (parse {|{"exclusiveMinimum":true,"minimum":5,"exclusiveMaximum":true,"maximum":9,"type":"number"}|}));

  (* cut_loops direct *)
  pj "k01" (T.cut_loops (parse {|{"$ref":"#"}|}) "#" false);
  pj "k02" (T.cut_loops (parse {|{"$ref":"#"}|}) "#" true);
  pj "k03" (T.cut_loops (parse {|{"$ref":"#/other","x":1}|}) "#" false);
  pj "k04" (T.cut_loops (parse {|{"$ref":5}|}) "#" false);
  pj "k05" (T.cut_loops (parse {|{"type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}|}) "#" false);
  pj "k06" (T.cut_loops (parse {|{"type":"object","properties":{"a":{"$ref":"#"}},"required":[]}|}) "#" false);
  pj "k07" (T.cut_loops (parse {|{"type":"object","properties":{"a":{"$ref":"#"}}}|}) "#" false);
  pj "k08" (T.cut_loops (parse {|{"properties":{"a":{"$ref":"#"}},"required":"a"}|}) "#" false);
  pj "k09" (T.cut_loops (parse {|{"properties":{"a":{"$ref":"#"}},"required":[5,null]}|}) "#" false);
  pj "k10" (T.cut_loops (parse {|{"type":"array","items":{"$ref":"#"}}|}) "#" false);
  pj "k11" (T.cut_loops (parse {|{"type":"array","items":{"$ref":"#"},"minItems":1}|}) "#" false);
  pj "k12" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":0}|}) "#" false);
  pj "k13" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":-2}|}) "#" false);
  pj "k14" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":"1"}|}) "#" false);
  pj "k15" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":0.5}|}) "#" false);
  pj "k16" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":1e-9}|}) "#" false);
  pj "k17" (T.cut_loops (parse {|{"allOf":[{"$ref":"#"}]}|}) "#" false);
  pj "k18" (T.cut_loops (parse {|{"anyOf":[{"$ref":"#"}]}|}) "#" true);
  pj "k19" (T.cut_loops (parse {|{"const":{"$ref":"#"},"default":{"$ref":"#"},"enum":[{"$ref":"#"}]}|}) "#" false);
  pj "k20" (T.cut_loops (parse {|{"$defs":{"a":{"$ref":"#"}},"properties":{"b":{"$ref":"#"}},"required":["b"]}|}) "#" false);
  pj "k21" (T.cut_loops (parse {|{"properties":"nope","items":{"$ref":"#"},"minItems":2}|}) "#" false);
  pj "k22" (T.cut_loops (arr [ parse {|{"$ref":"#"}|}; str "x" ]) "#" false);
  pj "k23" (T.cut_loops (parse {|{"properties":{"a":{"properties":{"b":{"$ref":"#"}},"required":["b"]}},"required":[]}|}) "#" false);
  pj "k24" (T.cut_loops (parse {|{"properties":{"a":{"items":{"$ref":"#"},"minItems":3}},"required":[]}|}) "#" false);
  pj "k25" (T.cut_loops (parse {|{"items":{"properties":{"a":{"$ref":"#"}},"required":["a"]},"minItems":0}|}) "#" false);
  pj "k26"
    (T.cut_loops
       (obj
          [ ("$ref", str "#"); ("$ref", str "#/other") ])
       "#" false);
  pj "k27"
    (T.cut_loops
       (obj
          [ ("required", arr [ str "a" ]); ("required", arr []);
            ("properties", obj [ ("a", obj [ ("$ref", str "#") ]) ]) ])
       "#" false);
  pj "k28" (T.cut_loops (parse {|{"dependentSchemas":{"a":{"$ref":"#"}},"patternProperties":{"^x":{"$ref":"#"}},"dependencies":{"b":{"$ref":"#"}}}|}) "#" false);
  pj "k29" (T.cut_loops (parse {|{"items":{"$ref":"#"},"minItems":null}|}) "#" false);
  pj "k30" (T.cut_loops (str "#") "#" false);

  (* gemini *)
  pj "gm01" (T.gemini (parse {|{"type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}|}));
  pj "gm02" (T.gemini (parse {|{"type":"object","properties":{"a":{"$ref":"#"}}}|}));
  pj "gm03" (T.gemini (parse {|{"$defs":{"node":{"type":"object","properties":{"next":{"$ref":"#/$defs/node"}},"required":["next"]}},"type":"object","properties":{"root":{"$ref":"#/$defs/node"}},"required":["root"]}|}));
  pj "gm04" (T.gemini (parse {|{"$defs":{"node":{"type":"object","properties":{"next":{"$ref":"#/$defs/node"}}}}}|}));
  pj "gm05" (T.gemini (parse {|{"definitions":{"node":{"allOf":[{"$ref":"#/definitions/node"}]}}}|}));
  pj "gm06" (T.gemini (parse {|{"$defs":{"a":{"$ref":"#/$defs/b"},"b":{"$ref":"#/$defs/a"}}}|}));
  pj "gm07" (T.gemini (parse {|{"$defs":{"a/b~c":{"properties":{"x":{"$ref":"#/$defs/a/b~c"}},"required":["x"]}}}|}));
  pj "gm08" (T.gemini (parse {|[{"items":[]}]|}));
  pj "gm09" (T.gemini (str "x"));
  pj "gm10" (T.gemini Json.Null);
  pj "gm11" (T.gemini (num "5"));
  pj "gm12" (T.gemini (Json.Bool true));
  pj "gm13" (T.gemini (parse {|{"$defs":"nope","properties":{"a":{"$ref":"#"}}}|}));
  pj "gm14" (T.gemini (parse {|{"$defs":{"a":{"items":[{"$ref":"#/$defs/a"}],"minItems":1}}}|}));
  pj "gm15" (T.gemini (parse {|{"$defs":{"a":{"items":{"$ref":"#/$defs/a"}}}}|}));
  pj "gm16" (T.gemini (parse {|{"$defs":{"a":{"const":{"$ref":"#/$defs/a"}}},"const":{"$ref":"#"}}|}));
  pj "gm17"
    (T.gemini
       (obj
          [ ("$defs", obj [ ("a", obj [ ("$ref", str "#/$defs/a") ]) ]);
            ("$defs", obj [ ("b", obj [ ("$ref", str "#/$defs/b") ]) ]) ]));
  pj "gm18" (T.gemini (parse {|{"type":"array","items":{"$ref":"#"},"minItems":2}|}));
  pj "gm19" (T.gemini (parse {|{"type":"array","items":{"$ref":"#"}}|}));
  pj "gm20" (T.gemini (parse {|{}|}));

  (* tuple_items / enum_type *)
  pj "t01" (T.tuple_items []);
  pj "t02" (T.tuple_items [ parse {|{"type":"string"}|} ]);
  pj "t03" (T.tuple_items [ parse {|{"type":"string"}|}; parse {|{"type":"number"}|} ]);
  pj "t04" (T.tuple_items [ parse {|{"$ref":"#/x","type":"string"}|}; parse {|{"enum":[1,null]}|} ]);
  poj "e01" (T.enum_type []);
  poj "e02" (T.enum_type [ num "1"; num "2.0" ]);
  poj "e03" (T.enum_type [ Json.Null; str "a" ]);
  poj "e04" (T.enum_type [ str "a"; Json.Null; str "b" ]);
  poj "e05" (T.enum_type [ Json.Null; str "a"; num "1" ]);
  poj "e06" (T.enum_type [ str "a"; num "1" ]);
  poj "e07" (T.enum_type [ Json.Null ]);
  poj "e08" (T.enum_type [ Json.Null; Json.Null ]);
  poj "e09"
    (T.enum_type
       [ Json.Bool true; arr []; obj []; num "1"; str "s"; Json.Null ]);
  poj "e10" (T.enum_type [ arr []; arr [ num "1" ] ]);

  (* moonshot_node / moonshot *)
  pj "m01" (T.moonshot_node (parse {|{"$ref":"#/x","type":"string","description":"drop"}|}));
  pj "m02" (T.moonshot_node (parse {|{"$ref":5,"type":"string"}|}));
  pj "m03" (T.moonshot_node (parse {|{"enum":["a","b"]}|}));
  pj "m04" (T.moonshot_node (parse {|{"enum":["a",null]}|}));
  pj "m05" (T.moonshot_node (parse {|{"type":"string","enum":["a",null]}|}));
  pj "m06" (T.moonshot_node (parse {|{"enum":"a"}|}));
  pj "m07" (T.moonshot_node (parse {|{"enum":[]}|}));
  pj "m08" (T.moonshot_node (parse {|{"description":"d","enum":[1,2]}|}));
  pj "m09" (T.moonshot_node (parse {|{"const":{"$ref":"#/x"},"default":{"enum":[1,null]},"examples":[{"$ref":"#/y"}],"dependentRequired":{"a":["b"]}}|}));
  pj "m10" (T.moonshot_node (parse {|{"properties":{"a":{"enum":[1,null]}},"$defs":{"d":{"$ref":"#/z","x":1}},"dependencies":{"h":{"unevaluatedItems":false}}}|}));
  pj "m11" (T.moonshot_node (parse {|{"properties":"nope","$defs":[{"enum":[1]}]}|}));
  pj "m12" (T.moonshot_node (parse {|{"items":[{"type":"string"},{"type":"number"}]}|}));
  pj "m13" (T.moonshot_node (parse {|{"items":[{"type":"string"}]}|}));
  pj "m14" (T.moonshot_node (parse {|{"items":[]}|}));
  pj "m15" (T.moonshot_node (parse {|{"items":{"type":"string"}}|}));
  pj "m16" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}]}|}));
  pj "m17" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}],"items":{"type":"number"}}|}));
  pj "m18" (T.moonshot_node (parse {|{"items":{"type":"number"},"prefixItems":[{"type":"string"}]}|}));
  pj "m19" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}],"items":[{"type":"number"},{"type":"boolean"}]}|}));
  pj "m20" (T.moonshot_node (parse {|{"prefixItems":[],"items":{"type":"number"}}|}));
  pj "m21" (T.moonshot_node (parse {|{"prefixItems":"x"}|}));
  pj "m22" (T.moonshot_node (parse {|{"prefixItems":"x","items":{"type":"number"}}|}));
  pj "m23" (T.moonshot_node (parse {|{"items":{"type":"number"},"prefixItems":"x"}|}));
  pj "m24" (T.moonshot_node (parse {|{"prefixItems":[{"type":"string"}],"items":"scalar"}|}));
  pj "m25" (T.moonshot_node (parse {|{"unevaluatedItems":false,"type":"array","items":{"unevaluatedItems":true,"type":"string"}}|}));
  pj "m26" (T.moonshot_node (parse {|{"type":["string","null"],"anyOf":[{"enum":[1,null]},{"$ref":"#/a","x":1}]}|}));
  pj "m27" (T.moonshot_node (arr [ parse {|{"enum":[1,null]}|}; num "5" ]));
  pj "m28"
    (T.moonshot_node
       (obj
          [ ("type", str "string"); ("type", str "number");
            ("enum", arr [ num "1"; Json.Null ]) ]));
  pj "m29"
    (T.moonshot_node
       (obj
          [ ("enum", arr [ str "a" ]); ("enum", arr [ num "1"; Json.Null ]) ]));
  pj "m30"
    (T.moonshot_node
       (obj
          [ ("$ref", str "#/first"); ("$ref", str "#/second");
            ("type", str "string") ]));
  pj "m31" (T.moonshot (parse {|[{"enum":[1]}]|}));
  pj "m32" (T.moonshot (str "x"));
  pj "m33" (T.moonshot Json.Null);
  pj "m34" (T.moonshot (parse {|{}|}));
  pj "m35" (T.moonshot_node (parse {|{"items":[{"prefixItems":[{"type":"string"}],"items":{"type":"number"}}]}|}));

  (* object_root *)
  pj "o01" (T.object_root (parse {|{}|}));
  pj "o02" (T.object_root (parse {|{"type":"object","properties":{}}|}));
  pj "o03" (T.object_root (parse {|{"type":"string"}|}));
  pj "o04" (T.object_root (parse {|{"type":["object","null"]}|}));
  pj "o05" (T.object_root (parse {|{"type":null}|}));
  pj "o06" (T.object_root (parse {|{"not":{"type":"null"},"title":"T"}|}));
  pj "o07" (T.object_root (parse {|{"type":"object","not":{"type":"null"},"title":"T"}|}));
  pj "o08" (T.object_root (parse {|{"type":"string","not":{"type":"null"}}|}));
  pj "o09" (T.object_root (parse {|{"not":{"type":"null","x":1}}|}));
  pj "o10" (T.object_root (parse {|{"not":{"type":"string"}}|}));
  pj "o11" (T.object_root (parse {|{"not":"null"}|}));
  pj "o12" (T.object_root (parse {|{"anyOf":[{"type":"object"}],"title":"T"}|}));
  pj "o13" (T.object_root (parse {|{"anyOf":[{"type":"string"},{"type":"object","x":1}]}|}));
  pj "o14" (T.object_root (parse {|{"anyOf":"nope"}|}));
  pj "o15" (T.object_root (parse {|{"type":"object","anyOf":[{"type":"object"}]}|}));
  pj "o16" (T.object_root (arr [ num "1" ]));
  pj "o17" (T.object_root (str "x"));
  pj "o18" (T.object_root Json.Null);
  pj "o19" (T.object_root (num "5"));
  pj "o20"
    (T.object_root
       (obj
          [ ("type", str "object"); ("type", str "string");
            ("not", obj [ ("type", str "null") ]); ("title", str "T") ]));
  pj "o21"
    (T.object_root
       (obj
          [ ("not", obj [ ("type", str "null") ]);
            ("not", obj [ ("type", str "string") ]); ("title", str "T") ]));
  pj "o22"
    (T.object_root
       (obj
          [ ("anyOf", arr [ obj [ ("type", str "object") ] ]);
            ("anyOf", arr [ obj [ ("type", str "string") ] ]);
            ("title", str "T") ]));
  pj "o23" (T.object_root (parse {|{"properties":{"a":{}},"required":["a"]}|}));
  pj "o24"
    (T.object_root
       (obj
          [ ("not", obj [ ("type", str "null"); ("type", str "null") ]) ]));

  (* sanitizer / contains_ci *)
  List.iteri
    (fun i s -> p (Printf.sprintf "s%02d" (i + 1)) (san_name (T.sanitizer_of_name s)))
    [ "gemini"; "moonshot"; "none"; "Gemini"; "GEMINI"; ""; " gemini";
      "gemini "; "kimi"; "no_sanitizer" ];
  pb "ci01" (T.contains_ci "Google-GEMINI-2.5" "gemini");
  pb "ci02" (T.contains_ci "Kimi-K2" "kimi");
  pb "ci03" (T.contains_ci "abc" "");
  pb "ci04" (T.contains_ci "" "");
  pb "ci05" (T.contains_ci "" "a");
  pb "ci06" (T.contains_ci "ab" "abc");
  pb "ci07" (T.contains_ci "aBcDe" "Cd");
  pb "ci08" (T.contains_ci "\xc3\x84BC" "\xc3\xa4bc");
  pb "ci09" (T.contains_ci "gemini" "GEMINI");
  pb "ci10" (T.contains_ci "aaa" "aa");

  (* model_compatibility *)
  mc "mc01" "gpt-5" {|{"properties":{"a":{"items":[]}}}|};
  mc "mc02" "gemini-2.5-pro" {|{"properties":{"a":{"items":[]}}}|};
  mc "mc03" "GEMINI-x" {|{"items":[]}|};
  mc "mc04" "kimi-k2" {|{"enum":[1,null]}|};
  mc "mc05" "KIMI" {|{"enum":[1,null]}|};
  mc "mc06" "gemini-kimi" {|{"items":[],"enum":[1,null]}|};
  mc "mc07" "kimi-gemini" {|{"items":[],"enum":[1,null]}|};
  mc "mc08" ~sanitizer:"moonshot" "gemini-x" {|{"enum":[1,null],"items":[]}|};
  mc "mc09" ~sanitizer:"none" "gemini-x" {|{"items":[]}|};
  mc "mc10" ~sanitizer:"bogus" "gemini-x" {|{"items":[]}|};
  mc "mc11" ~sanitizer:"Gemini" "plain" {|{"items":[]}|};
  mc "mc12" ~protocol_sanitizer:"gemini" "kimi-x" {|{"items":[],"enum":[1,null]}|};
  mc "mc13" ~protocol_sanitizer:"none" "gemini-x" {|{"items":[]}|};
  mc "mc14" ~protocol_sanitizer:"bogus" "gemini-x" {|{"items":[]}|};
  mc "mc15" ~sanitizer:"none" ~protocol_sanitizer:"gemini" "gemini-x" {|{"items":[]}|};
  mc "mc16" "" {|{"items":[]}|};
  mc "mc17" "gemini" {|[{"items":[]}]|};
  mc "mc18" "kimi" {|"plain"|};
  mc "mc19" "plain" {|{"not":{"type":"null"},"title":"T"}|};
  mc "mc20" "gemini" {|{"not":{"type":"null"},"properties":{"a":{"items":[]}},"required":["a","b"]}|};
  mc "mc21" "xgeminix" {|{"items":[]}|};
  mc "mc22" "xkimix" {|{"enum":[1,null]}|};

  (* tools *)
  p "tl01"
    (show_entries
       (T.tools ~model_id:"gemini-x"
          [ T.Tool { name = "a"; input_schema = parse {|{"items":[]}|} };
            T.Namespace
              { name = "ns";
                tools =
                  [ T.Tool
                      { name = "b"; input_schema = parse {|{"enum":[1,null]}|} };
                    T.Namespace { name = "empty"; tools = [] } ] };
            T.Tool { name = "c"; input_schema = parse {|{"type":"string"}|} } ]));
  p "tl02"
    (show_entries
       (T.tools ~sanitizer:"moonshot" ~model_id:"plain"
          [ T.Tool { name = "a"; input_schema = parse {|{"enum":[1,null]}|} } ]));
  p "tl03" (show_entries (T.tools ~model_id:"plain" []));
  p "tl04"
    (show_entries
       (T.tools ~protocol_sanitizer:"none" ~model_id:"kimi"
          [ T.Namespace
              { name = "n";
                tools =
                  [ T.Tool
                      { name = "x"; input_schema = parse {|{"items":[]}|} } ] } ]));

  (* empty_input_json_schema *)
  poj "ei01" (T.empty_input_json_schema (parse {|{"not":{"type":"null"}}|}));
  poj "ei02" (T.empty_input_json_schema (parse {|{"title":"T","description":"D","default":{},"examples":[1],"readOnly":true,"writeOnly":false,"not":{"type":"null"}}|}));
  poj "ei03" (T.empty_input_json_schema (parse {|{"not":{"type":"null"},"minProperties":1}|}));
  poj "ei04" (T.empty_input_json_schema (parse {|{"title":"T"}|}));
  poj "ei05" (T.empty_input_json_schema (parse {|{"not":{"type":"string"}}|}));
  poj "ei06" (T.empty_input_json_schema (parse {|{"not":{"type":"null","x":1}}|}));
  poj "ei07" (T.empty_input_json_schema (parse {|{}|}));
  poj "ei08" (T.empty_input_json_schema (arr []));
  poj "ei09" (T.empty_input_json_schema (str "x"));
  poj "ei10"
    (T.empty_input_json_schema
       (obj
          [ ("title", str "first"); ("title", str "second");
            ("not", obj [ ("type", str "null") ]) ]));
  poj "ei11"
    (T.empty_input_json_schema
       (obj
          [ ("not", obj [ ("type", str "null") ]);
            ("not", obj [ ("type", str "string") ]); ("title", str "T") ]));
  poj "ei12" (T.empty_input_json_schema (parse {|{"not":{"type":"null"},"type":"object"}|}));
  poj "ei13" (T.empty_input_json_schema (parse {|{"description":"d","not":{"type":"null"},"title":"t"}|}));

  (* issue / validate / messages *)
  p "is01" (T.issue_to_string { T.message = "bad"; path = [] });
  p "is02" (T.issue_to_string { T.message = "bad"; path = [ "a"; "b" ] });
  p "is03" (T.issue_to_string { T.message = "bad\nline"; path = [ "" ] });
  p "is04"
    (T.issue_to_string
       { T.message = "m"; path = [ "a\"b"; "c\\d"; "e\nf"; "g\th"; "\xc3\xa9"; "\x01\x7f" ] });
  p "is05" (T.issues_to_string []);
  p "is06"
    (T.issues_to_string
       [ { T.message = "one"; path = [] };
         { T.message = "two"; path = [ "x" ] };
         { T.message = "three"; path = [ "y"; "z" ] } ]);
  (match T.validate_standard ~validate:(fun v -> Ok (v + 1)) 41 with
   | Ok v -> pi "v01" v
   | Error e -> p "v01" ("ERR:" ^ e));
  (match
     T.validate_standard
       ~validate:(fun _ ->
         Error [ { T.message = "nope"; path = [ "a" ] } ])
       "x"
   with
   | Ok _ -> p "v02" "<ok>"
   | Error e -> p "v02" e);
  (match T.validate_standard ~validate:(fun _ -> Error []) "x" with
   | Ok _ -> p "v03" "<ok>"
   | Error e -> p "v03" ("[" ^ e ^ "]"));
  (try
     ignore
       (T.validate_standard
          ~validate:(fun _ -> failwith "boom %s \"q\"")
          "x");
     p "v04" "<no-raise>"
   with Failure m -> p "v04" ("Failure:" ^ m));
  (try
     ignore
       (T.validate_standard
          ~validate:(fun _ -> invalid_arg "bad arg")
          "x");
     p "v05" "<no-raise>"
   with Invalid_argument m -> p "v05" ("Invalid_argument:" ^ m));
  p "msg01" (T.invalid_tool_input "expected string");
  p "msg02" (T.invalid_tool_input "");
  p "msg03" (T.output_schema_mismatch ~name:"search" "expected object");
  p "msg04" (T.output_schema_mismatch ~name:"a%b\nc" "");
  p "msg05"
    (T.standard_json_schema_error ~name:"search" ~vendor:"valibot"
       ~direction:"input");
  p "msg06"
    (T.standard_json_schema_error ~name:"x" ~vendor:"effect"
       ~direction:"output");
  p "msg07"
    (T.standard_convert_error ~name:"search" ~vendor:"valibot"
       ~direction:"input" "no converter");
  p "msg08"
    (T.standard_convert_error ~name:"" ~vendor:"" ~direction:"" "");

  (* strip_schema_key *)
  pj "sk01" (T.strip_schema_key (parse {|{"$schema":"http://x","type":"object","properties":{"a":{"$schema":"nested"}}}|}));
  pj "sk02" (T.strip_schema_key (parse {|{"type":"object"}|}));
  pj "sk03"
    (T.strip_schema_key
       (obj [ ("$schema", str "1"); ("$schema", str "2"); ("a", num "1") ]));
  pj "sk04" (T.strip_schema_key (arr [ parse {|{"$schema":"x"}|} ]));
  pj "sk05" (T.strip_schema_key (str "$schema"));
  pj "sk06" (T.strip_schema_key Json.Null);

  (* deep nesting *)
  pi "d01" (String.length (Json.to_string (T.gemini (deep_props 120))));
  pj "d02" (T.gemini (deep_props 8));
  pi "d03" (String.length (Json.to_string (T.moonshot (deep_props 120))));
  pj "d04" (T.moonshot (deep_props 8));
  pi "d05" (String.length (Json.to_string (T.gemini_node (deep_arr 200))));
  pi "d06" (String.length (Json.to_string (T.cut_loops (deep_arr 200) "#" false)));
  pj "d07" (T.object_root (deep_props 5));
  pi "d08"
    (String.length
       (Json.to_string
          (T.model_compatibility ~model_id:"gemini" (deep_props 60))));
  (* cyclic-by-value: self $ref at every level, required *)
  pj "d09"
    (T.gemini
       (parse
          {|{"$defs":{"n":{"type":"object","properties":{"next":{"$ref":"#/$defs/n"},"kids":{"type":"array","items":{"$ref":"#/$defs/n"},"minItems":1}},"required":["next","kids"]}},"$ref":"#/$defs/n"}|}));
  pj "d10"
    (T.moonshot
       (parse
          {|{"$defs":{"n":{"type":"object","properties":{"next":{"$ref":"#/$defs/n","description":"drop"}}}},"$ref":"#/$defs/n","title":"drop"}|}));

  (* counterexamples beyond the probe *)
  pj "x01"
    (T.cut_loops
       (obj [ ("items", obj [ ("$ref", str "#") ]); ("minItems", num "nan") ])
       "#" false);
  pj "x02"
    (T.cut_loops
       (obj [ ("items", obj [ ("$ref", str "#") ]); ("minItems", num "inf") ])
       "#" false);
  pj "x03"
    (T.cut_loops
       (obj [ ("items", obj [ ("$ref", str "#") ]); ("minItems", num "-inf") ])
       "#" false);
  pj "x04"
    (T.gemini_node
       (obj
          [ ("exclusiveMinimum", Json.Bool true); ("minimum", num "1");
            ("minimum", num "2") ]));
  pj "x05" (T.moonshot_node (parse {|{"items":[{"type":"number"}],"prefixItems":[{"type":"string"}]}|}));
  pj "x06" (T.moonshot_node (parse {|{"enum":[1,null],"prefixItems":[{"type":"string"}],"items":{"type":"number"}}|}));
  pj "x07"
    (T.object_root
       (obj
          [ ( "anyOf",
              arr [ obj [ ("type", str "object"); ("type", str "object") ] ] )
          ]));
  pb "x08" (T.contains_ci "A\xc3\x84Z" "a\xc3\xa4z");
  mc "x09" ~sanitizer:"" "gemini" {|{"items":[]}|};
  poj "x10" (T.empty_input_json_schema (parse {|{"default":1,"default":2,"not":{"type":"null"}}|}));
  p "x11"
    (T.issue_to_string
       { T.message = ""; path = [ "\b"; "\x0c"; "\x0b"; "\x00" ] });
  pj "x12" (T.gemini (parse {|{"$defs":{"":{"properties":{"x":{"$ref":"#/$defs/"}},"required":["x"]}}}|}));
  pj "x13"
    (T.cut_loops
       (obj
          [ ("required", arr [ str "a"; str "a" ]);
            ("properties", obj [ ("a", obj [ ("$ref", str "#") ]) ]);
            ("properties", obj [ ("a", obj [ ("$ref", str "#") ]) ]) ])
       "#" false);
  pj "x14" (T.moonshot_node (parse {|{"items":[{"prefixItems":[{"type":"string"}]}]}|}));
  (match
     T.validate_standard ~validate:(fun v -> Ok v) "keep"
   with
   | Ok v -> p "x15" v
   | Error e -> p "x15" ("ERR:" ^ e));
  (match
     T.validate_standard
       ~validate:(fun _ -> Error [ { T.message = ""; path = [] } ])
       "x"
   with
   | Ok _ -> p "x16" "<ok>"
   | Error e -> p "x16" ("[" ^ e ^ "]"));
  p "x17"
    (show_entries
       (T.tools ~model_id:"kimi"
          [ T.Namespace
              { name = "l1";
                tools =
                  [ T.Namespace
                      { name = "l2";
                        tools =
                          [ T.Tool
                              { name = "deep";
                                input_schema =
                                  parse {|{"properties":{"a":{"enum":[1,null]}}}|}
                              } ] } ] } ]));
  pj "x18" (T.gemini_node (parse {|{"properties":{"a":{}},"required":["a","a","b"]}|}));
  pj "x19" (T.moonshot (parse {|{"$ref":"#/root","$defs":{"root":{"type":"object"}}}|}));
  pj "x20" (T.gemini (parse {|{"$ref":"#","type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}|}));

  ()

(* Probe: pin oracle lib/openapi.ml semantics before porting.
   Compile beside verbatim json/openapi/which_util/global_paths
   + provider_bedrock sha256 extract + fake snapshots.
   Mode "nogzip" (PATH without gzip): document/web_shell None. *)
module O = Openapi

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pj l j = p l (Json.to_string j)
let pb l b = Printf.printf "%s %b\n" l b
let po l = function None -> p l "<none>" | Some s -> p l s
let j s = Json.parse_exn s
let fields s = match j s with Json.Object f -> f | _ -> assert false
let show_fields l fs = pj l (Json.Object fs)
let try_pj l f = try pj l (f ()) with Failure m -> p l ("FAIL:" ^ m)
let try_p l f = try p l (f ()) with Failure m -> p l ("FAIL:" ^ m)

let gz_hello =
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\xcb\x48\xcd\xc9\xc9\x57\x48\xaf\xca\x2c\xe0\x02\x00\x39\x7c\x63\x56\x0b\x00\x00\x00"

let gz_empty =
  "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00"

let () =
  if Array.length Sys.argv > 1 && Sys.argv.(1) = "nogzip" then begin
    po "nogzip-doc" (O.document_text ());
    po "nogzip-doc2" (O.document_text ());
    po "nogzip-web" (O.web_shell_text ());
    po "nogzip-gunzip" (O.gunzip_text gz_hello);
    exit 0
  end;
  p "prefix" O.prefix;
  (* remove_field / is_description / description_of *)
  show_fields "rm1" (O.remove_field "a" (fields {|{"a":1,"b":2,"a":3}|}));
  show_fields "rm2" (O.remove_field "x" (fields {|{"a":1}|}));
  show_fields "rm3" (O.remove_field "" []);
  List.iteri
    (fun i s ->
      pb (Printf.sprintf "isdesc%d" i) (O.is_description (j s));
      po (Printf.sprintf "desc%d" i) (O.description_of (j s)))
    [
      {|{"description":"x"}|};
      {|{"description":""}|};
      {|{"description":1}|};
      {|{"description":"x","a":1}|};
      {|{"a":1,"description":"x"}|};
      {|{}|};
      {|"description"|};
      {|[{"description":"x"}]|};
      {|{"description":null}|};
    ];
  (* dup description fields: construct directly (parser dedups) *)
  let dup_desc =
    Json.Object [ ("description", Json.String "a"); ("description", Json.String "b") ]
  in
  pb "isdesc-dup" (O.is_description dup_desc);
  po "desc-dup" (O.description_of dup_desc);
  (* lift_parameter *)
  List.iteri
    (fun i s -> pj (Printf.sprintf "lift%d" i) (O.lift_parameter (j s)))
    [
      {|{"name":"p","schema":{"type":"string","description":"D"}}|};
      {|{"name":"p","description":"keep","schema":{"description":"D"}}|};
      {|{"name":"p","description":null,"schema":{"description":"D"}}|};
      {|{"name":"p","description":0,"schema":{"description":"D"}}|};
      {|{"name":"p"}|};
      {|{"name":"p","schema":"str"}|};
      {|{"name":"p","schema":null}|};
      {|{"name":"p","schema":{"type":"string"}}|};
      {|{"name":"p","schema":{"description":42}}|};
      {|{"name":"p","schema":{"description":""}}|};
      {|{"schema":{"allOf":[{"description":"A"},{"type":"string"}],"description":"S"}}|};
      {|{"schema":{"allOf":[{"type":"string"},{"description":"A"},{"description":"B"}]}}|};
      {|{"schema":{"allOf":[{"description":"A"}]}}|};
      {|{"schema":{"allOf":[{"description":"A"},{"type":"string"}]}}|};
      {|{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"}]}}|};
      {|{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}|};
      {|{"schema":{"allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}|};
      {|{"schema":{"allOf":"nope","description":"S"}}|};
      {|{"schema":{"allOf":[{"description":1},{"type":"string"}],"description":"S"}}|};
      {|{"schema":{"allOf":[{"description":"A","x":1}],"description":"S"}}|};
      {|{"schema":{"allOf":[] ,"description":"S"}}|};
      {|{"schema":{"allOf":[{"description":"A"},"str"]}}|};
      {|{"schema":{"allOf":[{"description":"A"},null]}}|};
      {|{"schema":{"allOf":[{"description":"A"},[{"description":"inner"}]]}}|};
      {|"param"|};
      {|42|};
      {|null|};
      {|[{"schema":{"description":"D"}}]|};
      {|{"z":1,"schema":{"description":"D"},"a":2}|};
    ];
  (* dup keys direct construction *)
  let dup_schema =
    Json.Object
      [
        ("schema", Json.Object [ ("description", Json.String "D"); ("type", Json.String "s") ]);
        ("schema", Json.Object [ ("description", Json.String "E") ]);
      ]
  in
  pj "lift-dup-schema" (O.lift_parameter dup_schema);
  let dup_schema2 =
    Json.Object
      [
        ("schema", Json.String "first");
        ("schema", Json.Object [ ("description", Json.String "E") ]);
      ]
  in
  pj "lift-dup-schema2" (O.lift_parameter dup_schema2);
  let dup_in_schema =
    Json.Object
      [
        ( "schema",
          Json.Object
            [
              ("description", Json.String "first");
              ("description", Json.String "second");
              ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A1") ] ]);
              ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A2") ] ]);
            ] );
      ]
  in
  pj "lift-dup-in-schema" (O.lift_parameter dup_in_schema);
  (* lift_parameter_descriptions *)
  List.iteri
    (fun i s -> pj (Printf.sprintf "lifts%d" i) (O.lift_parameter_descriptions (j s)))
    [
      {|{"paths":{"/a":{"get":{"parameters":[{"schema":{"description":"D"}}],"x":1},"post":{"parameters":[]}}}}|};
      {|{"paths":{"/a":{"get":{"parameters":"no"}}}}|};
      {|{"paths":{"/a":{"get":{}}}}|};
      {|{"paths":{"/a":"item"}}|};
      {|{"paths":{"/a":{"get":"op"}}}|};
      {|{"paths":"no"}|};
      {|{"other":1}|};
      {|"doc"|};
      {|{"paths":{}}|};
      {|{"z":0,"paths":{"/a":{"get":{"parameters":[{"name":"p","schema":{"allOf":[{"description":"A"},{"$ref":"#/components/schemas/Foo"}]}}]}}},"a":1}|};
    ];
  let dup_paths =
    Json.Object
      [
        ("paths", Json.Object [ ("/a", Json.Object [ ("get", Json.Object [ ("parameters", Json.Array [ Json.Object [ ("schema", Json.Object [ ("description", Json.String "D") ]) ] ]) ]) ]) ]);
        ("paths", Json.Object []);
      ]
  in
  pj "lifts-dup-paths" (O.lift_parameter_descriptions dup_paths);
  let dup_params =
    j {|{"paths":{"/a":{"get":{"parameters":[{"schema":{"description":"D"}}]}}}}|}
  in
  let dup_params =
    match dup_params with
    | Json.Object [ ("paths", Json.Object [ (p, Json.Object [ (m, Json.Object op) ]) ]) ] ->
        Json.Object
          [ ("paths", Json.Object [ (p, Json.Object [ (m, Json.Object (op @ [ ("parameters", Json.Array []) ])) ]) ]) ]
    | _ -> assert false
  in
  pj "lifts-dup-params" (O.lift_parameter_descriptions dup_params);
  (* starts_with / ref_name *)
  List.iteri
    (fun i (a, b) -> pb (Printf.sprintf "sw%d" i) (O.starts_with a b))
    [ ("", ""); ("", "x"); ("ab", "abc"); ("abc", "ab"); ("AB", "abc"); ("a", "a") ];
  List.iteri
    (fun i s -> po (Printf.sprintf "ref%d" i) (O.ref_name (j s)))
    [
      {|"#/components/schemas/Foo"|};
      {|"#/components/schemas/"|};
      {|"#/components/schemas"|};
      {|"#/components/schemas/Foo/Bar"|};
      {|"x#/components/schemas/Foo"|};
      {|"#/Components/schemas/Foo"|};
      {|42|};
      {|null|};
      {|""|};
    ];
  (* rename_refs *)
  let rename n = if n = "Foo" then "Bar" else n ^ "!" in
  List.iteri
    (fun i s -> pj (Printf.sprintf "ren%d" i) (O.rename_refs rename (j s)))
    [
      {|{"$ref":"#/components/schemas/Foo"}|};
      {|{"$ref":"#/components/schemas/Other","x":{"$ref":"#/components/schemas/Foo"}}|};
      {|[{"$ref":"#/components/schemas/Foo"},"#/components/schemas/Foo"]|};
      {|{"$ref":42}|};
      {|{"$ref":"#/other/Foo"}|};
      {|{" $ref":"#/components/schemas/Foo","$ref ":"#/components/schemas/Foo"}|};
      {|{"a":"#/components/schemas/Foo"}|};
      {|"str"|};
      {|42|};
    ];
  let dup_ref =
    Json.Object
      [
        ("$ref", Json.String "#/components/schemas/Foo");
        ("$ref", Json.String "#/components/schemas/Other");
      ]
  in
  pj "ren-dup" (O.rename_refs rename dup_ref);
  pj "ren-empty" (O.rename_refs (fun _ -> "") (j {|{"$ref":"#/components/schemas/Foo"}|}));
  (* canonical / shape *)
  List.iteri
    (fun i s -> try_pj (Printf.sprintf "can%d" i) (fun () -> O.canonical [] [] (j s)))
    [
      {|{"b":1,"a":2,"A":3,"a0":4}|};
      {|{"b":{"d":1,"c":2},"a":[{"y":1,"x":2}]}|};
      {|{"$ref":"#/components/schemas/Foo"}|};
      {|[]|};
      {|{}|};
    ];
  let dup_keys =
    Json.Object [ ("b", Json.Number "1"); ("a", Json.Number "2"); ("b", Json.Number "3"); ("a", Json.Number "4") ]
  in
  pj "can-dup" (O.canonical [] [] dup_keys);
  let inline = [ ("Foo", j {|{"type":"string"}|}); ("Bar", j {|{"$ref":"#/components/schemas/Foo","x":1}|}) ] in
  try_pj "can-inline1" (fun () -> O.canonical inline [] (j {|{"$ref":"#/components/schemas/Foo"}|}));
  try_pj "can-inline2" (fun () -> O.canonical inline [] (j {|{"$ref":"#/components/schemas/Bar"}|}));
  try_pj "can-inline-sibling" (fun () ->
      O.canonical inline [] (j {|{"a":{"$ref":"#/components/schemas/Foo"},"b":{"$ref":"#/components/schemas/Foo"}}|}));
  try_pj "can-inline-otherkey" (fun () -> O.canonical inline [] (j {|{"x":"#/components/schemas/Foo"}|}));
  try_pj "can-inline-missing" (fun () -> O.canonical inline [] (j {|{"$ref":"#/components/schemas/Nope"}|}));
  let self_inline = [ ("Foo", j {|{"$ref":"#/components/schemas/Foo"}|}) ] in
  try_pj "can-inline-self" (fun () -> O.canonical self_inline [] (j {|{"$ref":"#/components/schemas/Foo"}|}));
  let mutual =
    [ ("A", j {|{"$ref":"#/components/schemas/B"}|}); ("B", j {|{"$ref":"#/components/schemas/A"}|}) ]
  in
  try_pj "can-inline-mutual" (fun () -> O.canonical mutual [] (j {|{"$ref":"#/components/schemas/A"}|}));
  (* seen only via $ref key: inline content referencing itself under other key *)
  let other_key = [ ("Foo", j {|{"x":{"$ref":"#/components/schemas/Foo"}}|}) ] in
  try_pj "can-inline-otherkey-rec" (fun () ->
      O.canonical other_key [] (j {|{"$ref":"#/components/schemas/Foo"}|}));
  let dup_inline = [ ("Foo", j {|{"v":1}|}); ("Foo", j {|{"v":2}|}) ] in
  try_pj "can-inline-dup" (fun () -> O.canonical dup_inline [] (j {|{"$ref":"#/components/schemas/Foo"}|}));
  try_p "shape1" (fun () -> O.shape (j {|{"b":1,"a":"x\ny"}|}));
  try_p "shape-inline" (fun () -> O.shape ~inline (j {|{"$ref":"#/components/schemas/Bar"}|}));
  (* strip helpers *)
  List.iteri
    (fun i s ->
      p (Printf.sprintf "ssd%d" i) (O.strip_suffix_digits s);
      p (Printf.sprintf "sud%d" i) (O.strip_underscore_digits s);
      po (Printf.sprintf "enc%d" i) (O.encoded_base s))
    [
      ""; "123"; "a123"; "a1b2"; "a_1"; "Union_"; "Union_12"; "0"; "a_"; "a"; "_1"; "_";
      "a_1_2"; "a__1"; "a_1b"; "a1"; "_123"; "a_0"; "FooEncoded_2"; "FooEncoded_";
      "Encoded_2"; "Encoded"; "xEncoded_2x"; "Encoded_2_3"; "encoded_2";
      "FooEncoded2"; "FooEncoded__2"; "_Encoded_1"; "a_b_"; "a_1_"; "__";
      "FooEncoded_0"; "EncodedEncoded_9";
    ];
  (* schemas_of / with_schemas *)
  List.iteri
    (fun i s ->
      show_fields (Printf.sprintf "schemas%d" i) (O.schemas_of (j s));
      pj (Printf.sprintf "with%d" i)
        (O.with_schemas (j s) [ ("New", j {|{"type":"string"}|}) ]))
    [
      {|{"components":{"schemas":{"Foo":{"type":"string"}},"other":1},"paths":{}}|};
      {|{"components":{"other":1}}|};
      {|{"components":"no"}|};
      {|{"components":{"schemas":"no"}}|};
      {|{}|};
      {|"doc"|};
      {|{"components":{"schemas":{}}}|};
    ];
  let dup_comp =
    Json.Object
      [
        ("components", Json.Object [ ("schemas", Json.Object [ ("A", Json.Null) ]); ("schemas", Json.Object []) ]);
        ("components", Json.Object [ ("schemas", Json.Object [ ("B", Json.Null) ]) ]);
        ("components", Json.String "no");
      ]
  in
  show_fields "schemas-dup" (O.schemas_of dup_comp);
  pj "with-dup" (O.with_schemas dup_comp [ ("New", Json.Null) ]);
  (* collapse_copies *)
  List.iteri
    (fun i s -> pj (Printf.sprintf "collapse%d" i) (O.collapse_copies (j s)))
    [
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"}}},"paths":{"/a":{"get":{"responses":{"200":{"content":{"x":{"schema":{"$ref":"#/components/schemas/Foo_1"}}}}}}}}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"}}}}|};
      {|{"components":{"schemas":{"Foo_1":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_0":{"type":"string"},"Foo_01":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Foo":{"b":1,"a":2},"Foo_1":{"a":2,"b":1}}}}|};
      {|{"components":{"schemas":{"Foo":{"v":1},"Foo_1":{"v":1.0}}}}|};
      {|{"components":{"schemas":{"Foo":{"$ref":"#/components/schemas/Foo_1"},"Foo_1":{"$ref":"#/components/schemas/Foo"}}}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"},"Foo_1_2":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"},"Foo_1_2":{"type":"number"}}}}|};
      (* prune cascade: B_1 unequal pruned, then A_1 (refs B_1) vs A (refs B) unequal *)
      {|{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"number"}}}}|};
      (* both fold when refs to copies resolve *)
      {|{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"string"}}}}|};
      {|{}|};
      {|{"components":{"schemas":"no"}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"}}},"x":{"$ref":"#/components/schemas/Foo_9"}}|};
    ];
  let dup_schemas_collapse =
    Json.Object
      [
        ( "components",
          Json.Object
            [
              ( "schemas",
                Json.Object
                  [
                    ("Foo", Json.Object [ ("type", Json.String "string") ]);
                    ("Foo_1", Json.Object [ ("type", Json.String "string") ]);
                    ("Foo_1", Json.Object [ ("type", Json.String "number") ]);
                  ] );
            ] );
      ]
  in
  pj "collapse-dup" (O.collapse_copies dup_schemas_collapse);
  (* stabilize *)
  List.iteri
    (fun i s -> try_pj (Printf.sprintf "stab%d" i) (fun () -> O.stabilize (j s)))
    [
      {|{"components":{"schemas":{"Foo":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"number"}}},"x":{"$ref":"#/components/schemas/Union_1"}}|};
      {|{"components":{"schemas":{"Union_1":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Objects_":{},"Objects_3":{"type":"string"},"Arrays_":{},"Arrays_2":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"Union_":{},"Union":{"type":"string"},"Union_1x":{"type":"string"}}}}|};
      {|{"components":{"schemas":{"FooEncoded":{"type":"string"},"FooEncoded_2":{"type":"number"}}}}|};
      {|{"components":{"schemas":{"FooEncoded_2":{"type":"number"}}}}|};
      {|{"components":{"schemas":{"FooEncoded":{"type":"string"}}}}|};
      (* identical anonymous content dedups to one target *)
      {|{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"string"}}}}|};
      (* anonymous referencing anonymous: inline hash *)
      {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"}}}}|};
      (* recursive anonymous *)
      {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_1"}}}}|};
      (* collision via inline-equal but plain-different *)
      {|{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"},"Union_3":{"$ref":{"type":"string"}}}}}|};
      (* dup plain names differing *)
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo":{"type":"number"}}}}|};
      {|{"components":{"schemas":{"Foo":{"type":"string"},"Foo":{"type":"string"}}}}|};
      (* sorted stable + collapse after *)
      {|{"components":{"schemas":{"Zed":{},"Alpha":{},"Foo":{"type":"string"},"Foo_1":{"type":"string"}}}}|};
      {|{"components":{"schemas":"no"}}|};
      {|{}|};
      {|{"paths":{"/a":{"get":{"x":{"$ref":"#/components/schemas/Union_1"}}}}}|};
      {|{"components":{"schemas":{"Union_":{},"Union_12":{"type":"string"}}}}|};
      (* encoded + family both *)
      {|{"components":{"schemas":{"Union_":{},"BarEncoded_1":{"type":"string"},"BarEncoded":{"type":"number"}}}}|};
    ];
  let dup_anon =
    Json.Object
      [
        ( "components",
          Json.Object
            [
              ( "schemas",
                Json.Object
                  [
                    ("Union_", Json.Object []);
                    ("Union_1", Json.Object [ ("type", Json.String "string") ]);
                    ("Union_1", Json.Object [ ("type", Json.String "number") ]);
                  ] );
            ] );
      ]
  in
  try_pj "stab-dup-anon" (fun () -> O.stabilize dup_anon);
  (* base64_decode *)
  List.iteri
    (fun i s -> po (Printf.sprintf "b64-%d" i) (O.base64_decode s))
    [
      ""; "QQ=="; "QUE="; "QUFB"; "QQ"; "QQ="; "QQ==QQ=="; "Q==="; "=QQ="; "QQ=Q";
      "QUFB===="; "Q Q="; "-_=="; "QR=="; "Q/=="; "qq=="; "QQ==\n"; "QUJDRA==";
      "QUJDREVG"; "////"; "++++"; "0000"; "zzzz"; "\xff\xff\xff\xff"; "QQ==QQ";
      "===="; "A==="; "AB=C"; "ABC="; "AB==CD==";
    ];
  (* gunzip_text real gzip *)
  po "gz-hello" (O.gunzip_text gz_hello);
  po "gz-empty-member" (O.gunzip_text gz_empty);
  po "gz-empty-input" (O.gunzip_text "");
  po "gz-garbage" (O.gunzip_text "not gzip at all");
  po "gz-truncated" (O.gunzip_text (String.sub gz_hello 0 20));
  po "gz-trailing" (O.gunzip_text (gz_hello ^ "junk"));
  po "gz-concat" (O.gunzip_text (gz_hello ^ gz_hello));
  po "gz-concat-empty" (O.gunzip_text (gz_empty ^ gz_hello));
  (* document / web shell with fake snapshots *)
  (match O.document_text () with
   | None -> p "doc" "<none>"
   | Some s ->
       Printf.printf "doc len=%d sum=%d first=%s last=%s\n" (String.length s)
         (String.fold_left (fun a c -> a + Char.code c) 0 s)
         (hex (String.sub s 0 20)) (hex (String.sub s (String.length s - 20) 20)));
  (match O.document_text () with
   | None -> p "doc2" "<none>"
   | Some s -> Printf.printf "doc2 len=%d\n" (String.length s));
  (match O.web_shell_text () with
   | None -> p "web" "<none>"
   | Some s ->
       Printf.printf "web len=%d sum=%d first=%s last=%s\n" (String.length s)
         (String.fold_left (fun a c -> a + Char.code c) 0 s)
         (hex (String.sub s 0 12)) (hex (String.sub s (String.length s - 12) 12)));
  (match O.web_shell_text () with
   | None -> p "web2" "<none>"
   | Some s -> Printf.printf "web2 len=%d\n" (String.length s))

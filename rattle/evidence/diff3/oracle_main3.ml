(* Differential driver, slice 3: Json/Message value subsets,
   model_ref, error_summary, verbosity, codemode_inventory,
   provider_options_v1, config_model. Same case table as
   src/main3.rt (Rattle); outputs must match byte for byte.
   Byte strings and serialized JSON print as hex. *)

let hex s =
  let buf = Buffer.create (2 * String.length s) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let opt_hex = function None -> "-" | Some s -> hex s
let bool_int b = if b then 1 else 0

let js s = Json.String s
let jn s = Json.Number s
let jb b = Json.Bool b
let ja xs = Json.Array xs
let jo xs = Json.Object xs

let json_cases () =
  print_endline "== json to_string";
  let control = String.init 32 Char.chr in
  let values =
    [
      Json.Null;
      jb true;
      jb false;
      jn "0";
      jn "-0";
      jn "1.50e+10";
      jn "1_000";
      jn "abc";
      jn "";
      js "";
      js "hello";
      js "quote\"backslash\\slash/";
      js control;
      js "\x7f\x80\xff\xfe";
      js "caf\xc3\xa9 \xe2\x82\xac";
      ja [];
      jo [];
      ja [ jn "1"; js "two"; jb true; Json.Null; ja [ jo [ ("k", jn "2") ] ] ];
      jo [ ("a", jn "1"); ("a", jn "2"); ("", js "empty-key"); ("A", jb false) ];
      jo [ ("nested", jo [ ("deep", ja [ ja [ ja [ js "x" ] ] ]) ]) ];
      js "\x01\x02\x1f";
    ]
  in
  List.iteri
    (fun i v -> Printf.printf "%d %s\n" i (hex (Json.to_string v)))
    values;
  print_endline "== json find/as_*";
  let obj = jo [ ("a", jn "1"); ("a", jn "2"); ("b", js "bee"); ("", Json.Null) ] in
  let finds =
    [
      ("a", obj); ("b", obj); ("", obj); ("missing", obj); ("A", obj);
      ("a", ja [ obj ]); ("a", js "a"); ("a", Json.Null); ("a", jo []);
    ]
  in
  List.iteri
    (fun i (key, v) ->
      Printf.printf "%d find=%s\n" i
        (match Json.find key v with
         | None -> "-"
         | Some found -> hex (Json.to_string found)))
    finds;
  let scalars = [ js "s"; jn "1"; jb true; Json.Null; ja [ jn "1" ]; obj ] in
  List.iteri
    (fun i v ->
      Printf.printf "%d as_string=%s as_bool=%s as_array=%s as_object=%s\n" i
        (opt_hex (Json.as_string v))
        (match Json.as_bool v with None -> "-" | Some b -> string_of_int (bool_int b))
        (match Json.as_array v with
         | None -> "-"
         | Some xs -> hex (Json.to_string (ja xs)))
        (match Json.as_object v with
         | None -> "-"
         | Some xs -> hex (Json.to_string (jo xs))))
    scalars;
  print_endline "== json as_float/as_int";
  let raws =
    [
      "1"; "1.0"; "1e2"; " 1.5 "; "+1.5"; ".5"; "5."; "0x1p4"; "0x10";
      "1_000.5"; "inf"; "infinity"; "INF"; "nan"; "NaN"; "-inf"; ""; "abc";
      "1e"; "1e+"; "--1"; "1_"; "_1"; "0b101"; "1e999"; "-1e999"; "1e-999";
      "0x1.8p1"; "1,5"; "1.e5"; ".e5"; "0x1p"; "0x.p4"; "0x1.8"; "1e1_0";
      "+nan"; "-nan"; "infinityy"; "0X1P4"; "0x1p+4"; "0x1p-2"; "1__2";
      "1_.5"; "1._5"; "1e_5"; "1e+_5"; "."; "+"; "0x"; "0xg"; "nanx";
      "infi"; "1.5e310"; "2_"; "0x1_0p0"; "00.50"; "5.e-2"; "-0"; "0.1";
      "9007199254740991"; "9007199254740992"; "1.5"; "-2.5";
    ]
  in
  List.iteri
    (fun i raw ->
      Printf.printf "%d %s float=%s int=%s\n" i (hex raw)
        (match Json.as_float (jn raw) with
         | None -> "-"
         | Some f -> Printf.sprintf "%016Lx" (Int64.bits_of_float f))
        (match Json.as_int (jn raw) with
         | None -> "-"
         | Some n -> string_of_int n))
    raws;
  print_endline "== json equal";
  let pairs =
    [
      (Json.Null, Json.Null);
      (jb true, jb true);
      (jb true, jb false);
      (jn "1", jn "1.0");
      (jn "1e2", jn "100");
      (jn "0x10", jn "16");
      (jn "-0", jn "0");
      (jn "nan", jn "nan");
      (jn "abc", jn "abc");
      (jn "abc", jn "abd");
      (jn "1_0", jn "10");
      (js "a", js "a");
      (js "a", js "A");
      (ja [ jn "1"; js "x" ], ja [ jn "1.0"; js "x" ]);
      (ja [ jn "1" ], ja [ jn "1"; jn "2" ]);
      (jo [ ("a", jn "1"); ("b", jn "2") ], jo [ ("b", jn "2"); ("a", jn "1") ]);
      (jo [ ("a", jn "1"); ("a", jn "2") ], jo [ ("a", jn "1"); ("a", jn "1") ]);
      (jo [ ("a", jn "1") ], jo [ ("a", jn "1"); ("b", jn "2") ]);
      (jn "1", js "1");
      (Json.Null, jb false);
      (ja [], jo []);
      (jo [ ("a", ja [ jo [ ("b", jn "0.5") ] ]) ],
       jo [ ("a", ja [ jo [ ("b", jn "5e-1") ] ]) ]);
    ]
  in
  List.iteri
    (fun i (a, b) -> Printf.printf "%d equal=%d\n" i (bool_int (Json.equal a b)))
    pairs

let message_cases () =
  print_endline "== message json_to_string floats";
  let floats =
    [
      0.0; -0.0; 1.0; -1.0; 100.0; 999999999999999.0; 1e15; 1e16; 1e17;
      123456789.123456789; 0.1; 0.30000000000000004; 3.141592653589793;
      1e-4; 1e-5; 1.5e-7; 123.456e-10; 2.5e300; 5e-324;
      1.7976931348623157e308; infinity; neg_infinity; nan; -.nan; -1.5;
      123456789012345678.0; 9007199254740992.0; 2.5; 0.5; 1e100; 7e22;
      1234.5678e90; 1e-100; 123456.789e-20; 999999999999999.9;
    ]
  in
  List.iteri
    (fun i f ->
      Printf.printf "%d %s\n" i
        (hex (Message_json.json_to_string (Message.Float f))))
    floats;
  print_endline "== message json_to_string values";
  let values =
    [
      Message.Null;
      Message.Bool true;
      Message.Int 0;
      Message.Int (-42);
      Message.Int max_int;
      Message.Int min_int;
      Message.String "a\"b\\c\nd\x01\xff";
      Message.Array [ Message.Int 1; Message.Float 0.5; Message.String "x" ];
      Message.Object [ ("k", Message.Array []); ("", Message.Object []) ];
    ]
  in
  List.iteri
    (fun i v -> Printf.printf "%d %s\n" i (hex (Message_json.json_to_string v)))
    values

let model_ref_cases () =
  print_endline "== model_ref parse";
  let inputs =
    [
      "openai/gpt-5"; "openai/gpt-5#high"; "a/b/c"; "a/b/c#v"; "noslash";
      "/model"; "provider/"; "provider/model#"; "pro#vider/model";
      "provider/mo#del#v"; "provider/model#v#w"; ""; "/"; "a//b"; "a/#v";
      "caf\xc3\xa9/mod\xc3\xa9le#v\xc3\xa9"; "a/b#";
    ]
  in
  List.iteri
    (fun i input ->
      match Model_ref.parse input with
      | Ok r ->
          Printf.printf "%d ok provider=%s model=%s variant=%s roundtrip=%s\n" i
            (hex r.provider_id) (hex r.model_id) (opt_hex r.variant)
            (hex (Model_ref.to_string r))
      | Error e -> Printf.printf "%d err %s\n" i (hex e))
    inputs;
  List.iteri
    (fun i input ->
      let provider, model = Model_ref.parse_model input in
      Printf.printf "%d parse_model provider=%s model=%s\n" i (hex provider)
        (hex model))
    [ "a/b/c"; "noslash"; "/x"; "a/"; "" ]

let error_summary_cases () =
  print_endline "== error_summary";
  let show label error =
    let entries = Error_summary.from error in
    Printf.printf "%s entries=%d json=%s\n" label (List.length entries)
      (hex (Message_json.json_to_string (Error_summary.to_json error)))
  in
  show "none" None;
  show "bare" (Some (Error_summary.make ()));
  show "full"
    (Some
       (Error_summary.make ~name:"TypeError" ~tag:"TypeTag"
          ~message:"boom \"quoted\"\nline" ~code:(`String "E_BOOM")
          ~errno:(-2.5) ()));
  show "name-only"
    (Some (Error_summary.make ~name:"RangeError" ~message:"" ()));
  show "empty-tag"
    (Some (Error_summary.make ~tag:"" ~name:"Ignored" ~message:"m" ()));
  show "number-code"
    (Some
       (Error_summary.make ~message:"coded" ~code:(`Number 0.1)
          ~errno:1e20 ()));
  show "nan-code"
    (Some
       (Error_summary.make ~code:(`Number nan) ~errno:infinity
          ~is_error:false ()));
  show "non-ascii"
    (Some
       (Error_summary.make ~name:"caf\xc3\xa9" ~message:"\xff\xfe bad" ()));
  let rec chain n =
    if n = 0 then None
    else
      Some
        (Error_summary.make ~name:(Printf.sprintf "E%d" n)
           ~message:(Printf.sprintf "level %d" n) ?cause:(chain (n - 1)) ())
  in
  show "chain-3" (chain 3);
  show "chain-10" (chain 10);
  show "chain-8" (chain 8);
  show "chain-9" (chain 9);
  let rec self_cycle : Error_summary.error =
    {
      name = Some "Loop";
      tag = None;
      message = Some "again";
      code = None;
      errno = None;
      cause = Some self_cycle;
      is_error = true;
    }
  in
  show "self-cycle" (Some self_cycle);
  let rec cycle_a : Error_summary.error =
    {
      name = Some "A";
      tag = None;
      message = None;
      code = None;
      errno = None;
      cause = Some cycle_b;
      is_error = true;
    }
  and cycle_b : Error_summary.error =
    {
      name = Some "B";
      tag = None;
      message = None;
      code = None;
      errno = None;
      cause = Some cycle_a;
      is_error = true;
    }
  in
  show "two-cycle" (Some cycle_a)

let verbosity_cases () =
  print_endline "== verbosity default matrix";
  let packages =
    [
      "@opencode/ai/providers/openai";
      "@opencode/ai/providers/openai/responses";
      "@opencode/ai/providers/azure";
      "@opencode/ai/providers/azure/responses";
      "@opencode/ai/providers/amazon-bedrock/mantle/responses";
      "@opencode/ai/providers/cloudflare-ai-gateway";
      "@opencode/ai/providers/vercel-ai-gateway";
      "aisdk:@ai-sdk/gateway";
      "";
      "@opencode/ai/providers/openai/extra";
      "@OpenCode/AI/Providers/OpenAI";
    ]
  in
  let ids =
    [
      "gpt-5"; "gpt-5-mini"; "gpt-5-nano"; "gpt-5.1"; "gpt-5.6"; "gpt-5.7";
      "gpt-5.10"; "gpt-5.0"; "gpt-6"; "gpt-6-chat"; "gpt-5-chat";
      "gpt-5-image"; "gpt-6-image"; "xgpt-5"; "openai/gpt-5";
      "openai.gpt-5"; "GPT-5-MINI"; "gpt-5:"; "gpt-5."; "gpt-5-x";
      "gpt-5.1-x"; "gpt-5.1x"; "gpt-5-mini-x"; "gpt-5-minix"; ""; "gpt-4";
      "o3"; "claude-sonnet"; "a/gpt-5.2"; "a.gpt-5.2"; "agpt-5.2";
      "openai/gpt-6"; "openai.gpt-6-chat"; "gpt-5.6-nano"; "gpt-55";
      "gpt-5.66";
    ]
  in
  List.iteri
    (fun pi package ->
      List.iteri
        (fun ii model_id ->
          Printf.printf "%d %d model=%s default=%s\n" pi ii
            (opt_hex (Verbosity.openai_model_id ~package ~model_id))
            (opt_hex
               (Verbosity.default ~package ~model_id ~options:None
                  ~settings:None ~variant_settings:None)))
        ids)
    packages;
  print_endline "== verbosity options";
  let variants =
    [
      None;
      Some (jo []);
      Some (jo [ ("textVerbosity", Json.Null) ]);
      Some (jo [ ("textVerbosity", js "high") ]);
      Some (jo [ ("other", jn "1") ]);
      Some (ja []);
      Some (js "textVerbosity");
      Some Json.Null;
      Some (jo [ ("textVerbosity", Json.Null); ("textVerbosity", js "low") ]);
      Some (jo [ ("TextVerbosity", js "high") ]);
    ]
  in
  List.iteri
    (fun i value ->
      let run options settings variant_settings =
        opt_hex
          (Verbosity.default ~package:"@opencode/ai/providers/openai"
             ~model_id:"gpt-5" ~options ~settings ~variant_settings)
      in
      Printf.printf "%d has=%d as_options=%s as_settings=%s as_variant=%s\n" i
        (bool_int (Verbosity.has_text_verbosity value))
        (run value None None) (run None value None) (run None None value))
    variants;
  List.iteri
    (fun i id ->
      Printf.printf "%d supports %s = %d\n" i (hex id)
        (bool_int (Verbosity.supports_verbosity id)))
    [ "gpt-6"; "x-gpt-6-y"; "-chat"; "gpt-5"; "/gpt-5.3"; ".gpt-5-mini:" ]

let codemode_cases () =
  print_endline "== codemode_inventory";
  let reg ?codemode ?(ei = false) ?(ed = false) name =
    Codemode_inventory.registration ?codemode ~execute_idempotent:ei
      ~execute_durable:ed ~name ~description:("desc " ^ name) ()
  in
  let registrations =
    [
      reg "plain";
      reg ~codemode:(jb true) "bool-true";
      reg ~codemode:(jb false) "bool-false";
      reg ~codemode:(jo [ ("idempotent", jb true) ]) "obj-true";
      reg ~codemode:(jo [ ("idempotent", jb false) ]) "obj-false";
      reg ~codemode:(jo [ ("idempotent", js "true") ]) "obj-string";
      reg ~codemode:(jo [ ("idempotent", jn "1") ]) "obj-number";
      reg ~codemode:(jo []) "obj-empty";
      reg
        ~codemode:(jo [ ("idempotent", jb false); ("idempotent", jb true) ])
        "obj-dup-false-first";
      reg
        ~codemode:(jo [ ("idempotent", jb true); ("idempotent", jb false) ])
        "obj-dup-true-first";
      reg ~codemode:(js "idempotent") "string-form";
      reg ~codemode:Json.Null "null-form";
      reg ~ei:true "execute-idempotent";
      reg ~ed:true "execute-durable";
      reg ~ei:true ~ed:true "both-flags";
      reg ~codemode:(jo [ ("idempotent", jb true) ]) ~ed:true
        "durable-beats-obj";
      reg ~codemode:(jo [ ("Idempotent", jb true) ]) "case-key";
      reg "" ;
    ]
  in
  let shape_name = function
    | Codemode_inventory.Plain -> "plain"
    | Codemode_inventory.Idempotent -> "idempotent"
    | Codemode_inventory.Durable -> "durable"
  in
  List.iteri
    (fun i (r : Codemode_inventory.registration) ->
      Printf.printf "%d %s overrides=%s idempotent=%d adapt=%s tag=%s\n" i
        (hex r.name)
        (match Codemode_inventory.codemode_overrides r with
         | None -> "-"
         | Some o -> hex (Json.to_string o))
        (bool_int (Codemode_inventory.code_mode_idempotent r))
        (shape_name (Codemode_inventory.adapt r))
        (opt_hex
           (Codemode_inventory.execute_tag (Codemode_inventory.adapt r))))
    registrations;
  Printf.printf "inventory %s\n"
    (String.concat ";"
       (List.map
          (fun (name, shape) -> hex name ^ "=" ^ shape_name shape)
          (Codemode_inventory.inventory_tools registrations)))

let provider_options_cases () =
  print_endline "== provider_options_v1";
  let inputs =
    [
      jo [];
      jo [ ("apiKey", js "k"); ("timeout", jn "30") ];
      jo
        [
          ("headers", jo [ ("X-A", js "1"); ("X-B", jn "2"); ("X-C", js "3") ]);
          ("body", jo [ ("temperature", jn "0.5") ]);
          ("apiKey", js "k");
        ];
      jo [ ("headers", js "not-object"); ("body", ja []); ("x", jn "1") ];
      jo
        [
          ("headers", jo [ ("X-First", js "a") ]);
          ("headers", jo [ ("X-Second", js "b") ]);
          ("body", jo [ ("first", jb true) ]);
          ("body", jo [ ("second", jb false) ]);
          ("keep", js "v");
        ];
      jo [ ("headers", jo []); ("body", jo []) ];
      ja [ jo [ ("headers", jo []) ] ];
      js "options";
      Json.Null;
      jo
        [
          ("apiKey", js "k"); ("baseURL", js "u"); ("extraBody", jo []);
          ("chunkTimeout", jn "1"); ("headerTimeout", jn "2");
          ("disabled", jb true); ("reasoningEffort", js "high");
          ("textVerbosity", js "low"); ("user", js "u1");
          ("strictJsonSchema", jb false); ("custom", jn "9");
          ("another", js "z");
        ];
      jo [ ("apiKey", js "k"); ("headers", jo [ ("H", js "v") ]) ];
      jo [ ("unknown", jn "1"); ("unknown", jn "2"); ("apiKey", js "k") ];
      jo [ ("Headers", jo [ ("H", js "v") ]); ("Body", jo []) ];
    ]
  in
  let fields_json fields = hex (Json.to_string (jo fields)) in
  List.iteri
    (fun i input ->
      let p = Provider_options_v1.provider input in
      let c = Provider_options_v1.compatible_model input in
      Printf.printf
        "%d record=%d settings=%s headers=%s body=%s model=%s \
         compat_settings=%s compat_body=%s\n"
        i
        (bool_int (Provider_options_v1.is_record input))
        (fields_json p.settings)
        (match p.headers with
         | None -> "-"
         | Some hs ->
             String.concat ";"
               (List.map (fun (k, v) -> hex k ^ "=" ^ hex v) hs))
        (match p.body with None -> "-" | Some bs -> fields_json bs)
        (hex (Json.to_string (Provider_options_v1.model input)))
        (fields_json c.compatible_settings)
        (match c.compatible_body with
         | None -> "-"
         | Some bs -> fields_json bs))
    inputs

let config_model_cases () =
  print_endline "== config_model";
  let inputs =
    [
      js "openai/gpt-5";
      js "openai/gpt-5#high";
      js "a/b/c#v";
      js "noslash";
      js "/model";
      js "provider/";
      js "provider/model#";
      js "pro#vider/model";
      js "";
      js "caf\xc3\xa9/mod\xc3\xa9le";
      jo [ ("providerID", js "openai"); ("model", js "gpt-5") ];
      jo
        [
          ("providerID", js "openai"); ("model", js "gpt-5");
          ("variant", js "high");
        ];
      jo
        [
          ("providerID", js "openai"); ("model", js "gpt-5");
          ("variant", Json.Null);
        ];
      jo
        [
          ("providerID", js "openai"); ("model", js "gpt-5");
          ("variant", jn "3");
        ];
      jo
        [
          ("providerID", js "openai"); ("model", js "gpt-5");
          ("variant", js "");
        ];
      jo [ ("providerID", js "openai") ];
      jo [ ("model", js "gpt-5") ];
      jo [ ("providerID", jn "1"); ("model", js "gpt-5") ];
      jo [ ("providerID", js "a/b"); ("model", js "gpt-5") ];
      jo [ ("providerID", js "a#b"); ("model", js "gpt-5") ];
      jo [ ("providerID", js ""); ("model", js "gpt-5") ];
      jo [ ("providerID", js "openai"); ("model", js "gpt#5") ];
      jo [ ("providerID", js "openai"); ("model", js "") ];
      jo
        [
          ("providerID", js "first"); ("providerID", js "second");
          ("model", js "gpt-5"); ("extra", jb true);
        ];
      jo
        [
          ("providerID", js "openai"); ("model", js "a/b");
          ("variant", js "v/w");
        ];
      ja [];
      Json.Null;
      jb true;
      jn "42";
    ]
  in
  List.iteri
    (fun i input ->
      match Config_model.decode input with
      | Ok s ->
          Printf.printf "%d ok provider=%s model=%s variant=%s\n" i
            (hex s.provider_id) (hex s.model) (opt_hex s.variant)
      | Error e -> Printf.printf "%d err %s\n" i (hex e))
    inputs;
  List.iteri
    (fun i value ->
      Printf.printf "%d valid_provider=%d valid_model=%d valid_variant=%d\n" i
        (bool_int (Config_model.valid_provider_id value))
        (bool_int (Config_model.valid_model_id value))
        (bool_int (Config_model.valid_variant_id value)))
    [ ""; "a"; "a/b"; "a#b"; "a b"; "\xff" ]

let () =
  json_cases ();
  message_cases ();
  model_ref_cases ();
  error_summary_cases ();
  verbosity_cases ();
  codemode_cases ();
  provider_options_cases ();
  config_model_cases ()

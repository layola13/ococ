(* Probe for ai_llm_request port (slice 19): pins %S escaping in
   tool_choice_of_string errors, first-match duplicate keys in
   tool_entry_of_json, wrong-type/missing field defaults, and
   make_request normalization order. Output is hex of the
   observable bytes so non-ASCII/control bytes stay exact. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let pj label j = p label (Json.to_string j)
module R = Ai_llm_request

(* %S: every single byte as a tool-choice name (auto/none/required
   are multi-byte, so all single bytes take the Error path). *)
let () =
  for i = 0 to 255 do
  match R.tool_choice_of_string (String.make 1 (Char.chr i)) with
  | Ok _ -> Printf.printf "choice_byte_%d Ok\n" i
  | Error e -> p (Printf.sprintf "choice_byte_%d" i) e
  done

(* %S combos: quote, backslash, controls, utf8, literal %S. *)
let () =
  List.iteri
    (fun i name ->
    match R.tool_choice_of_string name with
    | Ok c -> pj (Printf.sprintf "choice_combo_%d_ok" i) (R.tool_choice_to_json c)
    | Error e -> p (Printf.sprintf "choice_combo_%d" i) e)
  [
    "auto"; "none"; "required"; "Auto"; "AUTO"; " auto"; "auto "; "";
    "tool"; "a\"b"; "a\\b"; "a\nb"; "a\rb"; "a\tb"; "a\008b"; "a\012b";
    "a\011b"; "a\127b"; "a\001b"; "a\255b"; "\195\169"; "a b"; "a'b";
    "%S"; "{ type: \"tool\" }"; "none\000x";
  ]

(* Duplicate keys: direct Object construction, first match wins. *)
let dup_cases =
  [
    Json.Object
      [
        ("type", Json.String "namespace");
        ("type", Json.String "tool");
        ("name", Json.String "ns");
        ("description", Json.String "d");
        ("inputSchema", Json.Number "1");
        ("tools", Json.Array []);
      ];
    Json.Object
      [
        ("type", Json.String "tool");
        ("type", Json.String "namespace");
        ("name", Json.String "t");
        ("tools", Json.Array []);
      ];
    Json.Object
      [
        ("name", Json.String "first");
        ("name", Json.String "second");
        ("async", Json.Bool true);
        ("async", Json.Bool false);
      ];
    Json.Object [ ("async", Json.String "x"); ("async", Json.Bool true) ];
    Json.Object
      [
        ("type", Json.String "namespace");
        ("description", Json.Null);
        ("description", Json.String "d2");
      ];
    Json.Object
      [
        ("type", Json.String "namespace");
        ("description", Json.String "d1");
        ("description", Json.Null);
      ];
    Json.Object
      [
        ("type", Json.String "namespace");
        ("tools", Json.String "x");
        ("tools", Json.Array [ Json.Object [] ]);
      ];
    Json.Object
      [
        ("inputSchema", Json.Number "1");
        ("inputSchema", Json.Number "2");
      ];
    Json.Object
      [
        ("type", Json.String "namespace");
        ("name", Json.Number "7");
        ("name", Json.String "later");
      ];
  ]

let () =
  List.iteri
    (fun i j ->
      pj (Printf.sprintf "dup_%d" i) (R.tool_entry_to_json (R.tool_entry_of_json j)))
  dup_cases

(* Wrong types / missing / non-object defaults. *)
let shape_cases =
  [
    Json.Object [];
    Json.Object [ ("type", Json.String "namespace") ];
    Json.Object [ ("type", Json.String "Namespace"); ("name", Json.String "n");
                  ("description", Json.String "d");
                  ("tools", Json.Array [ Json.Object [] ]) ];
    Json.Object [ ("type", Json.Number "3"); ("name", Json.String "n") ];
    Json.Object [ ("type", Json.Null); ("async", Json.Bool false) ];
    Json.Object
      [
        ("name", Json.String "n");
        ("description", Json.String "d");
        ("tools", Json.Array [ Json.Object [] ]);
      ];
    Json.Object
      [
        ("type", Json.String "namespace");
        ("name", Json.Number "7");
        ("description", Json.Bool true);
        ("tools", Json.String "x");
      ];
    Json.Object
      [
        ("type", Json.String "namespace");
        ("tools",
         Json.Array
           [ Json.String "s"; Json.Number "42"; Json.Null; Json.Array [];
             Json.Bool true ]);
      ];
    Json.Object
      [
        ("name", Json.Number "7");
        ("description", Json.Array []);
        ("inputSchema", Json.Null);
        ("async", Json.String "yes");
      ];
    Json.Object [ ("inputSchema", Json.String "schema"); ("async", Json.Number "0") ];
    Json.String "str";
    Json.Number "42";
    Json.Null;
    Json.Array [ Json.Number "1" ];
    Json.Bool true;
  ]

let () =
  List.iteri
    (fun i j ->
      pj (Printf.sprintf "shape_%d" i)
      (R.tool_entry_to_json (R.tool_entry_of_json j)))
  shape_cases

(* tool_result_value inference vs explicit type. *)
let () =
  List.iteri
  (fun i (rt, v) ->
    pj (Printf.sprintf "result_%d" i) (R.tool_result_value ?result_type:rt v))
  [
    (None, Json.String "hi");
    (None, Json.Number "1");
    (None, Json.Null);
    (None, Json.Bool false);
    (Some "json", Json.String "hi");
    (Some "text", Json.Number "1");
    (Some "", Json.String "hi");
  ]

(* make_request order/defaults, observed field by field. *)
let show_req label (r : R.request) =
  p (label ^ "_head")
    (String.concat "|"
       [ r.model_id; r.provider; r.kind;
         (match r.max_tokens with None -> "None" | Some n -> string_of_int n);
         (match r.temperature with
          | None -> "None"
          | Some f -> Printf.sprintf "%016Lx" (Int64.bits_of_float f)) ]);
  List.iteri (fun i j -> pj (Printf.sprintf "%s_sys_%d" label i) j) r.system;
  List.iteri
    (fun i (m : R.message) ->
      p (Printf.sprintf "%s_msg_%d" label i)
        (m.role ^ "\n"
        ^ String.concat "\n" (List.map Json.to_string m.content)))
    r.messages;
  List.iteri
    (fun i t -> pj (Printf.sprintf "%s_tool_%d" label i) (R.tool_entry_to_json t))
    r.tools;
  (match r.tool_choice with
   | None -> Printf.printf "%s_choice None\n" label
   | Some c -> pj (label ^ "_choice") (R.tool_choice_to_json c));
  List.iter
    (fun (k, v) ->
      match v with
      | None -> Printf.printf "%s_%s None\n" label k
      | Some j -> pj (label ^ "_" ^ k) j)
    [
      ("native", r.native); ("http", r.http);
      ("model_options", r.model_options);
      ("model_compatibility", r.model_compatibility);
    ]

let () = show_req "req_none" (R.make_request ~model_id:"m" ~provider:"p" ());
show_req "req_full"
  (R.make_request ~model_id:"m" ~provider:"p" ~system:"sys" ~prompt:"hi"
     ~messages:[ R.user_message "first"; R.assistant_message "second" ]
     ~tools:[ R.Tool { name = "t"; description = "d";
                        input_schema = Json.Object []; async_ = Some true } ]
     ~tool_choice:(R.Tool_named "t") ~max_tokens:42 ~temperature:(-0.0)
     ~native:(Json.Number "1") ~http:(Json.String "h")
     ~model_options:(Json.Bool true) ~model_compatibility:Json.Null ());
show_req "req_prompt_only"
  (R.make_request ~model_id:"" ~provider:"" ~prompt:"" ());
p "gen_fields" (String.concat "," R.generation_option_fields)

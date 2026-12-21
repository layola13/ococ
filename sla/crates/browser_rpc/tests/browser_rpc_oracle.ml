(* Differential oracle for browser_rpc: the original
   lib/browser_rpc.ml @181 baseline e5af7620 verbatim (with
   real lib/json.ml / lib/message.ml), driven through the
   same cases as browser_rpc_harness.sla. json_of_message
   below mirrors lib/browser_tools.ml's conversion (the
   shape the PRE oracle used) so Message.json schemas print
   through Json.to_string. esc: printable ASCII except
   backslash as-is, else \xHH. *)
open Browser_rpc

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if code >= 32 && code <= 126 && c <> '\\' then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" code))
    s;
  Buffer.contents buf

let line label value = Printf.printf "%s=%s\n" label (esc value)
let b value = if value then "1" else "0"
let bs value = if value then "true" else "false"
let join sep values = String.concat sep values

let rec json_of_message : Message.json -> Json.t = function
  | Message.Null -> Json.Null
  | Message.Bool value -> Json.Bool value
  | Message.Int value -> Json.Number (string_of_int value)
  | Message.Float value ->
      Json.Number
        (if Float.is_integer value && abs_float value < 9.007199254740992e15
         then string_of_int (int_of_float value)
         else Printf.sprintf "%.17g" value)
  | Message.String text -> Json.String text
  | Message.Array items -> Json.Array (List.map json_of_message items)
  | Message.Object fields ->
      Json.Object
        (List.map (fun (key, value) -> (key, json_of_message value)) fields)

let schema_s schema = Json.to_string (json_of_message schema)
let je_s json = Json.to_string json

let field_s (name, schema, required) =
  name ^ ":" ^ (if required then "req" else "opt") ^ ":" ^ schema_s schema

let fields_s fields = join ";" (List.map field_s fields)

let res_unit = function Ok () -> "ok" | Error e -> "err:" ^ e
let res_str = function Ok s -> "ok:" ^ s | Error e -> "err:" ^ e
let res_bool = function Ok v -> "ok:" ^ bs v | Error e -> "err:" ^ e
let res_int = function Ok n -> "ok:" ^ string_of_int n | Error e -> "err:" ^ e

let opt_str_s = function
  | Ok None -> "ok:none"
  | Ok (Some s) -> "ok:some:" ^ s
  | Error e -> "err:" ^ e

let opt_bool_s = function
  | Ok None -> "ok:none"
  | Ok (Some v) -> "ok:some:" ^ bs v
  | Error e -> "err:" ^ e

let opt_int_s = function
  | Ok None -> "ok:none"
  | Ok (Some n) -> "ok:some:" ^ string_of_int n
  | Error e -> "err:" ^ e

let tab_res = function
  | Ok tab -> "ok:" ^ je_s (tab_to_json tab)
  | Error e -> "err:" ^ e

let state_res = function
  | Ok state -> "ok:" ^ je_s (state_to_json state)
  | Error e -> "err:" ^ e

let file_info_res = function
  | Ok info -> "ok:" ^ je_s (file_info_to_json info)
  | Error e -> "err:" ^ e

let file_res = function
  | Ok file -> "ok:" ^ je_s (file_to_json file)
  | Error e -> "err:" ^ e

let files_res = function
  | Ok files -> "ok:" ^ je_s (Json.Array (List.map file_to_json files))
  | Error e -> "err:" ^ e

let target_res = function
  | Ok target -> "ok:" ^ je_s (target_to_json target)
  | Error e -> "err:" ^ e

let result_res = function
  | Ok result -> "ok:" ^ je_s (result_to_json result)
  | Error e -> "err:" ^ e

let outcome_res = function
  | Ok outcome -> "ok:" ^ je_s (outcome_to_json outcome)
  | Error e -> "err:" ^ e

let shown_res = function
  | Ok shown -> "ok:" ^ je_s (shown_to_json shown)
  | Error e -> "err:" ^ e

let tunnel_target_res = function
  | Ok target -> "ok:" ^ je_s (tunnel_target_to_json target)
  | Error e -> "err:" ^ e

let tunnel_read_res = function
  | Ok read -> "ok:" ^ je_s (tunnel_read_to_json read)
  | Error e -> "err:" ^ e

let tunnel_ticket_res = function
  | Ok ticket -> "ok:" ^ je_s (tunnel_ticket_to_json ticket)
  | Error e -> "err:" ^ e

let command_res = function
  | Ok command -> "ok:" ^ je_s (command_to_json command)
  | Error e -> "err:" ^ e

let action_res = function
  | Ok (name, json) -> "ok:" ^ name ^ ":" ^ je_s json
  | Error e -> "err:" ^ e

let tool_res = function Ok json -> "ok:" ^ je_s json | Error e -> "err:" ^ e
let json_res = function Ok json -> "ok:" ^ je_s json | Error e -> "err:" ^ e

let repeat_byte c n = String.make n c

let repeat_str s n =
  let buf = Buffer.create (String.length s * n) in
  for _ = 1 to n do Buffer.add_string buf s done;
  Buffer.contents buf

let pattern_bytes n =
  String.init n (fun i -> Char.chr ((i * 37 + 11) mod 251))

let tab_id = "tab_123e4567-e89b-12d3-a456-426614174000"
let file_id = "file_123e4567-e89b-12d3-a456-426614174000"

let mk_tab id url title loading load_error back forward generation =
  Json.Object
    ([ ("id", Json.String id); ("url", Json.String url);
       ("title", Json.String title); ("loading", Json.Bool loading) ]
    @ (match load_error with
       | Some e -> [ ("loadError", Json.String e) ]
       | None -> [])
    @ [ ("canGoBack", Json.Bool back); ("canGoForward", Json.Bool forward);
        ("generation", Json.Number (string_of_int generation)) ])

let good_tab = mk_tab tab_id "https://example.com/" "Example" false None true false 3

let good_file =
  Json.Object
    [ ("id", Json.String file_id); ("name", Json.String "a.txt");
      ("mime", Json.String "text/plain"); ("data", Json.String "aGk=") ]

let props_s schema = join "," (List.map fst (schema_properties schema))
let required_s schema = join "," (schema_required schema)

let url_protocol_s input =
  match url_protocol input with
  | Some (protocol, rest) -> protocol ^ "|" ^ rest
  | None -> "-"

let group_pre () =
  line "browser_rpc.constants" (Printf.sprintf "%d/%d/%d/%d" max_file_bytes tunnel_chunk_bytes max_text max_wait_ms);
  line "browser_rpc.url" (((match url_protocol "https://example.com/x" with | Some (protocol, rest) -> protocol ^ rest | None -> "-") ^ "/" ^ b (extension_origin "chrome-extension://abc/page.html") ^ "/" ^ b (extension_origin "https://example.com/") ^ "/" ^ extension_page_refusal "chrome-extension://abc/"));
  line "browser_rpc.loopback" (b (loopback_address "127.0.0.1") ^ b (loopback_address "[::1]:4096") ^ b (loopback_address "192.168.1.1") ^ b (loopback_address "localhost"));
  line "browser_rpc.matches_url" (b (matches_url "https://example.com/a" "https://example.com/*") ^ b (matches_url "https://other.com/a" "https://example.com/*"));
  line "browser_rpc.ids" (b (tab_id_valid "tab_123e4567-e89b-12d3-a456-426614174000") ^ b (tab_id_valid "tab_nope") ^ b (ref_valid "@e12") ^ b (ref_valid "@e0") ^ b (file_id_valid "file_123e4567-e89b-12d3-a456-426614174000"));
  line "browser_rpc.base64" (base64_encode "hello?" ^ "/" ^ res_str (base64_decode "aGVsbG8/"));
  line "browser_rpc.schema" (schema_s (fields_obj [ req "name" (str ~max_length:10 ()); opt "count" count_schema ]));
  line "browser_rpc.validate" ((let schema = fields_obj [ req "name" (str ~max_length:3 ()) ] in let check value = res_unit (validate_against schema value) in check (Json.Object [ ("name", Json.String "ab") ]) ^ "|" ^ check (Json.Object [ ("name", Json.String "abcd") ]) ^ "|" ^ check (Json.Object [])))

let group_constants () =
  line "constants.max_short" (string_of_int max_short);
  line "constants.failure_codes" (join ";" (List.map (fun (k, v) -> k ^ "=" ^ v) failure_codes));
  line "constants.failure_code_all" (join "/" [ Failure_code.unmet; Failure_code.document_changed; Failure_code.stale_ref; Failure_code.preview_unavailable; Failure_code.sign_in_required; Failure_code.operation_failed; Failure_code.navigation_failed; Failure_code.unsupported ]);
  line "constants.rpc" (rpc_id ^ "/" ^ join "," rpc_error_names);
  line "constants.method_names" (join "," method_names);
  line "constants.file_action_names" (join "," file_action_names);
  line "constants.base64_alphabet" (base64_alphabet)

let group_url_protocol () =
  line "url_protocol.list" (join ";" (List.map url_protocol_s ["https://example.com/x"; "HTTP://EXAMPLE.COM/"; "chrome-extension://abc/"; "blob:https://example.com/id"; "blob:chrome-extension://abc/id"; "about:blank"; "file:///tmp/x"; "a:b:c"; "a:"; "://x"; ""; "   https://x  "; "ht\ttps://x"; "h\r\nttps://x"; "+http://x"; "1http://x"; "ht tp://x"; "h+t-p.s://x"; "example.com"; "\012https://x"; "\011https://x"; "HTTPS:foo"; "x"; ":"; "a/b:c"]));
  line "extension_origin.list" (b (extension_origin "chrome-extension://a/") ^ b (extension_origin "moz-extension://a/") ^ b (extension_origin "safari-web-extension://a/") ^ b (extension_origin "ms-browser-extension://a/") ^ b (extension_origin "extension://a/") ^ b (extension_origin "blob:chrome-extension://a/id") ^ b (extension_origin "blob:https://a/id") ^ b (extension_origin "blob:garbage") ^ b (extension_origin "https://a/") ^ b (extension_origin "") ^ b (extension_origin "CHROME-EXTENSION://a/") ^ b (extension_origin "chrome-extensionx://a/") ^ b (extension_origin " blob:moz-extension://a/id "));
  line "extension_refusal.other" (extension_page_refusal "moz-extension://xyz/options.html")

let group_loopback () =
  line "loopback.list" (b (loopback_address "localhost") ^ b (loopback_address "sub.localhost") ^ b (loopback_address "a.b.localhost") ^ b (loopback_address "localhost:3000/path") ^ b (loopback_address "localhost:abc") ^ b (loopback_address "localhost.") ^ b (loopback_address "notlocalhost") ^ b (loopback_address "localhost.evil.com") ^ b (loopback_address "127.0.0.1") ^ b (loopback_address "127.1.2.3:80/x") ^ b (loopback_address "127.1.2") ^ b (loopback_address "127.1.2.3000") ^ b (loopback_address "127.1.2.3.4") ^ b (loopback_address "[::1]") ^ b (loopback_address "[::1]:4096") ^ b (loopback_address "[::1]x") ^ b (loopback_address "[::2]") ^ b (loopback_address "LOCALHOST") ^ b (loopback_address "foo-bar.localhost") ^ b (loopback_address "-.localhost") ^ b (loopback_address "a..localhost") ^ b (loopback_address "127.0.0.1?x") ^ b (loopback_address "127.0.0.1#x") ^ b (loopback_address "localhost:0") ^ b (loopback_address "localhost:") ^ b (loopback_address "127.0.0.1:") ^ b (loopback_address "127.0.0.1:80abc") ^ b (loopback_address "example.com") ^ b (loopback_address "::1") ^ b (loopback_address "localhost/path") ^ b (loopback_address "a.localhost:9?y") ^ b (loopback_address "127.999.999.999") ^ b (loopback_address "127a.0.0.1"))

let group_matches_url () =
  line "matches_url.list" (b (matches_url "https://example.com/a" "example") ^ b (matches_url "https://example.com/a" "nope") ^ b (matches_url "abc" "") ^ b (matches_url "https://x/dashboard" "**/dashboard") ^ b (matches_url "https://x/a/dashboard" "**/dashboard") ^ b (matches_url "abc" "a*c") ^ b (matches_url "abc" "a*d") ^ b (matches_url "aaabbbccc" "a*b*c") ^ b (matches_url "acb" "a*b*c") ^ b (matches_url "anything" "*") ^ b (matches_url "anything" "**") ^ b (matches_url "abc" "a**") ^ b (matches_url "abc" "**c") ^ b (matches_url "abc" "**d") ^ b (matches_url "ab" "a*ab") ^ b (matches_url "aa" "a*a") ^ b (matches_url "ABC" "a*c") ^ b (matches_url "a/b/c" "a/*/c") ^ b (matches_url "a/b/c" "a/*") ^ b (matches_url "xyz" "x***z") ^ b (matches_url "xyz" "*y*") ^ b (matches_url "xyz" "*w*") ^ b (matches_url "" "*") ^ b (matches_url "" "") ^ b (matches_url "abcabc" "*abc*abc*"))

let group_ids () =
  line "ids.tab" (b (tab_id_valid tab_id) ^ b (tab_id_valid "tab_123E4567-e89b-12d3-a456-426614174000") ^ b (tab_id_valid "tab_123g4567-e89b-12d3-a456-426614174000") ^ b (tab_id_valid "tab_123e4567-e89b-12d3-a456-42661417400") ^ b (tab_id_valid "tab_123e4567-e89b-12d3-a456-4266141740000") ^ b (tab_id_valid ("tab_" ^ String.make 36 '-')) ^ b (tab_id_valid ("tab_" ^ String.make 36 'a')) ^ b (tab_id_valid "xab_123e4567-e89b-12d3-a456-426614174000") ^ b (tab_id_valid ""));
  line "ids.file" (b (file_id_valid file_id) ^ b (file_id_valid "file_123E4567-e89b-12d3-a456-426614174000") ^ b (file_id_valid "tab_123e4567-e89b-12d3-a456-426614174000") ^ b (file_id_valid ("file_" ^ String.make 36 '0')) ^ b (file_id_valid ""));
  line "ids.ref" (b (ref_valid "e1") ^ b (ref_valid "@e12") ^ b (ref_valid "e0") ^ b (ref_valid "@e0") ^ b (ref_valid "e") ^ b (ref_valid "@") ^ b (ref_valid "e01") ^ b (ref_valid "e123") ^ b (ref_valid "@e") ^ b (ref_valid "ee1") ^ b (ref_valid "E1") ^ b (ref_valid "@e1x") ^ b (ref_valid "e1 ") ^ b (ref_valid "") ^ b (ref_valid "@e9007199254740993"))

let group_base64 () =
  line "base64.encode" (join "/" (List.map base64_encode [ ""; "f"; "fo"; "foo"; "foob"; "fooba"; "foobar"; "\000\255\254"; pattern_bytes 64; pattern_bytes 63; pattern_bytes 65 ]));
  line "base64.decode" (join "/" (List.map (fun s -> res_str (base64_decode s)) [ ""; "Zg=="; "Zm8="; "Zm9v"; "Zm9vYg=="; "Zm9vYmE="; "Zm9vYmFy"; "===="; "YQ==YQ=="; "YQ"; "YQ="; "YWI="; "YQ== "; " YQ=="; "YR=="; "YQ=A"; "****"; "Zm9v\n" ]));
  line "base64.roundtrip" (res_str (base64_decode (base64_encode (pattern_bytes 100))))

let group_schema_ctors () =
  line "ctor.obj" (schema_s (obj [ ("a", str ()) ] [ "a" ]));
  line "ctor.obj_desc" (schema_s (obj ~description:"D" [] []));
  line "ctor.str_all" (schema_s (str ~description:"D" ~min_length:1 ~max_length:9 ~pattern:"^x$" ()));
  line "ctor.str_none" (schema_s (str ()));
  line "ctor.int_all" (schema_s (int_ ~description:"D" ~minimum:(-5) ~maximum:5 ()));
  line "ctor.int_none" (schema_s (int_ ()));
  line "ctor.finite" (schema_s (finite ~description:"D" ~minimum:0 ()));
  line "ctor.finite_none" (schema_s (finite ()));
  line "ctor.bool" (schema_s (bool_ ~description:"D" ()) ^ "/" ^ schema_s (bool_ ()));
  line "ctor.literals" (schema_s (literals ~description:"D" [ "a"; "b" ]) ^ "/" ^ schema_s (literals []));
  line "ctor.int_literals" (schema_s (int_literals [ 1; 2; -3 ]));
  line "ctor.literal" (schema_s (literal "x") ^ "/" ^ schema_s (int_literal 4));
  line "ctor.array" (schema_s (array ~min_items:1 ~max_items:3 (str ())) ^ "/" ^ schema_s (array (int_ ())));
  line "ctor.union" (schema_s (union ~description:"D" [ str (); int_ () ]) ^ "/" ^ schema_s (union []));
  line "ctor.null_or" (schema_s (null_or (str ())));
  line "ctor.json_void" (schema_s json_schema ^ "/" ^ schema_s void_schema);
  line "ctor.bytes" (schema_s (bytes_schema 123));
  line "ctor.with_description" (schema_s (with_description "new" (str ~description:"old" ~max_length:3 ())) ^ "/" ^ schema_s (with_description "d" (int_ ())) ^ "/" ^ schema_s (with_description "d" (Message.String "x")));
  line "ctor.fields_obj_desc" (schema_s (fields_obj ~description:"D" [ req "a" (str ()); opt "b" (int_ ()); req "c" (bool_ ()) ]));
  line "ctor.fields_obj_empty" (schema_s (fields_obj []))

let group_shared_0 () =
  line "shared.text_schema" (schema_s text_schema);
  line "shared.short_schema" (schema_s short_schema);
  line "shared.count_schema" (schema_s count_schema);
  line "shared.limit_schema" (schema_s limit_schema);
  line "shared.timeout_ms_schema" (schema_s timeout_ms_schema);
  line "shared.wait_ms_schema" (schema_s wait_ms_schema)

let group_shared_1 () =
  line "shared.tab_schema" (schema_s tab_schema);
  line "shared.state_schema" (schema_s state_schema);
  line "shared.file_info_schema" (schema_s file_info_schema);
  line "shared.file_schema" (schema_s file_schema);
  line "shared.saved_schema" (schema_s saved_schema);
  line "shared.level_schema" (schema_s level_schema)

let group_shared_2 () =
  line "shared.resource_type_schema" (schema_s resource_type_schema);
  line "shared.headers_schema" (schema_s headers_schema);
  line "shared.body_schema" (schema_s body_schema);
  line "shared.network_request_schema" (schema_s network_request_schema);
  line "shared.console_entry_schema" (schema_s console_entry_schema);
  line "shared.snapshot_schema" (schema_s snapshot_schema)

let group_shared_3 () =
  line "shared.fill_text_schema" (schema_s fill_text_schema);
  line "shared.entry_schema" (schema_s entry_schema);
  line "shared.node_schema" (schema_s node_schema);
  line "shared.metrics_schema" (schema_s metrics_schema);
  line "shared.profiled_schema" (schema_s profiled_schema);
  line "shared.recording_schema" (schema_s recording_schema)

let group_shared_4 () =
  line "shared.waited_schema" (schema_s waited_schema);
  line "shared.file_tab_schema" (schema_s file_tab_schema);
  line "shared.shown_schema" (schema_s shown_schema);
  line "shared.target_schema" (schema_s target_schema);
  line "shared.action_schema" (schema_s action_schema);
  line "shared.command_schema" (schema_s command_schema)

let group_shared_5 () =
  line "shared.result_schema" (schema_s result_schema);
  line "shared.outcome_schema" (schema_s outcome_schema);
  line "shared.tunnel_target_schema" (schema_s tunnel_target_schema);
  line "shared.tunnel_read_schema" (schema_s tunnel_read_schema);
  line "shared.tunnel_ticket_schema" (schema_s tunnel_ticket_schema);
  line "shared.control_schema" (schema_s control_schema)

let group_shared_fields () =
  line "shared.tab_id_schema" (schema_s (tab_id_schema ()) ^ "/" ^ schema_s (tab_id_schema ~description:"D" ()));
  line "shared.ref_schema" (schema_s (ref_schema ()) ^ "/" ^ schema_s (ref_schema ~description:"D" ()));
  line "shared.file_id_schema" (schema_s (file_id_schema ()) ^ "/" ^ schema_s (file_id_schema ~description:"D" ()));
  line "shared.tab_field" (field_s tab_field);
  line "shared.tab_fields" (fields_s tab_fields);
  line "shared.frame_fields" (fields_s frame_fields);
  line "shared.target_fields" (fields_s target_fields);
  line "shared.evaluate_ref_field" (field_s evaluate_ref_field);
  line "shared.artifact_fields" (fields_s artifact_fields);
  line "shared.tab_struct_fields" (fields_s tab_struct_fields);
  line "shared.files_field" (field_s files_field);
  line "shared.page_field" (field_s page_field);
  line "shared.snapshot_options_fields" (fields_s snapshot_options_fields);
  line "shared.body_options_fields" (fields_s body_options_fields);
  line "shared.web_address_field" (field_s web_address_field);
  line "shared.workspace_file_field" (field_s workspace_file_field);
  line "shared.focus_field" (field_s focus_field);
  line "shared.file_action_schemas" (join ";" (List.map (fun (name, schema) -> name ^ ":" ^ schema_s schema) file_action_schemas));
  line "shared.operation_of_name" ((match operation_of_name "wait" with Some op -> op.name ^ "/" ^ string_of_int (String.length op.description) | None -> "-") ^ "/" ^ (match operation_of_name "nope" with Some _ -> "some" | None -> "none"))

let group_codec_tab () =
  line "tab.valid" (tab_res (tab_of_json good_tab));
  line "tab.load_error" (tab_res (tab_of_json (mk_tab tab_id "about:blank" "" true (Some "boom") false true 0)));
  line "tab.non_object" (tab_res (tab_of_json (Json.String "x")));
  line "tab.missing_id" (tab_res (tab_of_json (Json.Object [])));
  line "tab.bad_id" (tab_res (tab_of_json (mk_tab "tab_nope" "u" "t" false None false false 0)));
  line "tab.url_long" (tab_res (tab_of_json (mk_tab tab_id (repeat_byte 'a' 16385) "t" false None false false 0)));
  line "tab.url_max" (tab_res (tab_of_json (mk_tab tab_id (repeat_byte 'a' 16384) "t" false None false false 0)));
  line "tab.title_long" (tab_res (tab_of_json (mk_tab tab_id "u" (repeat_byte 'a' 2049) false None false false 0)));
  line "tab.loading_type" (tab_res (tab_of_json (Json.Object [("id", (Json.String tab_id)); ("url", (Json.String "u")); ("title", (Json.String "t")); ("loading", (Json.String "yes"))])));
  line "tab.load_error_type" (tab_res (tab_of_json (Json.Object [ ("id", Json.String tab_id); ("url", Json.String "u"); ("title", Json.String "t"); ("loading", Json.Bool false); ("loadError", Json.Number "1") ])));
  line "tab.generation_negative" (tab_res (tab_of_json (mk_tab tab_id "u" "t" false None false false (-1))));
  line "tab.generation_float" (tab_res (tab_of_json (Json.Object [("id", (Json.String tab_id)); ("url", (Json.String "u")); ("title", (Json.String "t")); ("loading", (Json.Bool false)); ("canGoBack", (Json.Bool false)); ("canGoForward", (Json.Bool false)); ("generation", (Json.Number "1.5"))])))

let group_codec_tab2 () =
  line "tab.generation_integral_float" (tab_res (tab_of_json (Json.Object [("id", (Json.String tab_id)); ("url", (Json.String "u")); ("title", (Json.String "t")); ("loading", (Json.Bool false)); ("canGoBack", (Json.Bool false)); ("canGoForward", (Json.Bool false)); ("generation", (Json.Number "2.0"))])));
  line "tab.extra_field" (tab_res (tab_of_json (Json.Object [ ("id", Json.String tab_id); ("url", Json.String "u"); ("title", Json.String "t"); ("loading", Json.Bool false); ("canGoBack", Json.Bool false); ("canGoForward", Json.Bool false); ("generation", Json.Number "1"); ("extra", Json.Bool true) ])));
  line "tab.duplicate_id" (tab_res (tab_of_json (Json.Object [ ("id", Json.String "tab_nope"); ("id", Json.String tab_id); ("url", Json.String "u"); ("title", Json.String "t"); ("loading", Json.Bool false); ("canGoBack", Json.Bool false); ("canGoForward", Json.Bool false); ("generation", Json.Number "1") ])));
  line "state.empty" (state_res (state_of_json (Json.Object [("tabs", (Json.Array [])); ("focusedTabID", Json.Null)])));
  line "state.full" (state_res (state_of_json (Json.Object [("tabs", (Json.Array [good_tab])); ("focusedTabID", (Json.String tab_id))])));
  line "state.tabs_type" (state_res (state_of_json (Json.Object [("tabs", (Json.String "x")); ("focusedTabID", Json.Null)])));
  line "state.tab_invalid" (state_res (state_of_json (Json.Object [("tabs", (Json.Array [(Json.Object [])])); ("focusedTabID", Json.Null)])));
  line "state.focused_bad" (state_res (state_of_json (Json.Object [("tabs", (Json.Array [])); ("focusedTabID", (Json.String "tab_nope"))])));
  line "state.focused_type" (state_res (state_of_json (Json.Object [("tabs", (Json.Array [])); ("focusedTabID", (Json.Number "1"))])));
  line "state.missing_focused" (state_res (state_of_json (Json.Object [("tabs", (Json.Array []))])));
  line "state.non_object" (state_res (state_of_json (Json.Array [])))

let group_codec_file () =
  line "file_info.valid" (file_info_res (file_info_of_json (Json.Object [("id", (Json.String file_id)); ("name", (Json.String "a.txt")); ("mime", (Json.String "text/plain")); ("bytes", (Json.Number "42")); ("path", (Json.String "/tmp/a.txt"))])));
  line "file_info.bad_id" (file_info_res (file_info_of_json (Json.Object [("id", (Json.String "file_nope"))])));
  line "file_info.bytes_negative" (file_info_res (file_info_of_json (Json.Object [("id", (Json.String file_id)); ("name", (Json.String "a")); ("mime", (Json.String "m")); ("bytes", (Json.Number "-1")); ("path", (Json.String "p"))])));
  line "file_info.missing_path" (file_info_res (file_info_of_json (Json.Object [("id", (Json.String file_id)); ("name", (Json.String "a")); ("mime", (Json.String "m")); ("bytes", (Json.Number "1"))])));
  line "file.valid" (file_res (file_of_json good_file));
  line "file.binary" (file_res (file_of_json (Json.Object [("id", (Json.String file_id)); ("name", (Json.String "b")); ("mime", (Json.String "m")); ("data", (Json.String "AP/+"))])));
  line "file.bad_base64" (file_res (file_of_json (Json.Object [("id", (Json.String file_id)); ("name", (Json.String "b")); ("mime", (Json.String "m")); ("data", (Json.String "****"))])));
  line "file.missing_data" (file_res (file_of_json (Json.Object [("id", (Json.String file_id)); ("name", (Json.String "b")); ("mime", (Json.String "m"))])));
  line "file.name_long" (file_res (file_of_json (Json.Object [ ("id", Json.String file_id); ("name", Json.String (repeat_byte 'a' 2049)); ("mime", Json.String "m"); ("data", Json.String "") ])));
  line "files_field.valid" (files_res (files_field_of_json (Json.Object [("files", (Json.Array [good_file; good_file]))])));
  line "files_field.type" (files_res (files_field_of_json (Json.Object [("files", (Json.String "x"))])));
  line "files_field.missing" (files_res (files_field_of_json (Json.Object [])))

let group_codec_target_result () =
  line "target.valid" (target_res (target_of_json (Json.Object [("resources", (Json.Array [(Json.String "a"); (Json.String "b")])); ("key", (Json.String "k"))])));
  line "target.resources_type" (target_res (target_of_json (Json.Object [("resources", (Json.String "a")); ("key", (Json.String "k"))])));
  line "target.resource_type" (target_res (target_of_json (Json.Object [("resources", (Json.Array [(Json.Number "1")])); ("key", (Json.String "k"))])));
  line "target.resource_long" (target_res (target_of_json (Json.Object [ ("resources", Json.Array [ Json.String (repeat_byte 'a' 100001) ]); ("key", Json.String "k") ])));
  line "target.key_long" (target_res (target_of_json (Json.Object [ ("resources", Json.Array []); ("key", Json.String (repeat_byte 'a' 100001)) ])));
  line "result.valid" (result_res (result_of_json (Json.Object [("value", (Json.Object [("n", (Json.Number "1"))])); ("files", (Json.Array [good_file]))])));
  line "result.value_null" (result_res (result_of_json (Json.Object [("value", Json.Null); ("files", (Json.Array []))])));
  line "result.missing_value" (result_res (result_of_json (Json.Object [("files", (Json.Array []))])));
  line "result.files_invalid" (result_res (result_of_json (Json.Object [("value", (Json.Number "1")); ("files", (Json.Array [(Json.Object [])]))])));
  line "outcome.success" (outcome_res (outcome_of_json (Json.Object [("type", (Json.String "success")); ("result", (Json.Object [("value", (Json.String "v")); ("files", (Json.Array []))]))])));
  line "outcome.failure" (outcome_res (outcome_of_json (Json.Object [("type", (Json.String "failure")); ("code", (Json.String "stale_ref")); ("message", (Json.String "gone"))])));
  line "outcome.unknown" (outcome_res (outcome_of_json (Json.Object [("type", (Json.String "weird"))])));
  line "outcome.missing_type" (outcome_res (outcome_of_json (Json.Object [])));
  line "outcome.code_long" (outcome_res (outcome_of_json (Json.Object [ ("type", Json.String "failure"); ("code", Json.String (repeat_byte 'a' 2049)); ("message", Json.String "m") ])));
  line "outcome.result_invalid" (outcome_res (outcome_of_json (Json.Object [("type", (Json.String "success")); ("result", (Json.Object []))])))

let group_codec_shown_tunnel () =
  line "shown.minimal" (shown_res (shown_of_json (Json.Object [("path", (Json.String "report.html"))])));
  line "shown.full" (shown_res (shown_of_json (Json.Object [("path", (Json.String "r.html")); ("tabID", (Json.String tab_id)); ("url", (Json.String "file:///r.html")); ("tab", good_tab)])));
  line "shown.bad_tab_id" (shown_res (shown_of_json (Json.Object [("path", (Json.String "r")); ("tabID", (Json.String "tab_nope"))])));
  line "shown.null_tab_id" (shown_res (shown_of_json (Json.Object [("path", (Json.String "r")); ("tabID", Json.Null)])));
  line "shown.url_type" (shown_res (shown_of_json (Json.Object [("path", (Json.String "r")); ("url", (Json.Number "1"))])));
  line "shown.tab_invalid" (shown_res (shown_of_json (Json.Object [("path", (Json.String "r")); ("tab", (Json.Object []))])));
  line "shown.missing_path" (shown_res (shown_of_json (Json.Object [])));
  line "tunnel_target.valid" (tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "example.com")); ("port", (Json.Number "443"))])));
  line "tunnel_target.host_chars" (tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "a_b:c%d-e.f")); ("port", (Json.Number "1"))])));
  line "tunnel_target.host_bad" (tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "a/b")); ("port", (Json.Number "1"))])));
  line "tunnel_target.host_empty" (tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "")); ("port", (Json.Number "1"))])));
  line "tunnel_target.host_long" (tunnel_target_res (tunnel_target_of_json (Json.Object [ ("host", Json.String (repeat_byte 'a' 254)); ("port", Json.Number "1") ])));
  line "tunnel_target.port_bounds" (tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "h")); ("port", (Json.Number "0"))])) ^ "/" ^ tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "h")); ("port", (Json.Number "65536"))])) ^ "/" ^ tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "h")); ("port", (Json.Number "65535"))])));
  line "tunnel_target.port_type" (tunnel_target_res (tunnel_target_of_json (Json.Object [("host", (Json.String "h")); ("port", (Json.String "443"))])));
  line "tunnel_read.valid" (tunnel_read_res (tunnel_read_of_json (Json.Object [("data", (Json.String "aGk=")); ("eof", (Json.Bool true))])));
  line "tunnel_read.eof_missing" (tunnel_read_res (tunnel_read_of_json (Json.Object [("data", (Json.String "aGk="))])));
  line "tunnel_read.bad_base64" (tunnel_read_res (tunnel_read_of_json (Json.Object [("data", (Json.String "***")); ("eof", (Json.Bool false))])));
  line "tunnel_ticket.valid" (tunnel_ticket_res (tunnel_ticket_of_json (Json.Object [("ticket", (Json.String "t1")); ("expiresIn", (Json.Number "60")); ("protocol", (Json.Number "1")); ("path", (Json.String "/api/experimental/browser/tunnel"))])));
  line "tunnel_ticket.protocol" (tunnel_ticket_res (tunnel_ticket_of_json (Json.Object [("ticket", (Json.String "t")); ("expiresIn", (Json.Number "1")); ("protocol", (Json.Number "2")); ("path", (Json.String "/api/experimental/browser/tunnel"))])));
  line "tunnel_ticket.path" (tunnel_ticket_res (tunnel_ticket_of_json (Json.Object [("ticket", (Json.String "t")); ("expiresIn", (Json.Number "1")); ("protocol", (Json.Number "1")); ("path", (Json.String "/other"))])));
  line "tunnel_ticket.expires_negative" (tunnel_ticket_res (tunnel_ticket_of_json (Json.Object [("ticket", (Json.String "t")); ("expiresIn", (Json.Number "-1")); ("protocol", (Json.Number "1")); ("path", (Json.String "/api/experimental/browser/tunnel"))])))

let group_validate1 () =
  line "validate.anyof_match" (res_unit (validate_against (union [ str (); int_ () ]) (Json.String "x")));
  line "validate.anyof_match2" (res_unit (validate_against (union [ str (); int_ () ]) (Json.Number "3")));
  line "validate.anyof_none" (res_unit (validate_against (union [ str (); int_ () ]) (Json.Bool true)));
  line "validate.anyof_empty" (res_unit (validate_against (union []) Json.Null));
  line "validate.const_string" (res_unit (validate_against (literal "go") (Json.String "go")));
  line "validate.const_string_bad" (res_unit (validate_against (literal "go") (Json.String "stop")));
  line "validate.const_string_type" (res_unit (validate_against (literal "go") (Json.Number "1")));
  line "validate.const_int" (res_unit (validate_against (int_literal 4) (Json.Number "4.0")));
  line "validate.const_int_bad" (res_unit (validate_against (int_literal 4) (Json.Number "5")));
  line "validate.enum_string" (res_unit (validate_against (literals [ "a"; "b" ]) (Json.String "b")));
  line "validate.enum_string_bad" (res_unit (validate_against (literals [ "a"; "b" ]) (Json.String "c")));
  line "validate.enum_int" (res_unit (validate_against (int_literals [ 1; 2 ]) (Json.Number "2.0")));
  line "validate.enum_int_bad" (res_unit (validate_against (int_literals [ 1; 2 ]) (Json.String "1")));
  line "validate.json_any" (res_unit (validate_against json_schema (Json.Object [("a", (Json.Array [(Json.Number "1")]))])));
  line "validate.string_ok" (res_unit (validate_against (str ~min_length:2 ~max_length:3 ()) (Json.String "ab")));
  line "validate.string_short" (res_unit (validate_against (str ~min_length:2 ()) (Json.String "a")));
  line "validate.string_long" (res_unit (validate_against (str ~max_length:3 ()) (Json.String "abcd")));
  line "validate.string_type" (res_unit (validate_against (str ()) (Json.Number "1")))

let group_validate2 () =
  line "validate.pattern_tab_ok" (res_unit (validate_against (tab_id_schema ()) (Json.String tab_id)));
  line "validate.pattern_tab_bad" (res_unit (validate_against (tab_id_schema ()) (Json.String "tab_nope")));
  line "validate.pattern_file_ok" (res_unit (validate_against (file_id_schema ()) (Json.String file_id)));
  line "validate.pattern_file_bad" (res_unit (validate_against (file_id_schema ()) (Json.String "file_nope")));
  line "validate.pattern_ref_ok" (res_unit (validate_against (ref_schema ()) (Json.String "@e12")));
  line "validate.pattern_ref_bad" (res_unit (validate_against (ref_schema ()) (Json.String "e0")));
  line "validate.pattern_host_ok" (res_unit (validate_against (str ~pattern:"^[a-zA-Z0-9._:%-]+$" ()) (Json.String "a.b:c")));
  line "validate.pattern_host_bad" (res_unit (validate_against (str ~pattern:"^[a-zA-Z0-9._:%-]+$" ()) (Json.String "a/b")));
  line "validate.pattern_host_empty" (res_unit (validate_against (str ~pattern:"^[a-zA-Z0-9._:%-]+$" ()) (Json.String "")));
  line "validate.pattern_unknown" (res_unit (validate_against (str ~pattern:"^zzz$" ()) (Json.String "anything")));
  line "validate.bytes_ok" (res_unit (validate_against (bytes_schema 3) (Json.String "aGk=")));
  line "validate.bytes_too_large" (res_unit (validate_against (bytes_schema 1) (Json.String "aGk=")));
  line "validate.bytes_bad_base64" (res_unit (validate_against (bytes_schema 10) (Json.String "****")));
  line "validate.bytes_bad_length" (res_unit (validate_against (bytes_schema 10) (Json.String "YQ")))

let group_validate3 () =
  line "validate.integer_ok" (res_unit (validate_against (int_ ~minimum:1 ~maximum:5 ()) (Json.Number "5")));
  line "validate.integer_below" (res_unit (validate_against (int_ ~minimum:1 ()) (Json.Number "0")));
  line "validate.integer_above" (res_unit (validate_against (int_ ~maximum:5 ()) (Json.Number "6")));
  line "validate.integer_float" (res_unit (validate_against (int_ ()) (Json.Number "1.5")));
  line "validate.integer_string" (res_unit (validate_against (int_ ()) (Json.String "1")));
  line "validate.integer_huge" (res_unit (validate_against (int_ ()) (Json.Number "9007199254740992")));
  line "validate.number_ok" (res_unit (validate_against (finite ~minimum:0 ()) (Json.Number "1.5")));
  line "validate.number_below" (res_unit (validate_against (finite ~minimum:0 ()) (Json.Number "-0.5")));
  line "validate.number_int" (res_unit (validate_against (finite ()) (Json.Number "2")));
  line "validate.number_inf" (res_unit (validate_against (finite ()) (Json.Number "1e999")));
  line "validate.number_nan_text" (res_unit (validate_against (finite ()) (Json.Number "nan")));
  line "validate.number_string" (res_unit (validate_against (finite ()) (Json.String "1.5")));
  line "validate.boolean_ok" (res_unit (validate_against (bool_ ()) (Json.Bool false)));
  line "validate.boolean_bad" (res_unit (validate_against (bool_ ()) (Json.Number "0")));
  line "validate.null_ok" (res_unit (validate_against void_schema Json.Null));
  line "validate.null_bad" (res_unit (validate_against void_schema (Json.Number "0")));
  line "validate.null_or_ok" (res_unit (validate_against (null_or (str ())) Json.Null));
  line "validate.null_or_bad" (res_unit (validate_against (null_or (str ())) (Json.Number "1")))

let group_validate4 () =
  line "validate.array_ok" (res_unit (validate_against (array ~min_items:1 ~max_items:2 (int_ ())) (Json.Array [(Json.Number "1"); (Json.Number "2")])));
  line "validate.array_few" (res_unit (validate_against (array ~min_items:1 (int_ ())) (Json.Array [])));
  line "validate.array_many" (res_unit (validate_against (array ~max_items:1 (int_ ())) (Json.Array [(Json.Number "1"); (Json.Number "2")])));
  line "validate.array_item_bad" (res_unit (validate_against (array (int_ ())) (Json.Array [(Json.Number "1"); (Json.String "x")])));
  line "validate.array_type" (res_unit (validate_against (array (int_ ())) (Json.Object [])));
  line "validate.object_ok" (res_unit (validate_against (fields_obj [ req "a" (str ()); opt "b" (int_ ()) ]) (Json.Object [("a", (Json.String "x"))])));
  line "validate.object_missing" (res_unit (validate_against (fields_obj [ req "a" (str ()); req "b" (int_ ()) ]) (Json.Object [])));
  line "validate.object_unknown_ok" (res_unit (validate_against (fields_obj [ req "a" (str ()) ]) (Json.Object [("a", (Json.String "x")); ("zzz", (Json.Number "1"))])));
  line "validate.object_field_bad" (res_unit (validate_against (fields_obj [ req "a" (str ~max_length:1 ()) ]) (Json.Object [("a", (Json.String "xy"))])));
  line "validate.object_type" (res_unit (validate_against (fields_obj [ req "a" (str ()) ]) (Json.Array [])));
  line "validate.nested" (res_unit (validate_against (fields_obj [ req "outer" (fields_obj [ req "inner" (array (literals [ "x" ])) ]) ]) (Json.Object [("outer", (Json.Object [("inner", (Json.Array [(Json.String "y")]))]))])));
  line "validate.manual_anyof_not_array" (res_unit (validate_against (Message.Object [ ("anyOf", Message.String "x"); ("type", Message.String "string") ]) (Json.String "ok")));
  line "validate.manual_const_other" (res_unit (validate_against (Message.Object [ ("const", Message.Bool true); ("type", Message.String "boolean") ]) (Json.Bool true)));
  line "validate.manual_enum_not_array" (res_unit (validate_against (Message.Object [ ("enum", Message.String "x") ]) (Json.Number "1")));
  line "validate.manual_type_unknown" (res_unit (validate_against (Message.Object [ ("type", Message.String "weird") ]) (Json.Number "1")));
  line "validate.manual_type_non_string" (res_unit (validate_against (Message.Object [ ("type", Message.Int 3) ]) (Json.Number "1")));
  line "validate.schema_non_object" (res_unit (validate_against (Message.String "x") (Json.Number "1")))

let group_action () =
  line "action.tabs_list" (action_res (validate_action (Json.Object [("type", (Json.String "tabs.list"))])));
  line "action.tabs_open" (action_res (validate_action (Json.Object [("type", (Json.String "tabs.open")); ("url", (Json.String "https://x/")); ("focus", (Json.Bool false))])));
  line "action.preview" (action_res (validate_action (Json.Object [("type", (Json.String "preview")); ("path", (Json.String "r.html"))])));
  line "action.navigate_path" (action_res (validate_action (Json.Object [("type", (Json.String "navigate.path")); ("tabID", (Json.String tab_id)); ("path", (Json.String "r.html"))])));
  line "action.unknown" (action_res (validate_action (Json.Object [("type", (Json.String "nope"))])));
  line "action.missing_type" (action_res (validate_action (Json.Object [])));
  line "action.type_non_string" (action_res (validate_action (Json.Object [("type", (Json.Number "1"))])));
  line "action.unknown_param" (action_res (validate_action (Json.Object [("type", (Json.String "tabs.focus")); ("tabID", (Json.String tab_id)); ("zzz", (Json.Number "1"))])));
  line "action.tabs_list_param" (action_res (validate_action (Json.Object [("type", (Json.String "tabs.list")); ("x", (Json.Number "1"))])));
  line "action.bad_tab_id" (action_res (validate_action (Json.Object [("type", (Json.String "tabs.focus")); ("tabID", (Json.String "tab_nope"))])));
  line "action.missing_field" (action_res (validate_action (Json.Object [("type", (Json.String "tabs.focus"))])));
  line "action.non_object" (action_res (validate_action (Json.String "x")));
  line "action.click_full" (action_res (validate_action (Json.Object [("type", (Json.String "click")); ("tabID", (Json.String tab_id)); ("ref", (Json.String "@e3")); ("button", (Json.String "right")); ("count", (Json.Number "2")); ("modifiers", (Json.Array [(Json.String "Alt"); (Json.String "Shift")]))])));
  line "action.wait_condition" (action_res (validate_action (Json.Object [("type", (Json.String "wait")); ("tabID", (Json.String tab_id)); ("condition", (Json.String "text")); ("text", (Json.String "Saved")); ("timeoutMs", (Json.Number "5000"))])));
  line "action.wait_bad_condition" (action_res (validate_action (Json.Object [("type", (Json.String "wait")); ("tabID", (Json.String tab_id)); ("condition", (Json.String "element"))])))

let group_tool_input () =
  line "tool.find_query" (tool_res (validate_tool_input "find" (Json.Object [("tabID", (Json.String tab_id)); ("query", (Json.String "hello"))])));
  line "tool.wait_aliases" (tool_res (validate_tool_input "wait" (Json.Object [("tabID", (Json.String tab_id)); ("delayMs", (Json.Number "1.5")); ("timeout", (Json.Number "100"))])));
  line "tool.unknown_op" (tool_res (validate_tool_input "nope" (Json.Object [])));
  line "tool.unknown_param" (tool_res (validate_tool_input "tabs.focus" (Json.Object [("tabID", (Json.String tab_id)); ("zzz", (Json.Number "1"))])));
  line "tool.type_param" (tool_res (validate_tool_input "tabs.list" (Json.Object [("type", (Json.String "tabs.list"))])));
  line "tool.invalid_value" (tool_res (validate_tool_input "tabs.focus" (Json.Object [("tabID", (Json.String "tab_nope"))])));
  line "tool.non_object" (tool_res (validate_tool_input "tabs.list" (Json.Array [])));
  line "tool.tabs_list_empty" (tool_res (validate_tool_input "tabs.list" (Json.Object [])));
  line "tool.tabs_open_path" (tool_res (validate_tool_input "tabs.open" (Json.Object [("path", (Json.String "r.html"))])));
  line "tool.evaluate_alias" (tool_res (validate_tool_input "evaluate" (Json.Object [("tabID", (Json.String tab_id)); ("expression", (Json.String "1+1"))])));
  line "tool.files_get_alias" (tool_res (validate_tool_input "files.get" (Json.Object [("tabID", (Json.String tab_id)); ("id", (Json.String file_id))])));
  line "tool.network_get_alias" (tool_res (validate_tool_input "network.get" (Json.Object [("tabID", (Json.String tab_id)); ("requestID", (Json.String "r1")); ("includeBody", (Json.Bool true))])))

let group_command () =
  line "command.minimal" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "tabs.list"))])); ("files", (Json.Array []))])));
  line "command.full" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "tabs.focus")); ("tabID", (Json.String tab_id))])); ("generation", (Json.Number "2")); ("files", (Json.Array [good_file])); ("inspect", (Json.Bool true)); ("target", (Json.Object [("resources", (Json.Array [(Json.String "r")])); ("key", (Json.String "k"))]))])));
  line "command.action_unknown" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "nope"))])); ("files", (Json.Array []))])));
  line "command.missing_action" (command_res (command_of_json (Json.Object [("files", (Json.Array []))])));
  line "command.generation_negative" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "tabs.list"))])); ("generation", (Json.Number "-1")); ("files", (Json.Array []))])));
  line "command.files_missing" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "tabs.list"))]))])));
  line "command.inspect_type" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "tabs.list"))])); ("files", (Json.Array [])); ("inspect", (Json.String "yes"))])));
  line "command.target_invalid" (command_res (command_of_json (Json.Object [("action", (Json.Object [("type", (Json.String "tabs.list"))])); ("files", (Json.Array [])); ("target", (Json.Object []))])));
  line "command.non_object" (command_res (command_of_json (Json.Number "1")))

let group_helpers () =
  line "helper.field_of" ((match field_of "a" (Json.Object [("a", (Json.Number "1")); ("a", (Json.Number "2"))]) with Some v -> je_s v | None -> "-") ^ "/" ^ (match field_of "a" (Json.Array []) with Some _ -> "some" | None -> "none"));
  line "helper.require" (json_res (require "a" (Json.Object [("a", (Json.Number "1"))])) ^ "/" ^ json_res (require "b" (Json.Object [])));
  line "helper.as_object" (json_res (as_object "thing" (Json.Object [])) ^ "/" ^ json_res (as_object "thing" (Json.Array [])));
  line "helper.check_length" (res_str (check_length "value" 3 "abc") ^ "/" ^ res_str (check_length "value" 3 "abcd"));
  line "helper.string_field" (res_str (string_field ~max:3 "name" (Json.Object [("name", (Json.String "abcd"))])) ^ "/" ^ res_str (string_field "name" (Json.Object [("name", (Json.Number "1"))])));
  line "helper.optional_string_field" (opt_str_s (optional_string_field ~max:3 "name" (Json.Object [])) ^ "/" ^ opt_str_s (optional_string_field ~max:3 "name" (Json.Object [("name", (Json.String "ab"))])) ^ "/" ^ opt_str_s (optional_string_field "name" (Json.Object [("name", Json.Null)])));
  line "helper.bool_fields" (res_bool (bool_field "flag" (Json.Object [("flag", (Json.Bool true))])) ^ "/" ^ opt_bool_s (optional_bool_field "flag" (Json.Object [])) ^ "/" ^ opt_bool_s (optional_bool_field "flag" (Json.Object [("flag", (Json.String "x"))])));
  line "helper.count_fields" (res_int (count_field "n" (Json.Object [("n", (Json.Number "3.0"))])) ^ "/" ^ opt_int_s (optional_count_field "n" (Json.Object [])) ^ "/" ^ opt_int_s (optional_count_field "n" (Json.Object [("n", (Json.Number "-1"))])));
  line "helper.id_fields" (res_str (tab_id_field "tabID" (Json.Object [("tabID", (Json.String tab_id))])) ^ "/" ^ res_str (file_id_field "fileID" (Json.Object [("fileID", (Json.String "file_nope"))])));
  line "helper.schema_props_required" (props_s tab_schema ^ "/" ^ required_s tab_schema ^ "/" ^ props_s json_schema ^ "/" ^ required_s (str ()));
  line "helper.strict_check" (res_unit (strict_check "click" [ "tabID"; "ref" ] (Json.Object [("tabID", (Json.String tab_id))])) ^ "/" ^ res_unit (strict_check "click" [ "tabID"; "ref" ] (Json.Object [("zzz", (Json.Number "1"))])) ^ "/" ^ res_unit (strict_check "tabs.list" [] (Json.Object [("x", (Json.Number "1"))])) ^ "/" ^ res_unit (strict_check "click" [ "tabID" ] (Json.Array [])));
  line "helper.all_chars" (b (all_chars (fun c -> c >= '0' && c <= '9') "123") ^ b (all_chars (fun c -> c >= '0' && c <= '9') "12a") ^ b (all_chars (fun _ -> false) ""))

let group_operations () =
  List.iter
    (fun op ->
      line ("op." ^ op.name)
        (op.description ^ "|" ^ schema_s op.input_schema ^ "|"
        ^ schema_s op.tool_input_schema ^ "|" ^ schema_s op.output_schema))
    operations

let group_rpc_methods () =
  List.iter
    (fun m ->
      line ("rpc." ^ m.method_name)
        (schema_s m.method_input_schema ^ "|" ^ schema_s m.method_output_schema))
    rpc_methods

let () =
  group_pre ();
  group_constants ();
  group_url_protocol ();
  group_loopback ();
  group_matches_url ();
  group_ids ();
  group_base64 ();
  group_schema_ctors ();
  group_shared_0 ();
  group_shared_1 ();
  group_shared_2 ();
  group_shared_3 ();
  group_shared_4 ();
  group_shared_5 ();
  group_shared_fields ();
  group_codec_tab ();
  group_codec_tab2 ();
  group_codec_file ();
  group_codec_target_result ();
  group_codec_shown_tunnel ();
  group_validate1 ();
  group_validate2 ();
  group_validate3 ();
  group_validate4 ();
  group_action ();
  group_tool_input ();
  group_command ();
  group_helpers ();
  group_operations ();
  group_rpc_methods ()

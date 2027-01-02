#!/usr/bin/env python3
"""Generate slice30 openapi differential inc pair from shared tables."""
import os
HERE = os.path.dirname(os.path.abspath(__file__))

def ocaml_str(s):
    return '{|' + s + '|}'

def rattle_bytes(s):
    out = s.replace('\\', '\\\\').replace('"', '\\"')
    return 'b"' + out + '"'

# JSON-text cases (parsed both sides; parser dedup applies equally)
ISDESC = [
    '{"description":"x"}', '{"description":""}', '{"description":1}',
    '{"description":"x","a":1}', '{"a":1,"description":"x"}', '{}',
    '"description"', '[{"description":"x"}]', '{"description":null}',
    '{"description":true}', '{"Description":"x"}',
]
LIFT = [
    '{"name":"p","schema":{"type":"string","description":"D"}}',
    '{"name":"p","description":"keep","schema":{"description":"D"}}',
    '{"name":"p","description":null,"schema":{"description":"D"}}',
    '{"name":"p","description":0,"schema":{"description":"D"}}',
    '{"name":"p"}', '{"name":"p","schema":"str"}', '{"name":"p","schema":null}',
    '{"name":"p","schema":{"type":"string"}}',
    '{"name":"p","schema":{"description":42}}',
    '{"name":"p","schema":{"description":""}}',
    '{"schema":{"allOf":[{"description":"A"},{"type":"string"}],"description":"S"}}',
    '{"schema":{"allOf":[{"type":"string"},{"description":"A"},{"description":"B"}]}}',
    '{"schema":{"allOf":[{"description":"A"}]}}',
    '{"schema":{"allOf":[{"description":"A"},{"type":"string"}]}}',
    '{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"}]}}',
    '{"schema":{"type":"object","allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}',
    '{"schema":{"allOf":[{"description":"A"},{"type":"string"},{"type":"number"}]}}',
    '{"schema":{"allOf":"nope","description":"S"}}',
    '{"schema":{"allOf":[{"description":1},{"type":"string"}],"description":"S"}}',
    '{"schema":{"allOf":[{"description":"A","x":1}],"description":"S"}}',
    '{"schema":{"allOf":[],"description":"S"}}',
    '{"schema":{"allOf":[{"description":"A"},"str"]}}',
    '{"schema":{"allOf":[{"description":"A"},null]}}',
    '{"schema":{"allOf":[{"description":"A"},[{"description":"inner"}]]}}',
    '"param"', '42', 'null', '[{"schema":{"description":"D"}}]',
    '{"z":1,"schema":{"description":"D"},"a":2}',
    '{"schema":{"description":42,"allOf":[{"description":"A"}]}}',
    '{"schema":{"allOf":[{"description":"A"},{"description":"B"},{"type":"string"}]}}',
    '{"schema":[]}',
    '{"description":"x","schema":{"allOf":[{"description":"A"}]}}',
]
LIFTS = [
    '{"paths":{"/a":{"get":{"parameters":[{"schema":{"description":"D"}}],"x":1},"post":{"parameters":[]}}}}',
    '{"paths":{"/a":{"get":{"parameters":"no"}}}}',
    '{"paths":{"/a":{"get":{}}}}', '{"paths":{"/a":"item"}}',
    '{"paths":{"/a":{"get":"op"}}}', '{"paths":"no"}', '{"other":1}',
    '"doc"', '{"paths":{}}',
    '{"z":0,"paths":{"/a":{"get":{"parameters":[{"name":"p","schema":{"allOf":[{"description":"A"},{"$ref":"#/components/schemas/Foo"}]}}]}}},"a":1}',
    '{"paths":{"/a":{"get":{"parameters":[1,"x",null]}}}}',
]
REF = [
    '"#/components/schemas/Foo"', '"#/components/schemas/"',
    '"#/components/schemas"', '"#/components/schemas/Foo/Bar"',
    '"x#/components/schemas/Foo"', '"#/Components/schemas/Foo"',
    '42', 'null', '""', '"#/components/schemas/Foo "',
]
REN = [
    '{"$ref":"#/components/schemas/Foo"}',
    '{"$ref":"#/components/schemas/Other","x":{"$ref":"#/components/schemas/Foo"}}',
    '[{"$ref":"#/components/schemas/Foo"},"#/components/schemas/Foo"]',
    '{"$ref":42}', '{"$ref":"#/other/Foo"}',
    '{" $ref":"#/components/schemas/Foo","$ref ":"#/components/schemas/Foo"}',
    '{"a":"#/components/schemas/Foo"}', '"str"', '42',
    '{"$ref":"#/components/schemas/"}',
]
CAN = [
    '{"b":1,"a":2,"A":3,"a0":4}',
    '{"b":{"d":1,"c":2},"a":[{"y":1,"x":2}]}',
    '{"$ref":"#/components/schemas/Foo"}', '[]', '{}',
    '{"":1,"a":2}', '{"z":1,"\\u00e9":2,"a":3}',
    '[{"b":1,"a":2},3,"x",null,true]',
]
SCHEMAS = [
    '{"components":{"schemas":{"Foo":{"type":"string"}},"other":1},"paths":{}}',
    '{"components":{"other":1}}', '{"components":"no"}',
    '{"components":{"schemas":"no"}}', '{}', '"doc"',
    '{"components":{"schemas":{}}}',
    '{"components":{"schemas":{"B":{},"A":{}}}}',
]
COLLAPSE = [
    '{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"}}},"paths":{"/a":{"get":{"responses":{"200":{"content":{"x":{"schema":{"$ref":"#/components/schemas/Foo_1"}}}}}}}}}',
    '{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"}}}}',
    '{"components":{"schemas":{"Foo_1":{"type":"string"}}}}',
    '{"components":{"schemas":{"Foo":{"type":"string"},"Foo_":{"type":"string"}}}}',
    '{"components":{"schemas":{"Foo":{"type":"string"},"Foo_0":{"type":"string"},"Foo_01":{"type":"string"}}}}',
    '{"components":{"schemas":{"Foo":{"b":1,"a":2},"Foo_1":{"a":2,"b":1}}}}',
    '{"components":{"schemas":{"Foo":{"v":1},"Foo_1":{"v":1.0}}}}',
    '{"components":{"schemas":{"Foo":{"$ref":"#/components/schemas/Foo_1"},"Foo_1":{"$ref":"#/components/schemas/Foo"}}}}',
    '{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"string"},"Foo_1_2":{"type":"string"}}}}',
    '{"components":{"schemas":{"Foo":{"type":"string"},"Foo_1":{"type":"number"},"Foo_1_2":{"type":"number"}}}}',
    '{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"number"}}}}',
    '{"components":{"schemas":{"A":{"$ref":"#/components/schemas/B"},"A_1":{"$ref":"#/components/schemas/B_1"},"B":{"type":"string"},"B_1":{"type":"string"}}}}',
    '{}', '{"components":{"schemas":"no"}}',
    '{"components":{"schemas":{"Foo":{"type":"string"}}},"x":{"$ref":"#/components/schemas/Foo_9"}}',
    '{"components":{"schemas":{"Foo_2":{"type":"string"},"Foo":{"type":"string"}}}}',
    '{"components":{"schemas":{"A_1":{"type":"string"},"A":{"type":"string"},"B_1":{"type":"number"},"B":{"type":"string"}}}}',
]
STAB = [
    '{"components":{"schemas":{"Foo":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"number"}}},"x":{"$ref":"#/components/schemas/Union_1"}}',
    '{"components":{"schemas":{"Union_1":{"type":"string"}}}}',
    '{"components":{"schemas":{"Objects_":{},"Objects_3":{"type":"string"},"Arrays_":{},"Arrays_2":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union":{"type":"string"},"Union_1x":{"type":"string"}}}}',
    '{"components":{"schemas":{"FooEncoded":{"type":"string"},"FooEncoded_2":{"type":"number"}}}}',
    '{"components":{"schemas":{"FooEncoded_2":{"type":"number"}}}}',
    '{"components":{"schemas":{"FooEncoded":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"type":"string"},"Union_2":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_1"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Union_2"},"Union_2":{"type":"string"},"Union_3":{"$ref":{"type":"string"}}}}}',
    '{"components":{"schemas":{"Zed":{},"Alpha":{},"Foo":{"type":"string"},"Foo_1":{"type":"string"}}}}',
    '{"components":{"schemas":"no"}}', '{}',
    '{"paths":{"/a":{"get":{"x":{"$ref":"#/components/schemas/Union_1"}}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_12":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"BarEncoded_1":{"type":"string"},"BarEncoded":{"type":"number"}}}}',
    '{"components":{"schemas":{"FooEncoded_1":{"type":"string"},"FooEncoded_2":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Foo"},"Foo":{"type":"string"}}}}',
    '{"components":{"schemas":{"Union_":{},"Union_1":{"$ref":"#/components/schemas/Missing"}}}}',
    '{"components":{"schemas":{"Arrays_":{},"Arrays_10":{"items":{"$ref":"#/components/schemas/Arrays_11"}},"Arrays_11":{"type":"string"}}}}',
]
STRIP = [
    "", "123", "a123", "a1b2", "a_1", "Union_", "Union_12", "0", "a_", "a",
    "_1", "_", "a_1_2", "a__1", "a_1b", "a1", "_123", "a_0",
    "FooEncoded_2", "FooEncoded_", "Encoded_2", "Encoded", "xEncoded_2x",
    "Encoded_2_3", "encoded_2", "FooEncoded2", "FooEncoded__2",
    "_Encoded_1", "a_b_", "a_1_", "__", "FooEncoded_0", "EncodedEncoded_9",
]
B64 = [
    "", "QQ==", "QUE=", "QUFB", "QQ", "QQ=", "QQ==QQ==", "Q===", "=QQ=",
    "QQ=Q", "QUFB====", "Q Q=", "-_==", "QR==", "Q/==", "qq==",
    "QUJDRA==", "QUJDREVG", "////", "++++", "0000", "zzzz", "QQ==QQ",
    "====", "A===", "AB=C", "ABC=", "AB==CD==", "QUJDRA", "QUJDREY=",
]
SW = [("", ""), ("", "x"), ("ab", "abc"), ("abc", "ab"), ("AB", "abc"), ("a", "a")]

def emit_list(lines_o, lines_r, label, cases, call_o, call_r):
    lines_o.append(f'  List.iteri (fun i s -> {call_o})')
    lines_o.append('    [ ' + '; '.join(ocaml_str(c) for c in cases) + ' ];')
    lines_r.append(f'    let s30_cases: Vec<&[u8]> = vec![' +
                   ', '.join(rattle_bytes(c) for c in cases) + '];')
    lines_r.append(f'    for (i, s) in s30_cases.iter().enumerate() {{ {call_r} }}')

o = []
o.append('''(* Slice 30 differential driver (oracle side): openapi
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

let s30_p l s = Printf.printf "%s %s\\n" l (s30_hex s)
let s30_pj l j = s30_p l (Json.to_string j)
let s30_pb l b = Printf.printf "%s %b\\n" l b
let s30_po l = function None -> s30_p l "<none>" | Some s -> s30_p l s
let s30_j s = Json.parse_exn s
let s30_try_pj l f = try s30_pj l (f ()) with Failure m -> s30_p l ("FAIL:" ^ m)
let s30_try_p l f = try s30_p l (f ()) with Failure m -> s30_p l ("FAIL:" ^ m)

let s30_gz_hello =
  "\\x1f\\x8b\\x08\\x00\\x00\\x00\\x00\\x00\\x02\\x03\\xcb\\x48\\xcd\\xc9\\xc9\\x57\\x48\\xaf\\xca\\x2c\\xe0\\x02\\x00\\x39\\x7c\\x63\\x56\\x0b\\x00\\x00\\x00"

let s30_gz_empty =
  "\\x1f\\x8b\\x08\\x00\\x00\\x00\\x00\\x00\\x02\\x03\\x03\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00"

let slice30_openapi_run () =
  s30_p "prefix" O.prefix;
  s30_pj "rm1" (Json.Object (O.remove_field "a"
    (match s30_j {|{"a":1,"b":2}|} with Json.Object f -> f | _ -> [])));
  s30_pj "rm2" (Json.Object (O.remove_field "x"
    (match s30_j {|{"a":1}|} with Json.Object f -> f | _ -> [])));
  s30_pj "rm3" (Json.Object (O.remove_field "" []));
  s30_pj "rm-dup" (Json.Object (O.remove_field "a"
    [ ("a", Json.Number "1"); ("b", Json.Number "2"); ("a", Json.Number "3") ]));''')

r = []
r.append('''// Slice 30 differential driver (Rattle side): openapi.
// Scenario-for-scenario mirror of
// slice30_openapi_oracle.inc. Expects the driver root to
// declare pub mod json; pub mod openapi; pub mod sha256;
// pub mod web_shell_snapshot; pub mod which_util;
// pub mod filename_util; — helpers are s30_-prefixed.
// Host fakes: is_executable/sys_getenv make which find
// /fakebin/gzip; run_gzip mirrors the oracle's real
// gzip -dc on the exact vectors below (probe-pinned:
// valid members concatenate, garbage/truncated/trailing
// are None) and returns the fake document pattern (1234
// bytes) for the injected snapshot gzip (75 bytes) and
// "WEB" x3384 (10152 bytes) for the real web-shell
// snapshot gzip (2586 bytes), matching the oracle stubs.
// Second document/web calls pass a failing run_gzip, so
// Some proves the caller-held cache.
use crate::json::Json;

fn s30_hex(s: &[u8]) -> String {
    let mut out = String::new();
    for b in s {
        out.push_str(&format!("{:02x}", b));
    }
    out
}
fn s30_p(label: &str, s: &[u8]) {
    println!("{} {}", label, s30_hex(s));
}
fn s30_pj(label: &str, j: &Json) {
    s30_p(label, &json::to_string(j));
}
fn s30_pb(label: &str, b: bool) {
    println!("{} {}", label, b);
}
fn s30_po(label: &str, v: &Option<Vec<u8>>) {
    match v {
        None => s30_p(label, b"<none>"),
        Some(s) => s30_p(label, s),
    }
}
fn s30_j(s: &[u8]) -> Json {
    json::parse_exn(s)
}
fn s30_try_pj(label: &str, v: &Result<Json, Vec<u8>>) {
    match v {
        Ok(j) => s30_pj(label, j),
        Err(m) => {
            let mut msg = b"FAIL:".to_vec();
            msg.extend_from_slice(m);
            s30_p(label, &msg);
        }
    }
}
fn s30_try_p(label: &str, v: &Result<Vec<u8>, Vec<u8>>) {
    match v {
        Ok(s) => s30_p(label, s),
        Err(m) => {
            let mut msg = b"FAIL:".to_vec();
            msg.extend_from_slice(m);
            s30_p(label, &msg);
        }
    }
}

fn slice30_openapi_run() {
    s30_p("prefix", &openapi::prefix());
    s30_pj("rm1", &Json::Object(openapi::remove_field(b"a",
        &match s30_j(b"{\\"a\\":1,\\"b\\":2}") { Json::Object(f) => f, _ => vec![] })));
    s30_pj("rm2", &Json::Object(openapi::remove_field(b"x",
        &match s30_j(b"{\\"a\\":1}") { Json::Object(f) => f, _ => vec![] })));
    s30_pj("rm3", &Json::Object(openapi::remove_field(b"", &vec![])));
    s30_pj("rm-dup", &Json::Object(openapi::remove_field(b"a",
        &vec![(b"a".to_vec(), Json::Number(b"1".to_vec())),
              (b"b".to_vec(), Json::Number(b"2".to_vec())),
              (b"a".to_vec(), Json::Number(b"3".to_vec()))])));''')

emit_list(o, r, 'isdesc', ISDESC,
    's30_pb (Printf.sprintf "isdesc%d" i) (O.is_description (s30_j s));\n     s30_po (Printf.sprintf "desc%d" i) (O.description_of (s30_j s))',
    's30_pb(&format!("isdesc{}", i), openapi::is_description(&s30_j(s))); s30_po(&format!("desc{}", i), &openapi::description_of(&s30_j(s)));')
o.append('''  let s30_dup_desc =
    Json.Object [ ("description", Json.String "a"); ("description", Json.String "b") ] in
  s30_pb "isdesc-dup" (O.is_description s30_dup_desc);
  s30_po "desc-dup" (O.description_of s30_dup_desc);''')
r.append('''    let s30_dup_desc = Json::Object(vec![
        (b"description".to_vec(), Json::String(b"a".to_vec())),
        (b"description".to_vec(), Json::String(b"b".to_vec()))]);
    s30_pb("isdesc-dup", openapi::is_description(&s30_dup_desc));
    s30_po("desc-dup", &openapi::description_of(&s30_dup_desc));''')

emit_list(o, r, 'lift', LIFT,
    's30_pj (Printf.sprintf "lift%d" i) (O.lift_parameter (s30_j s))',
    's30_pj(&format!("lift{}", i), &openapi::lift_parameter(&s30_j(s)));')
o.append('''  s30_pj "lift-dup-schema" (O.lift_parameter (Json.Object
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
          ("allOf", Json.Array [ Json.Object [ ("description", Json.String "A2") ] ]) ]) ]));''')
r.append('''    s30_pj("lift-dup-schema", &openapi::lift_parameter(&Json::Object(vec![
        (b"schema".to_vec(), Json::Object(vec![(b"description".to_vec(), Json::String(b"D".to_vec())), (b"type".to_vec(), Json::String(b"s".to_vec()))])),
        (b"schema".to_vec(), Json::Object(vec![(b"description".to_vec(), Json::String(b"E".to_vec()))]))])));
    s30_pj("lift-dup-schema2", &openapi::lift_parameter(&Json::Object(vec![
        (b"schema".to_vec(), Json::String(b"first".to_vec())),
        (b"schema".to_vec(), Json::Object(vec![(b"description".to_vec(), Json::String(b"E".to_vec()))]))])));
    s30_pj("lift-dup-in-schema", &openapi::lift_parameter(&Json::Object(vec![
        (b"schema".to_vec(), Json::Object(vec![
            (b"description".to_vec(), Json::String(b"first".to_vec())),
            (b"description".to_vec(), Json::String(b"second".to_vec())),
            (b"allOf".to_vec(), Json::Array(vec![Json::Object(vec![(b"description".to_vec(), Json::String(b"A1".to_vec()))])])),
            (b"allOf".to_vec(), Json::Array(vec![Json::Object(vec![(b"description".to_vec(), Json::String(b"A2".to_vec()))])]))]))])));''')

emit_list(o, r, 'lifts', LIFTS,
    's30_pj (Printf.sprintf "lifts%d" i) (O.lift_parameter_descriptions (s30_j s))',
    's30_pj(&format!("lifts{}", i), &openapi::lift_parameter_descriptions(&s30_j(s)));')
o.append('''  s30_pj "lifts-dup-paths" (O.lift_parameter_descriptions (Json.Object
    [ ("paths", Json.Object [ ("/a", Json.Object [ ("get", Json.Object
          [ ("parameters", Json.Array [ Json.Object
              [ ("schema", Json.Object [ ("description", Json.String "D") ]) ] ]) ]) ]) ]);
      ("paths", Json.Object []) ]));''')
r.append('''    s30_pj("lifts-dup-paths", &openapi::lift_parameter_descriptions(&Json::Object(vec![
        (b"paths".to_vec(), Json::Object(vec![(b"/a".to_vec(), Json::Object(vec![(b"get".to_vec(), Json::Object(vec![
            (b"parameters".to_vec(), Json::Array(vec![Json::Object(vec![
                (b"schema".to_vec(), Json::Object(vec![(b"description".to_vec(), Json::String(b"D".to_vec()))]))])]))]))]))])),
        (b"paths".to_vec(), Json::Object(vec![]))])));''')

# starts_with pairs
o.append('  List.iteri (fun i (a, b) -> s30_pb (Printf.sprintf "sw%d" i) (O.starts_with a b))')
o.append('    [ ' + '; '.join(f'({ocaml_str(a)}, {ocaml_str(b)})' for a, b in SW) + ' ];')
r.append('    let s30_sw: Vec<(&[u8], &[u8])> = vec![' +
         ', '.join(f'({rattle_bytes(a)}, {rattle_bytes(b)})' for a, b in SW) + '];')
r.append('    for (i, (a, b)) in s30_sw.iter().enumerate() { s30_pb(&format!("sw{}", i), openapi::starts_with(a, b)); }')

emit_list(o, r, 'ref', REF,
    's30_po (Printf.sprintf "ref%d" i) (O.ref_name (s30_j s))',
    's30_po(&format!("ref{}", i), &openapi::ref_name(&s30_j(s)));')
emit_list(o, r, 'ren', REN,
    's30_pj (Printf.sprintf "ren%d" i) (O.rename_refs (fun n -> if n = "Foo" then "Bar" else n ^ "!") (s30_j s))',
    's30_pj(&format!("ren{}", i), &openapi::rename_refs(&mut |n: &[u8]| if n == b"Foo" { b"Bar".to_vec() } else { let mut v = n.to_vec(); v.push(b\'!\'); v }, &s30_j(s)));')
o.append('''  s30_pj "ren-dup" (O.rename_refs (fun n -> if n = "Foo" then "Bar" else n ^ "!")
    (Json.Object [ ("$ref", Json.String "#/components/schemas/Foo");
                   ("$ref", Json.String "#/components/schemas/Other") ]));
  s30_pj "ren-empty" (O.rename_refs (fun _ -> "") (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));
  s30_pj "ren-id" (O.rename_refs (fun n -> n) (s30_j {|{"$ref":"#/components/schemas/Foo"}|}));''')
r.append('''    s30_pj("ren-dup", &openapi::rename_refs(&mut |n: &[u8]| if n == b"Foo" { b"Bar".to_vec() } else { let mut v = n.to_vec(); v.push(b'!'); v },
        &Json::Object(vec![(b"$ref".to_vec(), Json::String(b"#/components/schemas/Foo".to_vec())),
                           (b"$ref".to_vec(), Json::String(b"#/components/schemas/Other".to_vec()))])));
    s30_pj("ren-empty", &openapi::rename_refs(&mut |_: &[u8]| Vec::new(), &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));
    s30_pj("ren-id", &openapi::rename_refs(&mut |n: &[u8]| n.to_vec(), &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));''')

emit_list(o, r, 'can', CAN,
    's30_try_pj (Printf.sprintf "can%d" i) (fun () -> O.canonical [] [] (s30_j s))',
    's30_try_pj(&format!("can{}", i), &openapi::canonical(&vec![], &[], &s30_j(s)));')
o.append('''  s30_pj "can-dup" (O.canonical [] [] (Json.Object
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
  s30_try_p "shape1" (fun () -> O.shape (s30_j {|{"b":1,"a":"x\\ny"}|}));
  s30_try_p "shape-inline" (fun () -> O.shape ~inline:s30_inline (s30_j {|{"$ref":"#/components/schemas/Bar"}|}));
  s30_try_p "shape-num" (fun () -> O.shape (s30_j {|{"v":1.0}|}));''')
r.append('''    s30_pj("can-dup", &openapi::canonical(&vec![], &[], &Json::Object(vec![
        (b"b".to_vec(), Json::Number(b"1".to_vec())), (b"a".to_vec(), Json::Number(b"2".to_vec())),
        (b"b".to_vec(), Json::Number(b"3".to_vec())), (b"a".to_vec(), Json::Number(b"4".to_vec()))])).unwrap());
    let s30_inline: openapi::Fields = vec![
        (b"Foo".to_vec(), s30_j(b"{\\"type\\":\\"string\\"}")),
        (b"Bar".to_vec(), s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\",\\"x\\":1}"))];
    s30_try_pj("can-inline1", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));
    s30_try_pj("can-inline2", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Bar\\"}")));
    s30_try_pj("can-inline-sibling", &openapi::canonical(&s30_inline, &[],
        &s30_j(b"{\\"a\\":{\\"$ref\\":\\"#/components/schemas/Foo\\"},\\"b\\":{\\"$ref\\":\\"#/components/schemas/Foo\\"}}")));
    s30_try_pj("can-inline-otherkey", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\\"x\\":\\"#/components/schemas/Foo\\"}")));
    s30_try_pj("can-inline-missing", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Nope\\"}")));
    s30_try_pj("can-inline-self", &openapi::canonical(
        &vec![(b"Foo".to_vec(), s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}"))], &[],
        &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));
    s30_try_pj("can-inline-mutual", &openapi::canonical(
        &vec![(b"A".to_vec(), s30_j(b"{\\"$ref\\":\\"#/components/schemas/B\\"}")),
              (b"B".to_vec(), s30_j(b"{\\"$ref\\":\\"#/components/schemas/A\\"}"))], &[],
        &s30_j(b"{\\"$ref\\":\\"#/components/schemas/A\\"}")));
    s30_try_pj("can-inline-otherkey-rec", &openapi::canonical(
        &vec![(b"Foo".to_vec(), s30_j(b"{\\"x\\":{\\"$ref\\":\\"#/components/schemas/Foo\\"}}"))], &[],
        &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));
    s30_try_pj("can-inline-dup", &openapi::canonical(
        &vec![(b"Foo".to_vec(), s30_j(b"{\\"v\\":1}")), (b"Foo".to_vec(), s30_j(b"{\\"v\\":2}"))], &[],
        &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));
    s30_try_pj("can-seen", &openapi::canonical(&s30_inline, &[b"Foo".to_vec()],
        &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Foo\\"}")));
    s30_try_p("shape1", &openapi::shape(&vec![], &s30_j(b"{\\"b\\":1,\\"a\\":\\"x\\\\ny\\"}")));
    s30_try_p("shape-inline", &openapi::shape(&s30_inline, &s30_j(b"{\\"$ref\\":\\"#/components/schemas/Bar\\"}")));
    s30_try_p("shape-num", &openapi::shape(&vec![], &s30_j(b"{\\"v\\":1.0}")));''')

o.append('  List.iteri (fun i s ->')
o.append('    s30_p (Printf.sprintf "ssd%d" i) (O.strip_suffix_digits s);')
o.append('    s30_p (Printf.sprintf "sud%d" i) (O.strip_underscore_digits s);')
o.append('    s30_po (Printf.sprintf "enc%d" i) (O.encoded_base s))')
o.append('    [ ' + '; '.join(ocaml_str(c) for c in STRIP) + ' ];')
r.append('    let s30_cases: Vec<&[u8]> = vec![' + ', '.join(rattle_bytes(c) for c in STRIP) + '];')
r.append('''    for (i, s) in s30_cases.iter().enumerate() {
        s30_p(&format!("ssd{}", i), &openapi::strip_suffix_digits(s));
        s30_p(&format!("sud{}", i), &openapi::strip_underscore_digits(s));
        s30_po(&format!("enc{}", i), &openapi::encoded_base(s));
    }''')

emit_list(o, r, 'schemas', SCHEMAS,
    's30_pj (Printf.sprintf "schemas%d" i) (Json.Object (O.schemas_of (s30_j s)));\n     s30_pj (Printf.sprintf "with%d" i) (O.with_schemas (s30_j s) [ ("New", s30_j {|{"type":"string"}|}) ])',
    's30_pj(&format!("schemas{}", i), &Json::Object(openapi::schemas_of(&s30_j(s)))); s30_pj(&format!("with{}", i), &openapi::with_schemas(&s30_j(s), &vec![(b"New".to_vec(), s30_j(b"{\\"type\\":\\"string\\"}"))]));')
o.append('''  let s30_dup_comp = Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object [ ("A", Json.Null) ]);
                                   ("schemas", Json.Object []) ]);
      ("components", Json.Object [ ("schemas", Json.Object [ ("B", Json.Null) ]) ]);
      ("components", Json.String "no") ] in
  s30_pj "schemas-dup" (Json.Object (O.schemas_of s30_dup_comp));
  s30_pj "with-dup" (O.with_schemas s30_dup_comp [ ("New", Json.Null) ]);''')
r.append('''    let s30_dup_comp = Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![
            (b"schemas".to_vec(), Json::Object(vec![(b"A".to_vec(), Json::Null)])),
            (b"schemas".to_vec(), Json::Object(vec![]))])),
        (b"components".to_vec(), Json::Object(vec![
            (b"schemas".to_vec(), Json::Object(vec![(b"B".to_vec(), Json::Null)]))])),
        (b"components".to_vec(), Json::String(b"no".to_vec()))]);
    s30_pj("schemas-dup", &Json::Object(openapi::schemas_of(&s30_dup_comp)));
    s30_pj("with-dup", &openapi::with_schemas(&s30_dup_comp, &vec![(b"New".to_vec(), Json::Null)]));''')

emit_list(o, r, 'collapse', COLLAPSE,
    's30_pj (Printf.sprintf "collapse%d" i) (O.collapse_copies (s30_j s))',
    's30_pj(&format!("collapse{}", i), &openapi::collapse_copies(&s30_j(s)));')
o.append('''  s30_pj "collapse-dup" (O.collapse_copies (Json.Object
    [ ("components", Json.Object [ ("schemas", Json.Object
        [ ("Foo", Json.Object [ ("type", Json.String "string") ]);
          ("Foo_1", Json.Object [ ("type", Json.String "string") ]);
          ("Foo_1", Json.Object [ ("type", Json.String "number") ]) ]) ]) ]));''')
r.append('''    s30_pj("collapse-dup", &openapi::collapse_copies(&Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![(b"schemas".to_vec(), Json::Object(vec![
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Foo_1".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Foo_1".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"number".to_vec()))]))]))]))])));''')

emit_list(o, r, 'stab', STAB,
    's30_try_pj (Printf.sprintf "stab%d" i) (fun () -> O.stabilize (s30_j s))',
    's30_try_pj(&format!("stab{}", i), &openapi::stabilize(&s30_j(s)));')
o.append('''  s30_try_pj "stab-dup-anon" (fun () -> O.stabilize (Json.Object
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
          ("Foo", Json.Object [ ("type", Json.String "string") ]) ]) ]) ]));''')
r.append('''    s30_try_pj("stab-dup-anon", &openapi::stabilize(&Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![(b"schemas".to_vec(), Json::Object(vec![
            (b"Union_".to_vec(), Json::Object(vec![])),
            (b"Union_1".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Union_1".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"number".to_vec()))]))]))]))])));
    s30_try_pj("stab-dup-plain", &openapi::stabilize(&Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![(b"schemas".to_vec(), Json::Object(vec![
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"number".to_vec()))]))]))]))])));
    s30_try_pj("stab-dup-plain-eq", &openapi::stabilize(&Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![(b"schemas".to_vec(), Json::Object(vec![
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))]))]))]))])));''')

emit_list(o, r, 'b64', B64,
    's30_po (Printf.sprintf "b64-%d" i) (O.base64_decode s)',
    's30_po(&format!("b64-{}", i), &openapi::base64_decode(s));')
o.append('''  s30_po "b64-nonutf8" (O.base64_decode "\\xff\\xff\\xff\\xff");
  s30_po "b64-newline" (O.base64_decode "QQ==\\n");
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
   | Some s -> Printf.printf "doc len=%d sum=%d first=%s last=%s\\n"
       (String.length s)
       (String.fold_left (fun a c -> a + Char.code c) 0 s)
       (s30_hex (String.sub s 0 20))
       (s30_hex (String.sub s (String.length s - 20) 20)));
  (match O.document_text () with
   | None -> s30_p "doc2" "<none>"
   | Some s -> Printf.printf "doc2 len=%d\\n" (String.length s));
  (match O.web_shell_text () with
   | None -> s30_p "web" "<none>"
   | Some s -> Printf.printf "web len=%d sum=%d first=%s last=%s\\n"
       (String.length s)
       (String.fold_left (fun a c -> a + Char.code c) 0 s)
       (s30_hex (String.sub s 0 12))
       (s30_hex (String.sub s (String.length s - 12) 12)));
  (match O.web_shell_text () with
   | None -> s30_p "web2" "<none>"
   | Some s -> Printf.printf "web2 len=%d\\n" (String.length s))''')

# fake snapshot b64 read from stub
import re
stub = open(os.path.join(HERE, 'openapi_snapshot.ml')).read()
fake_b64 = ''.join(re.findall(r'"([A-Za-z0-9+/=]+)"', stub))
assert len(fake_b64) == 100, fake_b64

r.append('''    s30_po("b64-nonutf8", &openapi::base64_decode(b"\\xff\\xff\\xff\\xff"));
    s30_po("b64-newline", &openapi::base64_decode(b"QQ==\\n"));
    // gunzip / document / web shell with host fakes (see header)
    let s30_gz_hello: &[u8] = b"\\x1f\\x8b\\x08\\x00\\x00\\x00\\x00\\x00\\x02\\x03\\xcb\\x48\\xcd\\xc9\\xc9\\x57\\x48\\xaf\\xca\\x2c\\xe0\\x02\\x00\\x39\\x7c\\x63\\x56\\x0b\\x00\\x00\\x00";
    let s30_gz_empty: &[u8] = b"\\x1f\\x8b\\x08\\x00\\x00\\x00\\x00\\x00\\x02\\x03\\x03\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00";
    let mut s30_is_exec = |p: &[u8]| p == b"/fakebin/gzip";
    let mut s30_getenv = |n: &[u8]| -> Option<Vec<u8>> {
        if n == b"PATH" { Some(b"/fakebin".to_vec()) } else { None }
    };
    let mut s30_run = |gzip: &[u8], text: &[u8]| -> Option<Vec<u8>> {
        if gzip != b"/fakebin/gzip" { return None; }
        if text == s30_gz_hello { return Some(b"hello gzip\\n".to_vec()); }
        if text == s30_gz_empty { return Some(Vec::new()); }
        let mut concat = s30_gz_hello.to_vec();
        concat.extend_from_slice(s30_gz_hello);
        if text == concat.as_slice() { return Some(b"hello gzip\\nhello gzip\\n".to_vec()); }
        let mut concat2 = s30_gz_empty.to_vec();
        concat2.extend_from_slice(s30_gz_hello);
        if text == concat2.as_slice() { return Some(b"hello gzip\\n".to_vec()); }
        if text.len() == 75 {
            // fake document snapshot gzip -> 1234-byte pattern
            let line: &[u8] = b"{\\"openapi\\":\\"3.1.0\\",\\"info\\":{\\"title\\":\\"fake\\"}}\\n";
            let mut out = Vec::new();
            while out.len() < 1234 { out.extend_from_slice(line); }
            out.truncate(1234);
            return Some(out);
        }
        if text.len() == 2586 {
            // real web-shell snapshot gzip -> "WEB" x3384
            let mut out = Vec::new();
            for _ in 0..3384 { out.extend_from_slice(b"WEB"); }
            return Some(out);
        }
        None
    };
    s30_po("gz-hello", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", s30_gz_hello));
    s30_po("gz-empty-member", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", s30_gz_empty));
    s30_po("gz-empty-input", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", b""));
    s30_po("gz-garbage", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", b"not gzip at all"));
    s30_po("gz-truncated", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", &s30_gz_hello[..20]));
    let mut s30_trailing = s30_gz_hello.to_vec();
    s30_trailing.extend_from_slice(b"junk");
    s30_po("gz-trailing", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", &s30_trailing));
    let mut s30_concat = s30_gz_hello.to_vec();
    s30_concat.extend_from_slice(s30_gz_hello);
    s30_po("gz-concat", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", &s30_concat));
    let mut s30_concat2 = s30_gz_empty.to_vec();
    s30_concat2.extend_from_slice(s30_gz_hello);
    s30_po("gz-concat-empty", &openapi::gunzip_text(&mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", &s30_concat2));
    let mut s30_cache = openapi::DocumentCache::new();
    let s30_fake_b64: &[u8] = b"FAKE_B64";
    match openapi::document_text(&mut s30_cache, &mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2", s30_fake_b64, 1234) {
        None => s30_p("doc", b"<none>"),
        Some(s) => println!("doc len={} sum={} first={} last={}", s.len(),
            s.iter().map(|b| *b as i64).sum::<i64>(),
            s30_hex(&s[..20]), s30_hex(&s[s.len() - 20..])),
    }
    let mut s30_run_fail = |_: &[u8], _: &[u8]| -> Option<Vec<u8>> { None };
    match openapi::document_text(&mut s30_cache, &mut s30_is_exec, &mut s30_getenv, &mut s30_run_fail, b"/fakebin2", s30_fake_b64, 1234) {
        None => s30_p("doc2", b"<none>"),
        Some(s) => println!("doc2 len={}", s.len()),
    }
    match openapi::web_shell_text(&mut s30_cache, &mut s30_is_exec, &mut s30_getenv, &mut s30_run, b"/fakebin2") {
        None => s30_p("web", b"<none>"),
        Some(s) => println!("web len={} sum={} first={} last={}", s.len(),
            s.iter().map(|b| *b as i64).sum::<i64>(),
            s30_hex(&s[..12]), s30_hex(&s[s.len() - 12..])),
    }
    match openapi::web_shell_text(&mut s30_cache, &mut s30_is_exec, &mut s30_getenv, &mut s30_run_fail, b"/fakebin2") {
        None => s30_p("web2", b"<none>"),
        Some(s) => println!("web2 len={}", s.len()),
    }
}'''.replace('FAKE_B64', fake_b64))

open(os.path.join(HERE, 'slice30_openapi_oracle.inc'), 'w').write('\n'.join(o) + '\n')
open(os.path.join(HERE, 'slice30_openapi_rattle.inc'), 'w').write('\n'.join(r) + '\n')
print('written', len(o), len(r))

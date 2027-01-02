// Slice 30 differential driver (Rattle side): openapi.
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
        &match s30_j(b"{\"a\":1,\"b\":2}") { Json::Object(f) => f, _ => vec![] })));
    s30_pj("rm2", &Json::Object(openapi::remove_field(b"x",
        &match s30_j(b"{\"a\":1}") { Json::Object(f) => f, _ => vec![] })));
    s30_pj("rm3", &Json::Object(openapi::remove_field(b"", &vec![])));
    s30_pj("rm-dup", &Json::Object(openapi::remove_field(b"a",
        &vec![(b"a".to_vec(), Json::Number(b"1".to_vec())),
              (b"b".to_vec(), Json::Number(b"2".to_vec())),
              (b"a".to_vec(), Json::Number(b"3".to_vec()))])));
    let s30_cases: Vec<&[u8]> = vec![b"{\"description\":\"x\"}", b"{\"description\":\"\"}", b"{\"description\":1}", b"{\"description\":\"x\",\"a\":1}", b"{\"a\":1,\"description\":\"x\"}", b"{}", b"\"description\"", b"[{\"description\":\"x\"}]", b"{\"description\":null}", b"{\"description\":true}", b"{\"Description\":\"x\"}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_pb(&format!("isdesc{}", i), openapi::is_description(&s30_j(s))); s30_po(&format!("desc{}", i), &openapi::description_of(&s30_j(s))); }
    let s30_dup_desc = Json::Object(vec![
        (b"description".to_vec(), Json::String(b"a".to_vec())),
        (b"description".to_vec(), Json::String(b"b".to_vec()))]);
    s30_pb("isdesc-dup", openapi::is_description(&s30_dup_desc));
    s30_po("desc-dup", &openapi::description_of(&s30_dup_desc));
    let s30_cases: Vec<&[u8]> = vec![b"{\"name\":\"p\",\"schema\":{\"type\":\"string\",\"description\":\"D\"}}", b"{\"name\":\"p\",\"description\":\"keep\",\"schema\":{\"description\":\"D\"}}", b"{\"name\":\"p\",\"description\":null,\"schema\":{\"description\":\"D\"}}", b"{\"name\":\"p\",\"description\":0,\"schema\":{\"description\":\"D\"}}", b"{\"name\":\"p\"}", b"{\"name\":\"p\",\"schema\":\"str\"}", b"{\"name\":\"p\",\"schema\":null}", b"{\"name\":\"p\",\"schema\":{\"type\":\"string\"}}", b"{\"name\":\"p\",\"schema\":{\"description\":42}}", b"{\"name\":\"p\",\"schema\":{\"description\":\"\"}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},{\"type\":\"string\"}],\"description\":\"S\"}}", b"{\"schema\":{\"allOf\":[{\"type\":\"string\"},{\"description\":\"A\"},{\"description\":\"B\"}]}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"}]}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},{\"type\":\"string\"}]}}", b"{\"schema\":{\"type\":\"object\",\"allOf\":[{\"description\":\"A\"},{\"type\":\"string\"}]}}", b"{\"schema\":{\"type\":\"object\",\"allOf\":[{\"description\":\"A\"},{\"type\":\"string\"},{\"type\":\"number\"}]}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},{\"type\":\"string\"},{\"type\":\"number\"}]}}", b"{\"schema\":{\"allOf\":\"nope\",\"description\":\"S\"}}", b"{\"schema\":{\"allOf\":[{\"description\":1},{\"type\":\"string\"}],\"description\":\"S\"}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\",\"x\":1}],\"description\":\"S\"}}", b"{\"schema\":{\"allOf\":[],\"description\":\"S\"}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},\"str\"]}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},null]}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},[{\"description\":\"inner\"}]]}}", b"\"param\"", b"42", b"null", b"[{\"schema\":{\"description\":\"D\"}}]", b"{\"z\":1,\"schema\":{\"description\":\"D\"},\"a\":2}", b"{\"schema\":{\"description\":42,\"allOf\":[{\"description\":\"A\"}]}}", b"{\"schema\":{\"allOf\":[{\"description\":\"A\"},{\"description\":\"B\"},{\"type\":\"string\"}]}}", b"{\"schema\":[]}", b"{\"description\":\"x\",\"schema\":{\"allOf\":[{\"description\":\"A\"}]}}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_pj(&format!("lift{}", i), &openapi::lift_parameter(&s30_j(s))); }
    s30_pj("lift-dup-schema", &openapi::lift_parameter(&Json::Object(vec![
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
            (b"allOf".to_vec(), Json::Array(vec![Json::Object(vec![(b"description".to_vec(), Json::String(b"A2".to_vec()))])]))]))])));
    let s30_cases: Vec<&[u8]> = vec![b"{\"paths\":{\"/a\":{\"get\":{\"parameters\":[{\"schema\":{\"description\":\"D\"}}],\"x\":1},\"post\":{\"parameters\":[]}}}}", b"{\"paths\":{\"/a\":{\"get\":{\"parameters\":\"no\"}}}}", b"{\"paths\":{\"/a\":{\"get\":{}}}}", b"{\"paths\":{\"/a\":\"item\"}}", b"{\"paths\":{\"/a\":{\"get\":\"op\"}}}", b"{\"paths\":\"no\"}", b"{\"other\":1}", b"\"doc\"", b"{\"paths\":{}}", b"{\"z\":0,\"paths\":{\"/a\":{\"get\":{\"parameters\":[{\"name\":\"p\",\"schema\":{\"allOf\":[{\"description\":\"A\"},{\"$ref\":\"#/components/schemas/Foo\"}]}}]}}},\"a\":1}", b"{\"paths\":{\"/a\":{\"get\":{\"parameters\":[1,\"x\",null]}}}}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_pj(&format!("lifts{}", i), &openapi::lift_parameter_descriptions(&s30_j(s))); }
    s30_pj("lifts-dup-paths", &openapi::lift_parameter_descriptions(&Json::Object(vec![
        (b"paths".to_vec(), Json::Object(vec![(b"/a".to_vec(), Json::Object(vec![(b"get".to_vec(), Json::Object(vec![
            (b"parameters".to_vec(), Json::Array(vec![Json::Object(vec![
                (b"schema".to_vec(), Json::Object(vec![(b"description".to_vec(), Json::String(b"D".to_vec()))]))])]))]))]))])),
        (b"paths".to_vec(), Json::Object(vec![]))])));
    let s30_sw: Vec<(&[u8], &[u8])> = vec![(b"", b""), (b"", b"x"), (b"ab", b"abc"), (b"abc", b"ab"), (b"AB", b"abc"), (b"a", b"a")];
    for (i, (a, b)) in s30_sw.iter().enumerate() { s30_pb(&format!("sw{}", i), openapi::starts_with(a, b)); }
    let s30_cases: Vec<&[u8]> = vec![b"\"#/components/schemas/Foo\"", b"\"#/components/schemas/\"", b"\"#/components/schemas\"", b"\"#/components/schemas/Foo/Bar\"", b"\"x#/components/schemas/Foo\"", b"\"#/Components/schemas/Foo\"", b"42", b"null", b"\"\"", b"\"#/components/schemas/Foo \""];
    for (i, s) in s30_cases.iter().enumerate() { s30_po(&format!("ref{}", i), &openapi::ref_name(&s30_j(s))); }
    let s30_cases: Vec<&[u8]> = vec![b"{\"$ref\":\"#/components/schemas/Foo\"}", b"{\"$ref\":\"#/components/schemas/Other\",\"x\":{\"$ref\":\"#/components/schemas/Foo\"}}", b"[{\"$ref\":\"#/components/schemas/Foo\"},\"#/components/schemas/Foo\"]", b"{\"$ref\":42}", b"{\"$ref\":\"#/other/Foo\"}", b"{\" $ref\":\"#/components/schemas/Foo\",\"$ref \":\"#/components/schemas/Foo\"}", b"{\"a\":\"#/components/schemas/Foo\"}", b"\"str\"", b"42", b"{\"$ref\":\"#/components/schemas/\"}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_pj(&format!("ren{}", i), &openapi::rename_refs(&mut |n: &[u8]| if n == b"Foo" { b"Bar".to_vec() } else { let mut v = n.to_vec(); v.push(b'!'); v }, &s30_j(s))); }
    s30_pj("ren-dup", &openapi::rename_refs(&mut |n: &[u8]| if n == b"Foo" { b"Bar".to_vec() } else { let mut v = n.to_vec(); v.push(b'!'); v },
        &Json::Object(vec![(b"$ref".to_vec(), Json::String(b"#/components/schemas/Foo".to_vec())),
                           (b"$ref".to_vec(), Json::String(b"#/components/schemas/Other".to_vec()))])));
    s30_pj("ren-empty", &openapi::rename_refs(&mut |_: &[u8]| Vec::new(), &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    s30_pj("ren-id", &openapi::rename_refs(&mut |n: &[u8]| n.to_vec(), &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    let s30_cases: Vec<&[u8]> = vec![b"{\"b\":1,\"a\":2,\"A\":3,\"a0\":4}", b"{\"b\":{\"d\":1,\"c\":2},\"a\":[{\"y\":1,\"x\":2}]}", b"{\"$ref\":\"#/components/schemas/Foo\"}", b"[]", b"{}", b"{\"\":1,\"a\":2}", b"{\"z\":1,\"\\u00e9\":2,\"a\":3}", b"[{\"b\":1,\"a\":2},3,\"x\",null,true]"];
    for (i, s) in s30_cases.iter().enumerate() { s30_try_pj(&format!("can{}", i), &openapi::canonical(&vec![], &[], &s30_j(s))); }
    s30_pj("can-dup", &openapi::canonical(&vec![], &[], &Json::Object(vec![
        (b"b".to_vec(), Json::Number(b"1".to_vec())), (b"a".to_vec(), Json::Number(b"2".to_vec())),
        (b"b".to_vec(), Json::Number(b"3".to_vec())), (b"a".to_vec(), Json::Number(b"4".to_vec()))])).unwrap());
    let s30_inline: openapi::Fields = vec![
        (b"Foo".to_vec(), s30_j(b"{\"type\":\"string\"}")),
        (b"Bar".to_vec(), s30_j(b"{\"$ref\":\"#/components/schemas/Foo\",\"x\":1}"))];
    s30_try_pj("can-inline1", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    s30_try_pj("can-inline2", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\"$ref\":\"#/components/schemas/Bar\"}")));
    s30_try_pj("can-inline-sibling", &openapi::canonical(&s30_inline, &[],
        &s30_j(b"{\"a\":{\"$ref\":\"#/components/schemas/Foo\"},\"b\":{\"$ref\":\"#/components/schemas/Foo\"}}")));
    s30_try_pj("can-inline-otherkey", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\"x\":\"#/components/schemas/Foo\"}")));
    s30_try_pj("can-inline-missing", &openapi::canonical(&s30_inline, &[], &s30_j(b"{\"$ref\":\"#/components/schemas/Nope\"}")));
    s30_try_pj("can-inline-self", &openapi::canonical(
        &vec![(b"Foo".to_vec(), s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}"))], &[],
        &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    s30_try_pj("can-inline-mutual", &openapi::canonical(
        &vec![(b"A".to_vec(), s30_j(b"{\"$ref\":\"#/components/schemas/B\"}")),
              (b"B".to_vec(), s30_j(b"{\"$ref\":\"#/components/schemas/A\"}"))], &[],
        &s30_j(b"{\"$ref\":\"#/components/schemas/A\"}")));
    s30_try_pj("can-inline-otherkey-rec", &openapi::canonical(
        &vec![(b"Foo".to_vec(), s30_j(b"{\"x\":{\"$ref\":\"#/components/schemas/Foo\"}}"))], &[],
        &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    s30_try_pj("can-inline-dup", &openapi::canonical(
        &vec![(b"Foo".to_vec(), s30_j(b"{\"v\":1}")), (b"Foo".to_vec(), s30_j(b"{\"v\":2}"))], &[],
        &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    s30_try_pj("can-seen", &openapi::canonical(&s30_inline, &[b"Foo".to_vec()],
        &s30_j(b"{\"$ref\":\"#/components/schemas/Foo\"}")));
    s30_try_p("shape1", &openapi::shape(&vec![], &s30_j(b"{\"b\":1,\"a\":\"x\\ny\"}")));
    s30_try_p("shape-inline", &openapi::shape(&s30_inline, &s30_j(b"{\"$ref\":\"#/components/schemas/Bar\"}")));
    s30_try_p("shape-num", &openapi::shape(&vec![], &s30_j(b"{\"v\":1.0}")));
    let s30_cases: Vec<&[u8]> = vec![b"", b"123", b"a123", b"a1b2", b"a_1", b"Union_", b"Union_12", b"0", b"a_", b"a", b"_1", b"_", b"a_1_2", b"a__1", b"a_1b", b"a1", b"_123", b"a_0", b"FooEncoded_2", b"FooEncoded_", b"Encoded_2", b"Encoded", b"xEncoded_2x", b"Encoded_2_3", b"encoded_2", b"FooEncoded2", b"FooEncoded__2", b"_Encoded_1", b"a_b_", b"a_1_", b"__", b"FooEncoded_0", b"EncodedEncoded_9"];
    for (i, s) in s30_cases.iter().enumerate() {
        s30_p(&format!("ssd{}", i), &openapi::strip_suffix_digits(s));
        s30_p(&format!("sud{}", i), &openapi::strip_underscore_digits(s));
        s30_po(&format!("enc{}", i), &openapi::encoded_base(s));
    }
    let s30_cases: Vec<&[u8]> = vec![b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"}},\"other\":1},\"paths\":{}}", b"{\"components\":{\"other\":1}}", b"{\"components\":\"no\"}", b"{\"components\":{\"schemas\":\"no\"}}", b"{}", b"\"doc\"", b"{\"components\":{\"schemas\":{}}}", b"{\"components\":{\"schemas\":{\"B\":{},\"A\":{}}}}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_pj(&format!("schemas{}", i), &Json::Object(openapi::schemas_of(&s30_j(s)))); s30_pj(&format!("with{}", i), &openapi::with_schemas(&s30_j(s), &vec![(b"New".to_vec(), s30_j(b"{\"type\":\"string\"}"))])); }
    let s30_dup_comp = Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![
            (b"schemas".to_vec(), Json::Object(vec![(b"A".to_vec(), Json::Null)])),
            (b"schemas".to_vec(), Json::Object(vec![]))])),
        (b"components".to_vec(), Json::Object(vec![
            (b"schemas".to_vec(), Json::Object(vec![(b"B".to_vec(), Json::Null)]))])),
        (b"components".to_vec(), Json::String(b"no".to_vec()))]);
    s30_pj("schemas-dup", &Json::Object(openapi::schemas_of(&s30_dup_comp)));
    s30_pj("with-dup", &openapi::with_schemas(&s30_dup_comp, &vec![(b"New".to_vec(), Json::Null)]));
    let s30_cases: Vec<&[u8]> = vec![b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"},\"Foo_1\":{\"type\":\"string\"}}},\"paths\":{\"/a\":{\"get\":{\"responses\":{\"200\":{\"content\":{\"x\":{\"schema\":{\"$ref\":\"#/components/schemas/Foo_1\"}}}}}}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"},\"Foo_1\":{\"type\":\"number\"}}}}", b"{\"components\":{\"schemas\":{\"Foo_1\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"},\"Foo_\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"},\"Foo_0\":{\"type\":\"string\"},\"Foo_01\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"b\":1,\"a\":2},\"Foo_1\":{\"a\":2,\"b\":1}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"v\":1},\"Foo_1\":{\"v\":1.0}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"$ref\":\"#/components/schemas/Foo_1\"},\"Foo_1\":{\"$ref\":\"#/components/schemas/Foo\"}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"},\"Foo_1\":{\"type\":\"string\"},\"Foo_1_2\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"},\"Foo_1\":{\"type\":\"number\"},\"Foo_1_2\":{\"type\":\"number\"}}}}", b"{\"components\":{\"schemas\":{\"A\":{\"$ref\":\"#/components/schemas/B\"},\"A_1\":{\"$ref\":\"#/components/schemas/B_1\"},\"B\":{\"type\":\"string\"},\"B_1\":{\"type\":\"number\"}}}}", b"{\"components\":{\"schemas\":{\"A\":{\"$ref\":\"#/components/schemas/B\"},\"A_1\":{\"$ref\":\"#/components/schemas/B_1\"},\"B\":{\"type\":\"string\"},\"B_1\":{\"type\":\"string\"}}}}", b"{}", b"{\"components\":{\"schemas\":\"no\"}}", b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"}}},\"x\":{\"$ref\":\"#/components/schemas/Foo_9\"}}", b"{\"components\":{\"schemas\":{\"Foo_2\":{\"type\":\"string\"},\"Foo\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"A_1\":{\"type\":\"string\"},\"A\":{\"type\":\"string\"},\"B_1\":{\"type\":\"number\"},\"B\":{\"type\":\"string\"}}}}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_pj(&format!("collapse{}", i), &openapi::collapse_copies(&s30_j(s))); }
    s30_pj("collapse-dup", &openapi::collapse_copies(&Json::Object(vec![
        (b"components".to_vec(), Json::Object(vec![(b"schemas".to_vec(), Json::Object(vec![
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Foo_1".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))])),
            (b"Foo_1".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"number".to_vec()))]))]))]))])));
    let s30_cases: Vec<&[u8]> = vec![b"{\"components\":{\"schemas\":{\"Foo\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"type\":\"string\"},\"Union_2\":{\"type\":\"number\"}}},\"x\":{\"$ref\":\"#/components/schemas/Union_1\"}}", b"{\"components\":{\"schemas\":{\"Union_1\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Objects_\":{},\"Objects_3\":{\"type\":\"string\"},\"Arrays_\":{},\"Arrays_2\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union\":{\"type\":\"string\"},\"Union_1x\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"FooEncoded\":{\"type\":\"string\"},\"FooEncoded_2\":{\"type\":\"number\"}}}}", b"{\"components\":{\"schemas\":{\"FooEncoded_2\":{\"type\":\"number\"}}}}", b"{\"components\":{\"schemas\":{\"FooEncoded\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"type\":\"string\"},\"Union_2\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"$ref\":\"#/components/schemas/Union_2\"},\"Union_2\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"$ref\":\"#/components/schemas/Union_1\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"$ref\":\"#/components/schemas/Union_2\"},\"Union_2\":{\"type\":\"string\"},\"Union_3\":{\"$ref\":{\"type\":\"string\"}}}}}", b"{\"components\":{\"schemas\":{\"Zed\":{},\"Alpha\":{},\"Foo\":{\"type\":\"string\"},\"Foo_1\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":\"no\"}}", b"{}", b"{\"paths\":{\"/a\":{\"get\":{\"x\":{\"$ref\":\"#/components/schemas/Union_1\"}}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_12\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"BarEncoded_1\":{\"type\":\"string\"},\"BarEncoded\":{\"type\":\"number\"}}}}", b"{\"components\":{\"schemas\":{\"FooEncoded_1\":{\"type\":\"string\"},\"FooEncoded_2\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"$ref\":\"#/components/schemas/Foo\"},\"Foo\":{\"type\":\"string\"}}}}", b"{\"components\":{\"schemas\":{\"Union_\":{},\"Union_1\":{\"$ref\":\"#/components/schemas/Missing\"}}}}", b"{\"components\":{\"schemas\":{\"Arrays_\":{},\"Arrays_10\":{\"items\":{\"$ref\":\"#/components/schemas/Arrays_11\"}},\"Arrays_11\":{\"type\":\"string\"}}}}"];
    for (i, s) in s30_cases.iter().enumerate() { s30_try_pj(&format!("stab{}", i), &openapi::stabilize(&s30_j(s))); }
    s30_try_pj("stab-dup-anon", &openapi::stabilize(&Json::Object(vec![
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
            (b"Foo".to_vec(), Json::Object(vec![(b"type".to_vec(), Json::String(b"string".to_vec()))]))]))]))])));
    let s30_cases: Vec<&[u8]> = vec![b"", b"QQ==", b"QUE=", b"QUFB", b"QQ", b"QQ=", b"QQ==QQ==", b"Q===", b"=QQ=", b"QQ=Q", b"QUFB====", b"Q Q=", b"-_==", b"QR==", b"Q/==", b"qq==", b"QUJDRA==", b"QUJDREVG", b"////", b"++++", b"0000", b"zzzz", b"QQ==QQ", b"====", b"A===", b"AB=C", b"ABC=", b"AB==CD==", b"QUJDRA", b"QUJDREY="];
    for (i, s) in s30_cases.iter().enumerate() { s30_po(&format!("b64-{}", i), &openapi::base64_decode(s)); }
    s30_po("b64-nonutf8", &openapi::base64_decode(b"\xff\xff\xff\xff"));
    s30_po("b64-newline", &openapi::base64_decode(b"QQ==\n"));
    // gunzip / document / web shell with host fakes (see header)
    let s30_gz_hello: &[u8] = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\xcb\x48\xcd\xc9\xc9\x57\x48\xaf\xca\x2c\xe0\x02\x00\x39\x7c\x63\x56\x0b\x00\x00\x00";
    let s30_gz_empty: &[u8] = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\x03\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00";
    let mut s30_is_exec = |p: &[u8]| p == b"/fakebin/gzip";
    let mut s30_getenv = |n: &[u8]| -> Option<Vec<u8>> {
        if n == b"PATH" { Some(b"/fakebin".to_vec()) } else { None }
    };
    let mut s30_run = |gzip: &[u8], text: &[u8]| -> Option<Vec<u8>> {
        if gzip != b"/fakebin/gzip" { return None; }
        if text == s30_gz_hello { return Some(b"hello gzip\n".to_vec()); }
        if text == s30_gz_empty { return Some(Vec::new()); }
        let mut concat = s30_gz_hello.to_vec();
        concat.extend_from_slice(s30_gz_hello);
        if text == concat.as_slice() { return Some(b"hello gzip\nhello gzip\n".to_vec()); }
        let mut concat2 = s30_gz_empty.to_vec();
        concat2.extend_from_slice(s30_gz_hello);
        if text == concat2.as_slice() { return Some(b"hello gzip\n".to_vec()); }
        if text.len() == 75 {
            // fake document snapshot gzip -> 1234-byte pattern
            let line: &[u8] = b"{\"openapi\":\"3.1.0\",\"info\":{\"title\":\"fake\"}}\n";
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
    let s30_fake_b64: &[u8] = b"H4sIAAAAAAACA6tWyi9IzUssyFSyUjLWM9QzUNJRysxLy1eyqlYqySzJSQWKpyVmpyrV1nJVj6odVTuqdlTtoFYLAEgLdC/SBAAA";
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
}

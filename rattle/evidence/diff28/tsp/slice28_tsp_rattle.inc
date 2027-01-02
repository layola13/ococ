// Slice 28 differential driver (Rattle side): mirror of
// slice28_tsp_oracle.inc scenario for scenario (probe
// scenarios plus x01-x20 counterexamples). hex/p/pi/pb come
// from the temporary main28_tsp.rt driver.
use crate::json::Json;
use crate::tool_schema_projection::{
    self as tsp, Entry, Issue, NamespaceEntry, Sanitizer, ToolEntry,
    ValidateError, ValidateFailure,
};

fn parse(s: &[u8]) -> Json {
    match json::parse(s) {
        Ok(j) => j,
        Err(e) => panic!(
            "parse: {}",
            String::from_utf8_lossy(&json::error_to_string(&e))
        ),
    }
}

fn pj(label: &str, j: &Json) {
    p(label, &json::to_string(j));
}

fn poj(label: &str, j: Option<Json>) {
    match j {
        None => p(label, b"<none>"),
        Some(j) => pj(label, &j),
    }
}

fn obj(fs: Vec<(&[u8], Json)>) -> Json {
    Json::Object(
        fs.into_iter()
            .map(|(k, v)| (Vec::from(k), v))
            .collect(),
    )
}

fn jstr(s: &[u8]) -> Json {
    Json::String(Vec::from(s))
}

fn num(s: &[u8]) -> Json {
    Json::Number(Vec::from(s))
}

fn arr(xs: Vec<Json>) -> Json {
    Json::Array(xs)
}

fn join_bytes(parts: &[Vec<u8>], sep: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.extend_from_slice(sep);
        }
        out.extend_from_slice(part);
    }
    out
}

fn san_name(s: Option<Sanitizer>) -> &'static [u8] {
    match s {
        None => b"<none>",
        Some(Sanitizer::Gemini) => b"Gemini",
        Some(Sanitizer::Moonshot) => b"Moonshot",
        Some(Sanitizer::NoSanitizer) => b"No_sanitizer",
    }
}

fn show_entries(entries: &[Entry]) -> Vec<u8> {
    let mut parts: Vec<Vec<u8>> = Vec::new();
    for entry in entries {
        match entry {
            Entry::Tool(t) => {
                let mut s = Vec::from(&b"tool:"[..]);
                s.extend_from_slice(&t.name);
                s.push(b'=');
                s.extend_from_slice(&json::to_string(&t.input_schema));
                parts.push(s);
            }
            Entry::Namespace(ns) => {
                let mut s = Vec::from(&b"ns:"[..]);
                s.extend_from_slice(&ns.name);
                s.extend_from_slice(b"=[");
                s.extend_from_slice(&show_entries(&ns.tools));
                s.push(b']');
                parts.push(s);
            }
        }
    }
    join_bytes(&parts, b";")
}

fn mc(
    label: &str,
    sanitizer: Option<&[u8]>,
    protocol_sanitizer: Option<&[u8]>,
    model: &[u8],
    schema: &[u8],
) {
    pj(
        label,
        &tsp::model_compatibility(
            sanitizer,
            protocol_sanitizer,
            model,
            &parse(schema),
        ),
    );
}

fn gn(label: &str, schema: &[u8]) {
    pj(label, &tsp::gemini_node(&parse(schema)));
}

fn gm(label: &str, schema: &[u8]) {
    pj(label, &tsp::gemini(&parse(schema)));
}

fn mn(label: &str, schema: &[u8]) {
    pj(label, &tsp::moonshot_node(&parse(schema)));
}

fn ms(label: &str, schema: &[u8]) {
    pj(label, &tsp::moonshot(&parse(schema)));
}

fn oroot(label: &str, schema: &[u8]) {
    pj(label, &tsp::object_root(&parse(schema)));
}

fn cl(label: &str, schema: &[u8], target: &[u8], safe: bool) {
    pj(label, &tsp::cut_loops(&parse(schema), target, safe));
}

fn deep_props(n: i64) -> Json {
    if n == 0 {
        parse(br##"{"type":"string","exclusiveMinimum":true,"minimum":5}"##)
    } else {
        obj(vec![
            (b"type", jstr(b"object")),
            (b"properties", obj(vec![(b"a", deep_props(n - 1))])),
            (b"required", arr(vec![jstr(b"a"), jstr(b"missing")])),
        ])
    }
}

fn deep_arr(n: i64) -> Json {
    if n == 0 {
        parse(br##"{"$ref":"#"}"##)
    } else {
        arr(vec![deep_arr(n - 1)])
    }
}

fn slice28_tsp_run() {
    // constants / basics
    p("c01", &join_bytes(&tsp::schema_maps(), b","));
    p("c02", &join_bytes(&tsp::values(), b","));
    p("c03", &join_bytes(&tsp::annotation_keywords(), b","));
    pb("c04", tsp::is_record(&parse(b"{}")));
    pb("c05", tsp::is_record(&parse(b"[]")));
    pb("c06", tsp::is_record(&Json::Null));
    pi("c07", tsp::fields(&parse(br##"{"a":1,"a":2}"##)).len() as i64);
    pi("c08", tsp::fields(&parse(b"[1]")).len() as i64);
    pj(
        "c09",
        &tsp::map_values(&parse(br##"{"a":1,"b":2}"##), &mut |v, k| {
            arr(vec![jstr(k), v.clone()])
        }),
    );
    pj(
        "c10",
        &tsp::map_values(&parse(b"[1]"), &mut |v, _| v.clone()),
    );
    pj(
        "c11",
        &tsp::map_values(
            &obj(vec![(b"a", num(b"1")), (b"a", num(b"2"))]),
            &mut |v, k| arr(vec![jstr(k), v.clone()]),
        ),
    );

    // gemini_node
    gn("g01", br##"{"type":"object","properties":{"a":{"type":"string"}}}"##);
    gn("g02", br##"[{"items":[{"type":"string"}]},5,"x",null,true]"##);
    gn("g03", br##"{"const":{"items":[{"type":"string"}]},"default":{"exclusiveMinimum":true,"minimum":1},"enum":[{"items":[]}],"examples":[{"items":[]}],"dependentRequired":{"a":["b"]}}"##);
    gn("g04", br##"{"properties":{"a":{"items":[{"type":"string"}]}},"patternProperties":{"^x":{"items":[]}},"$defs":{"d":{"items":[]}},"definitions":{"e":{"items":[]}},"dependentSchemas":{"f":{"items":[]}},"dependencies":{"h":{"items":[]}}}"##);
    gn("g05", br##"{"properties":"nope","$defs":[ {"items":[]} ],"dependencies":5}"##);
    gn("g06", br##"{"properties":{"a":{},"b":{}},"required":["a","c",5,null,"b","a"]}"##);
    gn("g07", br##"{"required":["a"]}"##);
    gn("g08", br##"{"properties":[1],"required":["a"]}"##);
    gn("g09", br##"{"properties":{"a":{}},"required":"a"}"##);
    gn("g10", br##"{"exclusiveMinimum":true,"minimum":5}"##);
    gn("g11", br##"{"minimum":5,"exclusiveMinimum":true}"##);
    gn("g12", br##"{"exclusiveMinimum":true}"##);
    gn("g13", br##"{"exclusiveMinimum":true,"minimum":"5"}"##);
    gn("g14", br##"{"exclusiveMinimum":false,"minimum":5}"##);
    gn("g15", br##"{"exclusiveMinimum":5,"minimum":1}"##);
    gn("g16", br##"{"exclusiveMaximum":true,"maximum":9.50}"##);
    gn("g17", br##"{"maximum":9,"exclusiveMaximum":false}"##);
    gn("g18", br##"{"exclusiveMaximum":"x","maximum":9}"##);
    gn("g19", br##"{"items":[{"type":"string"},{"type":"number"}]}"##);
    gn("g20", br##"{"items":{"type":"string"}}"##);
    gn("g21", br##"{"items":[]}"##);
    gn("g22", br##"{"items":[{"type":"string"}],"additionalItems":{"type":"boolean"}}"##);
    gn("g23", br##"{"additionalItems":{"items":[]}}"##);
    gn("g24", br##"{"items":{"type":"string"},"additionalItems":{"type":"boolean"}}"##);
    gn("g25", br##"{"type":["string","null"],"anyOf":[{"items":[]},{"exclusiveMinimum":true,"minimum":2}],"allOf":[{"items":[]}],"not":{"items":[]}}"##);
    gn("g26", br##"{"$ref":"#/$defs/x","description":"keep","items":[]}"##);
    pj(
        "g27",
        &tsp::gemini_node(&obj(vec![
            (b"minimum", num(b"1")),
            (b"minimum", num(b"2")),
            (b"exclusiveMinimum", Json::Bool(true)),
        ])),
    );
    pj(
        "g28",
        &tsp::gemini_node(&obj(vec![
            (b"exclusiveMinimum", Json::Bool(false)),
            (b"exclusiveMinimum", Json::Bool(true)),
            (b"minimum", num(b"3")),
        ])),
    );
    pj(
        "g29",
        &tsp::gemini_node(&obj(vec![
            (b"properties", obj(vec![(b"a", obj(vec![]))])),
            (b"properties", obj(vec![(b"b", obj(vec![]))])),
            (b"required", arr(vec![jstr(b"a"), jstr(b"b")])),
        ])),
    );
    gn("g30", br##"{"properties":{"a":{"properties":{"b":{}},"required":["b","c"]}},"required":["a"]}"##);
    pj("g31", &tsp::gemini_node(&jstr(b"plain")));
    pj("g32", &tsp::gemini_node(&num(b"1.50e2")));
    pj("g33", &tsp::gemini_node(&Json::Null));
    gn("g34", br##"{"items":[[{"items":[]}]]}"##);
    gn("g35", br##"{"additionalItems":false,"items":[true]}"##);
    gn("g36", br##"{"exclusiveMinimum":true,"minimum":5,"exclusiveMaximum":true,"maximum":9,"type":"number"}"##);

    // cut_loops direct
    cl("k01", br##"{"$ref":"#"}"##, b"#", false);
    cl("k02", br##"{"$ref":"#"}"##, b"#", true);
    cl("k03", br##"{"$ref":"#/other","x":1}"##, b"#", false);
    cl("k04", br##"{"$ref":5}"##, b"#", false);
    cl("k05", br##"{"type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}"##, b"#", false);
    cl("k06", br##"{"type":"object","properties":{"a":{"$ref":"#"}},"required":[]}"##, b"#", false);
    cl("k07", br##"{"type":"object","properties":{"a":{"$ref":"#"}}}"##, b"#", false);
    cl("k08", br##"{"properties":{"a":{"$ref":"#"}},"required":"a"}"##, b"#", false);
    cl("k09", br##"{"properties":{"a":{"$ref":"#"}},"required":[5,null]}"##, b"#", false);
    cl("k10", br##"{"type":"array","items":{"$ref":"#"}}"##, b"#", false);
    cl("k11", br##"{"type":"array","items":{"$ref":"#"},"minItems":1}"##, b"#", false);
    cl("k12", br##"{"items":{"$ref":"#"},"minItems":0}"##, b"#", false);
    cl("k13", br##"{"items":{"$ref":"#"},"minItems":-2}"##, b"#", false);
    cl("k14", br##"{"items":{"$ref":"#"},"minItems":"1"}"##, b"#", false);
    cl("k15", br##"{"items":{"$ref":"#"},"minItems":0.5}"##, b"#", false);
    cl("k16", br##"{"items":{"$ref":"#"},"minItems":1e-9}"##, b"#", false);
    cl("k17", br##"{"allOf":[{"$ref":"#"}]}"##, b"#", false);
    cl("k18", br##"{"anyOf":[{"$ref":"#"}]}"##, b"#", true);
    cl("k19", br##"{"const":{"$ref":"#"},"default":{"$ref":"#"},"enum":[{"$ref":"#"}]}"##, b"#", false);
    cl("k20", br##"{"$defs":{"a":{"$ref":"#"}},"properties":{"b":{"$ref":"#"}},"required":["b"]}"##, b"#", false);
    cl("k21", br##"{"properties":"nope","items":{"$ref":"#"},"minItems":2}"##, b"#", false);
    pj(
        "k22",
        &tsp::cut_loops(
            &arr(vec![parse(br##"{"$ref":"#"}"##), jstr(b"x")]),
            b"#",
            false,
        ),
    );
    cl("k23", br##"{"properties":{"a":{"properties":{"b":{"$ref":"#"}},"required":["b"]}},"required":[]}"##, b"#", false);
    cl("k24", br##"{"properties":{"a":{"items":{"$ref":"#"},"minItems":3}},"required":[]}"##, b"#", false);
    cl("k25", br##"{"items":{"properties":{"a":{"$ref":"#"}},"required":["a"]},"minItems":0}"##, b"#", false);
    pj(
        "k26",
        &tsp::cut_loops(
            &obj(vec![(b"$ref", jstr(b"#")), (b"$ref", jstr(b"#/other"))]),
            b"#",
            false,
        ),
    );
    pj(
        "k27",
        &tsp::cut_loops(
            &obj(vec![
                (b"required", arr(vec![jstr(b"a")])),
                (b"required", arr(vec![])),
                (
                    b"properties",
                    obj(vec![(b"a", obj(vec![(b"$ref", jstr(b"#"))]))]),
                ),
            ]),
            b"#",
            false,
        ),
    );
    cl("k28", br##"{"dependentSchemas":{"a":{"$ref":"#"}},"patternProperties":{"^x":{"$ref":"#"}},"dependencies":{"b":{"$ref":"#"}}}"##, b"#", false);
    cl("k29", br##"{"items":{"$ref":"#"},"minItems":null}"##, b"#", false);
    pj("k30", &tsp::cut_loops(&jstr(b"#"), b"#", false));

    // gemini
    gm("gm01", br##"{"type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}"##);
    gm("gm02", br##"{"type":"object","properties":{"a":{"$ref":"#"}}}"##);
    gm("gm03", br##"{"$defs":{"node":{"type":"object","properties":{"next":{"$ref":"#/$defs/node"}},"required":["next"]}},"type":"object","properties":{"root":{"$ref":"#/$defs/node"}},"required":["root"]}"##);
    gm("gm04", br##"{"$defs":{"node":{"type":"object","properties":{"next":{"$ref":"#/$defs/node"}}}}}"##);
    gm("gm05", br##"{"definitions":{"node":{"allOf":[{"$ref":"#/definitions/node"}]}}}"##);
    gm("gm06", br##"{"$defs":{"a":{"$ref":"#/$defs/b"},"b":{"$ref":"#/$defs/a"}}}"##);
    gm("gm07", br##"{"$defs":{"a/b~c":{"properties":{"x":{"$ref":"#/$defs/a/b~c"}},"required":["x"]}}}"##);
    gm("gm08", br##"[{"items":[]}]"##);
    pj("gm09", &tsp::gemini(&jstr(b"x")));
    pj("gm10", &tsp::gemini(&Json::Null));
    pj("gm11", &tsp::gemini(&num(b"5")));
    pj("gm12", &tsp::gemini(&Json::Bool(true)));
    gm("gm13", br##"{"$defs":"nope","properties":{"a":{"$ref":"#"}}}"##);
    gm("gm14", br##"{"$defs":{"a":{"items":[{"$ref":"#/$defs/a"}],"minItems":1}}}"##);
    gm("gm15", br##"{"$defs":{"a":{"items":{"$ref":"#/$defs/a"}}}}"##);
    gm("gm16", br##"{"$defs":{"a":{"const":{"$ref":"#/$defs/a"}}},"const":{"$ref":"#"}}"##);
    pj(
        "gm17",
        &tsp::gemini(&obj(vec![
            (
                b"$defs",
                obj(vec![(b"a", obj(vec![(b"$ref", jstr(b"#/$defs/a"))]))]),
            ),
            (
                b"$defs",
                obj(vec![(b"b", obj(vec![(b"$ref", jstr(b"#/$defs/b"))]))]),
            ),
        ])),
    );
    gm("gm18", br##"{"type":"array","items":{"$ref":"#"},"minItems":2}"##);
    gm("gm19", br##"{"type":"array","items":{"$ref":"#"}}"##);
    gm("gm20", b"{}");

    // tuple_items / enum_type
    pj("t01", &tsp::tuple_items(&[]));
    pj("t02", &tsp::tuple_items(&[parse(br##"{"type":"string"}"##)]));
    pj(
        "t03",
        &tsp::tuple_items(&[
            parse(br##"{"type":"string"}"##),
            parse(br##"{"type":"number"}"##),
        ]),
    );
    pj(
        "t04",
        &tsp::tuple_items(&[
            parse(br##"{"$ref":"#/x","type":"string"}"##),
            parse(br##"{"enum":[1,null]}"##),
        ]),
    );
    poj("e01", tsp::enum_type(&[]));
    poj("e02", tsp::enum_type(&[num(b"1"), num(b"2.0")]));
    poj("e03", tsp::enum_type(&[Json::Null, jstr(b"a")]));
    poj("e04", tsp::enum_type(&[jstr(b"a"), Json::Null, jstr(b"b")]));
    poj("e05", tsp::enum_type(&[Json::Null, jstr(b"a"), num(b"1")]));
    poj("e06", tsp::enum_type(&[jstr(b"a"), num(b"1")]));
    poj("e07", tsp::enum_type(&[Json::Null]));
    poj("e08", tsp::enum_type(&[Json::Null, Json::Null]));
    poj(
        "e09",
        tsp::enum_type(&[
            Json::Bool(true),
            arr(vec![]),
            obj(vec![]),
            num(b"1"),
            jstr(b"s"),
            Json::Null,
        ]),
    );
    poj("e10", tsp::enum_type(&[arr(vec![]), arr(vec![num(b"1")])]));

    // moonshot_node / moonshot
    mn("m01", br##"{"$ref":"#/x","type":"string","description":"drop"}"##);
    mn("m02", br##"{"$ref":5,"type":"string"}"##);
    mn("m03", br##"{"enum":["a","b"]}"##);
    mn("m04", br##"{"enum":["a",null]}"##);
    mn("m05", br##"{"type":"string","enum":["a",null]}"##);
    mn("m06", br##"{"enum":"a"}"##);
    mn("m07", br##"{"enum":[]}"##);
    mn("m08", br##"{"description":"d","enum":[1,2]}"##);
    mn("m09", br##"{"const":{"$ref":"#/x"},"default":{"enum":[1,null]},"examples":[{"$ref":"#/y"}],"dependentRequired":{"a":["b"]}}"##);
    mn("m10", br##"{"properties":{"a":{"enum":[1,null]}},"$defs":{"d":{"$ref":"#/z","x":1}},"dependencies":{"h":{"unevaluatedItems":false}}}"##);
    mn("m11", br##"{"properties":"nope","$defs":[{"enum":[1]}]}"##);
    mn("m12", br##"{"items":[{"type":"string"},{"type":"number"}]}"##);
    mn("m13", br##"{"items":[{"type":"string"}]}"##);
    mn("m14", br##"{"items":[]}"##);
    mn("m15", br##"{"items":{"type":"string"}}"##);
    mn("m16", br##"{"prefixItems":[{"type":"string"}]}"##);
    mn("m17", br##"{"prefixItems":[{"type":"string"}],"items":{"type":"number"}}"##);
    mn("m18", br##"{"items":{"type":"number"},"prefixItems":[{"type":"string"}]}"##);
    mn("m19", br##"{"prefixItems":[{"type":"string"}],"items":[{"type":"number"},{"type":"boolean"}]}"##);
    mn("m20", br##"{"prefixItems":[],"items":{"type":"number"}}"##);
    mn("m21", br##"{"prefixItems":"x"}"##);
    mn("m22", br##"{"prefixItems":"x","items":{"type":"number"}}"##);
    mn("m23", br##"{"items":{"type":"number"},"prefixItems":"x"}"##);
    mn("m24", br##"{"prefixItems":[{"type":"string"}],"items":"scalar"}"##);
    mn("m25", br##"{"unevaluatedItems":false,"type":"array","items":{"unevaluatedItems":true,"type":"string"}}"##);
    mn("m26", br##"{"type":["string","null"],"anyOf":[{"enum":[1,null]},{"$ref":"#/a","x":1}]}"##);
    mn("m27", br##"[{"enum":[1,null]},5]"##);
    pj(
        "m28",
        &tsp::moonshot_node(&obj(vec![
            (b"type", jstr(b"string")),
            (b"type", jstr(b"number")),
            (b"enum", arr(vec![num(b"1"), Json::Null])),
        ])),
    );
    pj(
        "m29",
        &tsp::moonshot_node(&obj(vec![
            (b"enum", arr(vec![jstr(b"a")])),
            (b"enum", arr(vec![num(b"1"), Json::Null])),
        ])),
    );
    pj(
        "m30",
        &tsp::moonshot_node(&obj(vec![
            (b"$ref", jstr(b"#/first")),
            (b"$ref", jstr(b"#/second")),
            (b"type", jstr(b"string")),
        ])),
    );
    ms("m31", br##"[{"enum":[1]}]"##);
    pj("m32", &tsp::moonshot(&jstr(b"x")));
    pj("m33", &tsp::moonshot(&Json::Null));
    ms("m34", b"{}");
    mn("m35", br##"{"items":[{"prefixItems":[{"type":"string"}],"items":{"type":"number"}}]}"##);

    // object_root
    oroot("o01", b"{}");
    oroot("o02", br##"{"type":"object","properties":{}}"##);
    oroot("o03", br##"{"type":"string"}"##);
    oroot("o04", br##"{"type":["object","null"]}"##);
    oroot("o05", br##"{"type":null}"##);
    oroot("o06", br##"{"not":{"type":"null"},"title":"T"}"##);
    oroot("o07", br##"{"type":"object","not":{"type":"null"},"title":"T"}"##);
    oroot("o08", br##"{"type":"string","not":{"type":"null"}}"##);
    oroot("o09", br##"{"not":{"type":"null","x":1}}"##);
    oroot("o10", br##"{"not":{"type":"string"}}"##);
    oroot("o11", br##"{"not":"null"}"##);
    oroot("o12", br##"{"anyOf":[{"type":"object"}],"title":"T"}"##);
    oroot("o13", br##"{"anyOf":[{"type":"string"},{"type":"object","x":1}]}"##);
    oroot("o14", br##"{"anyOf":"nope"}"##);
    oroot("o15", br##"{"type":"object","anyOf":[{"type":"object"}]}"##);
    pj("o16", &tsp::object_root(&arr(vec![num(b"1")])));
    pj("o17", &tsp::object_root(&jstr(b"x")));
    pj("o18", &tsp::object_root(&Json::Null));
    pj("o19", &tsp::object_root(&num(b"5")));
    pj(
        "o20",
        &tsp::object_root(&obj(vec![
            (b"type", jstr(b"object")),
            (b"type", jstr(b"string")),
            (b"not", obj(vec![(b"type", jstr(b"null"))])),
            (b"title", jstr(b"T")),
        ])),
    );
    pj(
        "o21",
        &tsp::object_root(&obj(vec![
            (b"not", obj(vec![(b"type", jstr(b"null"))])),
            (b"not", obj(vec![(b"type", jstr(b"string"))])),
            (b"title", jstr(b"T")),
        ])),
    );
    pj(
        "o22",
        &tsp::object_root(&obj(vec![
            (b"anyOf", arr(vec![obj(vec![(b"type", jstr(b"object"))])])),
            (b"anyOf", arr(vec![obj(vec![(b"type", jstr(b"string"))])])),
            (b"title", jstr(b"T")),
        ])),
    );
    oroot("o23", br##"{"properties":{"a":{}},"required":["a"]}"##);
    pj(
        "o24",
        &tsp::object_root(&obj(vec![(
            b"not",
            obj(vec![(b"type", jstr(b"null")), (b"type", jstr(b"null"))]),
        )])),
    );

    // sanitizer / contains_ci
    for (i, s) in [
        b"gemini".as_slice(),
        b"moonshot".as_slice(),
        b"none".as_slice(),
        b"Gemini".as_slice(),
        b"GEMINI".as_slice(),
        b"".as_slice(),
        b" gemini".as_slice(),
        b"gemini ".as_slice(),
        b"kimi".as_slice(),
        b"no_sanitizer".as_slice(),
    ]
    .iter()
    .enumerate()
    {
        p(
            &format!("s{:02}", i + 1),
            san_name(tsp::sanitizer_of_name(s)),
        );
    }
    pb("ci01", tsp::contains_ci(b"Google-GEMINI-2.5", b"gemini"));
    pb("ci02", tsp::contains_ci(b"Kimi-K2", b"kimi"));
    pb("ci03", tsp::contains_ci(b"abc", b""));
    pb("ci04", tsp::contains_ci(b"", b""));
    pb("ci05", tsp::contains_ci(b"", b"a"));
    pb("ci06", tsp::contains_ci(b"ab", b"abc"));
    pb("ci07", tsp::contains_ci(b"aBcDe", b"Cd"));
    pb("ci08", tsp::contains_ci(b"\xc3\x84BC", b"\xc3\xa4bc"));
    pb("ci09", tsp::contains_ci(b"gemini", b"GEMINI"));
    pb("ci10", tsp::contains_ci(b"aaa", b"aa"));

    // model_compatibility
    mc("mc01", None, None, b"gpt-5", br##"{"properties":{"a":{"items":[]}}}"##);
    mc("mc02", None, None, b"gemini-2.5-pro", br##"{"properties":{"a":{"items":[]}}}"##);
    mc("mc03", None, None, b"GEMINI-x", br##"{"items":[]}"##);
    mc("mc04", None, None, b"kimi-k2", br##"{"enum":[1,null]}"##);
    mc("mc05", None, None, b"KIMI", br##"{"enum":[1,null]}"##);
    mc("mc06", None, None, b"gemini-kimi", br##"{"items":[],"enum":[1,null]}"##);
    mc("mc07", None, None, b"kimi-gemini", br##"{"items":[],"enum":[1,null]}"##);
    mc("mc08", Some(b"moonshot"), None, b"gemini-x", br##"{"enum":[1,null],"items":[]}"##);
    mc("mc09", Some(b"none"), None, b"gemini-x", br##"{"items":[]}"##);
    mc("mc10", Some(b"bogus"), None, b"gemini-x", br##"{"items":[]}"##);
    mc("mc11", Some(b"Gemini"), None, b"plain", br##"{"items":[]}"##);
    mc("mc12", None, Some(b"gemini"), b"kimi-x", br##"{"items":[],"enum":[1,null]}"##);
    mc("mc13", None, Some(b"none"), b"gemini-x", br##"{"items":[]}"##);
    mc("mc14", None, Some(b"bogus"), b"gemini-x", br##"{"items":[]}"##);
    mc("mc15", Some(b"none"), Some(b"gemini"), b"gemini-x", br##"{"items":[]}"##);
    mc("mc16", None, None, b"", br##"{"items":[]}"##);
    mc("mc17", None, None, b"gemini", br##"[{"items":[]}]"##);
    mc("mc18", None, None, b"kimi", br##""plain""##);
    mc("mc19", None, None, b"plain", br##"{"not":{"type":"null"},"title":"T"}"##);
    mc("mc20", None, None, b"gemini", br##"{"not":{"type":"null"},"properties":{"a":{"items":[]}},"required":["a","b"]}"##);
    mc("mc21", None, None, b"xgeminix", br##"{"items":[]}"##);
    mc("mc22", None, None, b"xkimix", br##"{"enum":[1,null]}"##);

    // tools
    p(
        "tl01",
        &show_entries(&tsp::tools(
            None,
            None,
            b"gemini-x",
            &[
                Entry::Tool(ToolEntry {
                    name: Vec::from(&b"a"[..]),
                    input_schema: parse(br##"{"items":[]}"##),
                }),
                Entry::Namespace(NamespaceEntry {
                    name: Vec::from(&b"ns"[..]),
                    tools: vec![
                        Entry::Tool(ToolEntry {
                            name: Vec::from(&b"b"[..]),
                            input_schema: parse(br##"{"enum":[1,null]}"##),
                        }),
                        Entry::Namespace(NamespaceEntry {
                            name: Vec::from(&b"empty"[..]),
                            tools: Vec::new(),
                        }),
                    ],
                }),
                Entry::Tool(ToolEntry {
                    name: Vec::from(&b"c"[..]),
                    input_schema: parse(br##"{"type":"string"}"##),
                }),
            ],
        )),
    );
    p(
        "tl02",
        &show_entries(&tsp::tools(
            Some(b"moonshot"),
            None,
            b"plain",
            &[Entry::Tool(ToolEntry {
                name: Vec::from(&b"a"[..]),
                input_schema: parse(br##"{"enum":[1,null]}"##),
            })],
        )),
    );
    p("tl03", &show_entries(&tsp::tools(None, None, b"plain", &[])));
    p(
        "tl04",
        &show_entries(&tsp::tools(
            None,
            Some(b"none"),
            b"kimi",
            &[Entry::Namespace(NamespaceEntry {
                name: Vec::from(&b"n"[..]),
                tools: vec![Entry::Tool(ToolEntry {
                    name: Vec::from(&b"x"[..]),
                    input_schema: parse(br##"{"items":[]}"##),
                })],
            })],
        )),
    );

    // empty_input_json_schema
    poj("ei01", tsp::empty_input_json_schema(&parse(br##"{"not":{"type":"null"}}"##)));
    poj("ei02", tsp::empty_input_json_schema(&parse(br##"{"title":"T","description":"D","default":{},"examples":[1],"readOnly":true,"writeOnly":false,"not":{"type":"null"}}"##)));
    poj("ei03", tsp::empty_input_json_schema(&parse(br##"{"not":{"type":"null"},"minProperties":1}"##)));
    poj("ei04", tsp::empty_input_json_schema(&parse(br##"{"title":"T"}"##)));
    poj("ei05", tsp::empty_input_json_schema(&parse(br##"{"not":{"type":"string"}}"##)));
    poj("ei06", tsp::empty_input_json_schema(&parse(br##"{"not":{"type":"null","x":1}}"##)));
    poj("ei07", tsp::empty_input_json_schema(&parse(b"{}")));
    poj("ei08", tsp::empty_input_json_schema(&arr(vec![])));
    poj("ei09", tsp::empty_input_json_schema(&jstr(b"x")));
    poj(
        "ei10",
        tsp::empty_input_json_schema(&obj(vec![
            (b"title", jstr(b"first")),
            (b"title", jstr(b"second")),
            (b"not", obj(vec![(b"type", jstr(b"null"))])),
        ])),
    );
    poj(
        "ei11",
        tsp::empty_input_json_schema(&obj(vec![
            (b"not", obj(vec![(b"type", jstr(b"null"))])),
            (b"not", obj(vec![(b"type", jstr(b"string"))])),
            (b"title", jstr(b"T")),
        ])),
    );
    poj("ei12", tsp::empty_input_json_schema(&parse(br##"{"not":{"type":"null"},"type":"object"}"##)));
    poj("ei13", tsp::empty_input_json_schema(&parse(br##"{"description":"d","not":{"type":"null"},"title":"t"}"##)));

    // issue / validate / messages
    p(
        "is01",
        &tsp::issue_to_string(&Issue {
            message: Vec::from(&b"bad"[..]),
            path: Vec::new(),
        }),
    );
    p(
        "is02",
        &tsp::issue_to_string(&Issue {
            message: Vec::from(&b"bad"[..]),
            path: vec![Vec::from(&b"a"[..]), Vec::from(&b"b"[..])],
        }),
    );
    p(
        "is03",
        &tsp::issue_to_string(&Issue {
            message: Vec::from(&b"bad\nline"[..]),
            path: vec![Vec::new()],
        }),
    );
    p(
        "is04",
        &tsp::issue_to_string(&Issue {
            message: Vec::from(&b"m"[..]),
            path: vec![
                Vec::from(&b"a\"b"[..]),
                Vec::from(&b"c\\d"[..]),
                Vec::from(&b"e\nf"[..]),
                Vec::from(&b"g\th"[..]),
                Vec::from(&b"\xc3\xa9"[..]),
                Vec::from(&b"\x01\x7f"[..]),
            ],
        }),
    );
    p("is05", &tsp::issues_to_string(&[]));
    p(
        "is06",
        &tsp::issues_to_string(&[
            Issue {
                message: Vec::from(&b"one"[..]),
                path: Vec::new(),
            },
            Issue {
                message: Vec::from(&b"two"[..]),
                path: vec![Vec::from(&b"x"[..])],
            },
            Issue {
                message: Vec::from(&b"three"[..]),
                path: vec![Vec::from(&b"y"[..]), Vec::from(&b"z"[..])],
            },
        ]),
    );
    {
        let mut validate = |v: &i64| -> Result<i64, ValidateError> {
            Ok(v + 1)
        };
        match tsp::validate_standard(&mut validate, &41) {
            Ok(v) => pi("v01", v),
            Err(ValidateFailure::Issues(e)) => {
                let mut out = Vec::from(&b"ERR:"[..]);
                out.extend_from_slice(&e);
                p("v01", &out);
            }
            Err(ValidateFailure::Thrown(e)) => {
                let mut out = Vec::from(&b"ERR:"[..]);
                out.extend_from_slice(&e);
                p("v01", &out);
            }
        }
    }
    {
        let mut validate =
            |_: &Vec<u8>| -> Result<Vec<u8>, ValidateError> {
                Err(ValidateError::Issues(vec![Issue {
                    message: Vec::from(&b"nope"[..]),
                    path: vec![Vec::from(&b"a"[..])],
                }]))
            };
        match tsp::validate_standard(&mut validate, &Vec::from(&b"x"[..])) {
            Ok(_) => p("v02", b"<ok>"),
            Err(ValidateFailure::Issues(e)) => p("v02", &e),
            Err(ValidateFailure::Thrown(e)) => p("v02", &e),
        }
    }
    {
        let mut validate =
            |_: &Vec<u8>| -> Result<Vec<u8>, ValidateError> {
                Err(ValidateError::Issues(Vec::new()))
            };
        match tsp::validate_standard(&mut validate, &Vec::from(&b"x"[..])) {
            Ok(_) => p("v03", b"<ok>"),
            Err(ValidateFailure::Issues(e)) => {
                let mut out = vec![b'['];
                out.extend_from_slice(&e);
                out.push(b']');
                p("v03", &out);
            }
            Err(ValidateFailure::Thrown(e)) => p("v03", &e),
        }
    }
    {
        // Oracle: failwith propagates out of validate_standard;
        // the host maps it to ValidateError::Thrown and this
        // driver re-adds the catch-clause prefix.
        let mut validate =
            |_: &Vec<u8>| -> Result<Vec<u8>, ValidateError> {
                Err(ValidateError::Thrown(Vec::from(
                    &b"boom %s \"q\""[..],
                )))
            };
        match tsp::validate_standard(&mut validate, &Vec::from(&b"x"[..])) {
            Ok(_) => p("v04", b"<no-raise>"),
            Err(ValidateFailure::Thrown(e)) => {
                let mut out = Vec::from(&b"Failure:"[..]);
                out.extend_from_slice(&e);
                p("v04", &out);
            }
            Err(ValidateFailure::Issues(e)) => p("v04", &e),
        }
    }
    {
        let mut validate =
            |_: &Vec<u8>| -> Result<Vec<u8>, ValidateError> {
                Err(ValidateError::Thrown(Vec::from(&b"bad arg"[..])))
            };
        match tsp::validate_standard(&mut validate, &Vec::from(&b"x"[..])) {
            Ok(_) => p("v05", b"<no-raise>"),
            Err(ValidateFailure::Thrown(e)) => {
                let mut out = Vec::from(&b"Invalid_argument:"[..]);
                out.extend_from_slice(&e);
                p("v05", &out);
            }
            Err(ValidateFailure::Issues(e)) => p("v05", &e),
        }
    }
    p("msg01", &tsp::invalid_tool_input(b"expected string"));
    p("msg02", &tsp::invalid_tool_input(b""));
    p("msg03", &tsp::output_schema_mismatch(b"search", b"expected object"));
    p("msg04", &tsp::output_schema_mismatch(b"a%b\nc", b""));
    p(
        "msg05",
        &tsp::standard_json_schema_error(b"search", b"valibot", b"input"),
    );
    p(
        "msg06",
        &tsp::standard_json_schema_error(b"x", b"effect", b"output"),
    );
    p(
        "msg07",
        &tsp::standard_convert_error(
            b"search",
            b"valibot",
            b"input",
            b"no converter",
        ),
    );
    p("msg08", &tsp::standard_convert_error(b"", b"", b"", b""));

    // strip_schema_key
    pj(
        "sk01",
        &tsp::strip_schema_key(&parse(
            br##"{"$schema":"http://x","type":"object","properties":{"a":{"$schema":"nested"}}}"##,
        )),
    );
    pj("sk02", &tsp::strip_schema_key(&parse(br##"{"type":"object"}"##)));
    pj(
        "sk03",
        &tsp::strip_schema_key(&obj(vec![
            (b"$schema", jstr(b"1")),
            (b"$schema", jstr(b"2")),
            (b"a", num(b"1")),
        ])),
    );
    pj(
        "sk04",
        &tsp::strip_schema_key(&arr(vec![parse(br##"{"$schema":"x"}"##)])),
    );
    pj("sk05", &tsp::strip_schema_key(&jstr(b"$schema")));
    pj("sk06", &tsp::strip_schema_key(&Json::Null));

    // deep nesting
    pi(
        "d01",
        json::to_string(&tsp::gemini(&deep_props(120))).len() as i64,
    );
    pj("d02", &tsp::gemini(&deep_props(8)));
    pi(
        "d03",
        json::to_string(&tsp::moonshot(&deep_props(120))).len() as i64,
    );
    pj("d04", &tsp::moonshot(&deep_props(8)));
    pi(
        "d05",
        json::to_string(&tsp::gemini_node(&deep_arr(200))).len() as i64,
    );
    pi(
        "d06",
        json::to_string(&tsp::cut_loops(&deep_arr(200), b"#", false)).len()
            as i64,
    );
    pj("d07", &tsp::object_root(&deep_props(5)));
    pi(
        "d08",
        json::to_string(&tsp::model_compatibility(
            None,
            None,
            b"gemini",
            &deep_props(60),
        ))
        .len() as i64,
    );
    gm("d09", br##"{"$defs":{"n":{"type":"object","properties":{"next":{"$ref":"#/$defs/n"},"kids":{"type":"array","items":{"$ref":"#/$defs/n"},"minItems":1}},"required":["next","kids"]}},"$ref":"#/$defs/n"}"##);
    ms("d10", br##"{"$defs":{"n":{"type":"object","properties":{"next":{"$ref":"#/$defs/n","description":"drop"}}}},"$ref":"#/$defs/n","title":"drop"}"##);

    // counterexamples beyond the probe
    pj(
        "x01",
        &tsp::cut_loops(
            &obj(vec![
                (b"items", obj(vec![(b"$ref", jstr(b"#"))])),
                (b"minItems", num(b"nan")),
            ]),
            b"#",
            false,
        ),
    );
    pj(
        "x02",
        &tsp::cut_loops(
            &obj(vec![
                (b"items", obj(vec![(b"$ref", jstr(b"#"))])),
                (b"minItems", num(b"inf")),
            ]),
            b"#",
            false,
        ),
    );
    pj(
        "x03",
        &tsp::cut_loops(
            &obj(vec![
                (b"items", obj(vec![(b"$ref", jstr(b"#"))])),
                (b"minItems", num(b"-inf")),
            ]),
            b"#",
            false,
        ),
    );
    pj(
        "x04",
        &tsp::gemini_node(&obj(vec![
            (b"exclusiveMinimum", Json::Bool(true)),
            (b"minimum", num(b"1")),
            (b"minimum", num(b"2")),
        ])),
    );
    mn("x05", br##"{"items":[{"type":"number"}],"prefixItems":[{"type":"string"}]}"##);
    mn("x06", br##"{"enum":[1,null],"prefixItems":[{"type":"string"}],"items":{"type":"number"}}"##);
    pj(
        "x07",
        &tsp::object_root(&obj(vec![(
            b"anyOf",
            arr(vec![obj(vec![
                (b"type", jstr(b"object")),
                (b"type", jstr(b"object")),
            ])]),
        )])),
    );
    pb("x08", tsp::contains_ci(b"A\xc3\x84Z", b"a\xc3\xa4z"));
    mc("x09", Some(b""), None, b"gemini", br##"{"items":[]}"##);
    poj(
        "x10",
        tsp::empty_input_json_schema(&parse(
            br##"{"default":1,"default":2,"not":{"type":"null"}}"##,
        )),
    );
    p(
        "x11",
        &tsp::issue_to_string(&Issue {
            message: Vec::new(),
            path: vec![
                Vec::from(&b"\x08"[..]),
                Vec::from(&b"\x0c"[..]),
                Vec::from(&b"\x0b"[..]),
                Vec::from(&b"\x00"[..]),
            ],
        }),
    );
    gm("x12", br##"{"$defs":{"":{"properties":{"x":{"$ref":"#/$defs/"}},"required":["x"]}}}"##);
    pj(
        "x13",
        &tsp::cut_loops(
            &obj(vec![
                (b"required", arr(vec![jstr(b"a"), jstr(b"a")])),
                (
                    b"properties",
                    obj(vec![(b"a", obj(vec![(b"$ref", jstr(b"#"))]))]),
                ),
                (
                    b"properties",
                    obj(vec![(b"a", obj(vec![(b"$ref", jstr(b"#"))]))]),
                ),
            ]),
            b"#",
            false,
        ),
    );
    mn("x14", br##"{"items":[{"prefixItems":[{"type":"string"}]}]}"##);
    {
        let mut validate =
            |v: &Vec<u8>| -> Result<Vec<u8>, ValidateError> { Ok(v.clone()) };
        match tsp::validate_standard(
            &mut validate,
            &Vec::from(&b"keep"[..]),
        ) {
            Ok(v) => p("x15", &v),
            Err(ValidateFailure::Issues(e)) => {
                let mut out = Vec::from(&b"ERR:"[..]);
                out.extend_from_slice(&e);
                p("x15", &out);
            }
            Err(ValidateFailure::Thrown(e)) => {
                let mut out = Vec::from(&b"ERR:"[..]);
                out.extend_from_slice(&e);
                p("x15", &out);
            }
        }
    }
    {
        let mut validate =
            |_: &Vec<u8>| -> Result<Vec<u8>, ValidateError> {
                Err(ValidateError::Issues(vec![Issue {
                    message: Vec::new(),
                    path: Vec::new(),
                }]))
            };
        match tsp::validate_standard(&mut validate, &Vec::from(&b"x"[..])) {
            Ok(_) => p("x16", b"<ok>"),
            Err(ValidateFailure::Issues(e)) => {
                let mut out = vec![b'['];
                out.extend_from_slice(&e);
                out.push(b']');
                p("x16", &out);
            }
            Err(ValidateFailure::Thrown(e)) => p("x16", &e),
        }
    }
    p(
        "x17",
        &show_entries(&tsp::tools(
            None,
            None,
            b"kimi",
            &[Entry::Namespace(NamespaceEntry {
                name: Vec::from(&b"l1"[..]),
                tools: vec![Entry::Namespace(NamespaceEntry {
                    name: Vec::from(&b"l2"[..]),
                    tools: vec![Entry::Tool(ToolEntry {
                        name: Vec::from(&b"deep"[..]),
                        input_schema: parse(
                            br##"{"properties":{"a":{"enum":[1,null]}}}"##,
                        ),
                    })],
                })],
            })],
        )),
    );
    gn("x18", br##"{"properties":{"a":{}},"required":["a","a","b"]}"##);
    ms("x19", br##"{"$ref":"#/root","$defs":{"root":{"type":"object"}}}"##);
    gm("x20", br##"{"$ref":"#","type":"object","properties":{"a":{"$ref":"#"}},"required":["a"]}"##);
}

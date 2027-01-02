// ai_tool_stream (full) + ai_core parse_partial subset:
// scenario fragment, assumes hex/p/po/pj and crate::json /
// crate::ai_core / crate::ai_tool_stream modules declared.
// Output lines prefixed tst_, mirroring oracle_tst.inc.
pub fn run_tst() {
    use crate::ai_core;
    use crate::ai_tool_stream as tst;
    use crate::json::Json;

    fn tst_pp(allow: i64, input: &[u8]) -> Vec<u8> {
        match ai_core::parse_partial_with_allow(allow, input) {
            Ok(value) => {
                let mut out = Vec::from(&b"Ok "[..]);
                out.extend_from_slice(&crate::json::to_string(&value));
                out
            }
            Err(message) => {
                let mut out = Vec::from(&b"Err "[..]);
                out.extend_from_slice(&message);
                out
            }
        }
    }
    fn tst_state_s(state: &tst::State) -> Vec<u8> {
        let mut parts: Vec<Vec<u8>> = Vec::new();
        for (key, entry) in state {
            parts.push(
                format!(
                    "{}={}/{}/{}/{}",
                    hex(key),
                    hex(&entry.id),
                    hex(&entry.name),
                    hex(&entry.text),
                    entry.provider_executed
                )
                .into_bytes(),
            );
        }
        let mut out = Vec::new();
        for (i, part) in parts.iter().enumerate() {
            if i > 0 {
                out.push(b';');
            }
            out.extend_from_slice(part);
        }
        out
    }
    fn tst_events_s(events: &[tst::Event]) -> Vec<u8> {
        let mut out = Vec::new();
        for (i, event) in events.iter().enumerate() {
            if i > 0 {
                out.push(b'|');
            }
            out.extend_from_slice(&crate::json::to_string(
                &tst::event_to_json(event),
            ));
        }
        out
    }
    fn tst_res_s(
        result: &Result<(tst::State, Vec<tst::Event>), Vec<u8>>,
    ) -> Vec<u8> {
        match result {
            Ok((state, events)) => {
                let mut out = Vec::from(&b"Ok ["[..]);
                out.extend_from_slice(&tst_state_s(state));
                out.extend_from_slice(b"] [");
                out.extend_from_slice(&tst_events_s(events));
                out.push(b']');
                out
            }
            Err(message) => {
                let mut out = Vec::from(&b"Error "[..]);
                out.extend_from_slice(message);
                out
            }
        }
    }
    let tst_partial_cases: Vec<&[u8]> = vec![b"", b"  \x09\x0a", b"\x0b\x0c", b"\x0c", b"{\"a\":1}", b"{\"a\":", b"{\"a\"", b"{\"ab", b"{", b"{\"a\":1,", b"{\"a\":1,\"b\"", b"{\"a\":1,\"a\":2}", b"{\"a\":1,\"a\":", b"{\"a\":{\"b\":[1,2", b"[1,2,", b"[", b"[\"ab", b"\"abc", b"\"ab\\", b"\"ab\\n", b"\"a\\q\"", b"\"a\\q", b"\"a\x01b\"", b"\"a\x01b", b"\"a\\u12", b"\"a\\uzzzz\"", b"\"a\\u0041", b"42", b"1e", b"1e+", b"1.", b"-", b"-1e", b"12x", b"true", b"tru", b"t", b"fals", b"nul", b"Infinity", b"Infinit", b"I", b"-Infinity", b"-Infinit", b"-I", b"NaN", b"Na", b"xyz", b"@", b"{\"a\":@}", b"[@]", b"[1e", b"[1e,2]", b"{\"a\":1e}", b"{\"a\":-}", b"[-", b"{\"a\":1} junk", b"1 2", b"{\"a\" 1}", b"{\"a\":1 \"b\":2}", b"[1 2]", b"{a:1}", b"'abc'", b"{\"a\":1 /*x*/}", b"{\"a\":1,}", b"\xef\xbb\xbf{\"a\":1}", b"  {\"a\" : [ true , null ] }  ", b"[[[[", b"\"ab\\\\", b"\"ab\\\"", b"{\"a\\", b"[tru", b"[Infinit", b"{\"a\":tru}", b"1e5", b"01", b"+1", b".5", b"[1] junk", b"true junk", b"[tru]", b"1E", b"[1E", b"{\"a\":tru", b"{\"a\":1,\"b\":2,\"a\":3,\"c\":", b"{\"a\":1,\"b\":2,\"a\":", b"[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[", b"{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":", b"\"\\ud83d\\ude00", b"\"\\ud83d", b"[true,false,null", b"{\"a\":[1,{\"b\":\"c", b"3.14", b"-0.5e-2", b"[1e999", b"1e999", b"\"a/b\"", b"{\"\":1", b"[]", b"{}", b"[[]", b"{\"a\":{}}", b"nullx", b"truex", b"Infinityx", b"NaNx", b"-Infinityx", b"[nullx]", b"{\"a\":nullx}"];
    let tst_allow_inputs: Vec<&[u8]> = vec![b"\"abc", b"1e", b"[1,", b"{\"a\":", b"nul", b"tru", b"Na", b"Infinit", b"-Infinit", b"[\"ab", b"{\"a\":\"b", b"[1e", b"{\"a\":1e", b"{\"a\":tru", b"{\"a\"", b"[tru", b"{\"a\":1,\"b\""];
    let tst_repair_cases: Vec<&[u8]> = vec![b"{\"a\":1}", b"\"a\\q\"", b"\"a\x01\x1fb\"", b"\"\\u0041\"", b"\"\\u041\"", b"\"\\uzzzz\"", b"\"ab\\", b"a\\qb", b"a\x01b", b"\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"", b"\"a\" \\q \"b\\q\"", b"\"\\u004\"", b"\"\\u0041x\"", b"\"\"", b"\"", b"\\", b"\"\x7f\"", b"\"a\xc3\xa9b\""];
    let tst_partial_input_cases: Vec<&[u8]> = vec![b"", b"  \x09\x0a", b"\x0b\x0c", b"{\"a\":1}", b"{\"a\":", b"[1,2", b"\"ab", b"42", b"1e", b"tru", b"Infinity", b"Inf", b"NaN", b"{\"a\":\"x\\qy\"}", b"@@@", b"-", b"{\"a\":{\"b\":[true", b"[", b"{", b"nul", b"-Inf", b"\"a\x01b", b"{\"a\":1} junk"];
    for (i, s) in tst_partial_cases.iter().enumerate() {
        p(
            &format!("tst_pp_{}", i),
            &tst_pp(ai_core::ALLOW_ALL, s),
        );
    }
    let tst_masks: Vec<(&str, i64)> = vec![
        ("none", 0),
        ("str", ai_core::ALLOW_STR),
        ("num", ai_core::ALLOW_NUM),
        ("arr", ai_core::ALLOW_ARR),
        ("obj", ai_core::ALLOW_OBJ),
        ("null", ai_core::ALLOW_NULL),
        ("bool", ai_core::ALLOW_BOOL),
        ("nan", ai_core::ALLOW_NAN),
        ("infinity", ai_core::ALLOW_INFINITY),
        ("neg_infinity", ai_core::ALLOW_NEG_INFINITY),
        ("inf", ai_core::ALLOW_INF),
        ("special", ai_core::ALLOW_SPECIAL),
        ("atom", ai_core::ALLOW_ATOM),
        ("collection", ai_core::ALLOW_COLLECTION),
        ("all", ai_core::ALLOW_ALL),
        ("all_but_str", ai_core::ALLOW_ALL & !ai_core::ALLOW_STR),
        ("all_but_num", ai_core::ALLOW_ALL & !ai_core::ALLOW_NUM),
        ("all_but_arr", ai_core::ALLOW_ALL & !ai_core::ALLOW_ARR),
        ("all_but_obj", ai_core::ALLOW_ALL & !ai_core::ALLOW_OBJ),
        ("str_obj", ai_core::ALLOW_STR | ai_core::ALLOW_OBJ),
        ("arr_str", ai_core::ALLOW_ARR | ai_core::ALLOW_STR),
    ];
    for (mn, m) in &tst_masks {
        p(
            &format!("tst_allowval_{}", mn),
            format!("{}", m).as_bytes(),
        );
        for (i, s) in tst_allow_inputs.iter().enumerate() {
            p(&format!("tst_allow_{}_{}", mn, i), &tst_pp(*m, s));
        }
    }
    for (i, s) in tst_repair_cases.iter().enumerate() {
        p(
            &format!("tst_repair_{}", i),
            &ai_core::repair_json(s),
        );
    }
    let tst_events: Vec<tst::Event> = vec![
        tst::Event::InputStart {
            id: Vec::from(&b"i1"[..]),
            name: Vec::from(&b"read"[..]),
        },
        tst::Event::InputDelta {
            id: Vec::from(&b"i\x01"[..]),
            name: Vec::from(&b"re\"ad"[..]),
            text: Vec::from(&b"{\"a\""[..]),
            input: Json::Object(vec![(
                Vec::from(&b"a"[..]),
                Json::Array(vec![Json::Number(Vec::from(&b"1.50"[..]))]),
            )]),
        },
        tst::Event::InputEnd {
            id: Vec::new(),
            name: Vec::new(),
        },
        tst::Event::InputError {
            id: Vec::from(&b"i1"[..]),
            name: Vec::from(&b"read"[..]),
            raw: Vec::from(&b"{bad\xff"[..]),
        },
        tst::Event::Call {
            id: Vec::from(&b"i1"[..]),
            name: Vec::from(&b"read"[..]),
            input: Json::Object(vec![(
                Vec::from(&b"a"[..]),
                Json::Number(Vec::from(&b"1"[..])),
            )]),
            provider_executed: false,
        },
        tst::Event::Call {
            id: Vec::from(&b"i1"[..]),
            name: Vec::from(&b"read"[..]),
            input: Json::Object(Vec::new()),
            provider_executed: true,
        },
        tst::Event::Call {
            id: Vec::from(&b"i2"[..]),
            name: Vec::from(&b"w"[..]),
            input: Json::String(Vec::from(&b"scalar"[..])),
            provider_executed: true,
        },
    ];
    for (i, event) in tst_events.iter().enumerate() {
        pj(
            &format!("tst_ev_{}", i),
            &tst::event_to_json(event),
        );
    }
    for (i, s) in tst_partial_input_cases.iter().enumerate() {
        pj(
            &format!("tst_partial_input_{}", i),
            &tst::partial_input(s),
        );
    }
    let tst_st0 = tst::empty();
    let tst_st1 = tst::start(tst_st0.clone(), b"k1", b"i1", b"read", b"", false);
    let tst_st2 = tst::start(
        tst_st1.clone(),
        b"k2",
        b"i2",
        b"write",
        b"{\"x\"",
        false,
    );
    let tst_st3 = tst::start(
        tst_st2.clone(),
        b"k1",
        b"i1b",
        b"read2",
        b"{}",
        true,
    );
    p("tst_start_0", &tst_state_s(&tst_st0));
    p("tst_start_1", &tst_state_s(&tst_st1));
    p("tst_start_2", &tst_state_s(&tst_st2));
    p("tst_start_3", &tst_state_s(&tst_st3));
    let tst_dup: tst::State = vec![
        (
            Vec::from(&b"k"[..]),
            tst::Entry {
                id: Vec::from(&b"a"[..]),
                name: Vec::from(&b"n1"[..]),
                text: Vec::from(&b"1"[..]),
                provider_executed: false,
            },
        ),
        (
            Vec::from(&b"k"[..]),
            tst::Entry {
                id: Vec::from(&b"b"[..]),
                name: Vec::from(&b"n2"[..]),
                text: Vec::from(&b"2"[..]),
                provider_executed: true,
            },
        ),
        (
            Vec::from(&b"z"[..]),
            tst::Entry {
                id: Vec::from(&b"c"[..]),
                name: Vec::from(&b"n3"[..]),
                text: Vec::from(&b"3"[..]),
                provider_executed: false,
            },
        ),
    ];
    p(
        "tst_replace_dup",
        &tst_state_s(&tst::replace(
            tst_dup.clone(),
            b"k",
            tst::Entry {
                id: Vec::from(&b"x"[..]),
                name: Vec::from(&b"nx"[..]),
                text: Vec::from(&b"9"[..]),
                provider_executed: false,
            },
        )),
    );
    p(
        "tst_replace_new",
        &tst_state_s(&tst::replace(
            tst_dup.clone(),
            b"new",
            tst::Entry {
                id: Vec::from(&b"x"[..]),
                name: Vec::from(&b"nx"[..]),
                text: Vec::from(&b"9"[..]),
                provider_executed: true,
            },
        )),
    );
    fn tst_delta(
        id: Option<&[u8]>,
        name: Option<&[u8]>,
        text: &[u8],
    ) -> tst::Delta {
        tst::Delta {
            id: id.map(|v| Vec::from(v)),
            name: name.map(|v| Vec::from(v)),
            text: Vec::from(text),
        }
    }
    p(
        "tst_aos_new",
        &tst_res_s(&tst::append_or_start(
            tst_st3.clone(),
            b"k3",
            &tst_delta(Some(b"i3"), Some(b"edit"), b"{\"p\":"),
            Vec::from(&b"MISS"[..]),
        )),
    );
    p(
        "tst_aos_new_full",
        &tst_res_s(&tst::append_or_start(
            tst_st3.clone(),
            b"k3",
            &tst_delta(Some(b"i3"), Some(b"edit"), b"{\"p\":1}"),
            Vec::from(&b"MISS"[..]),
        )),
    );
    p(
        "tst_aos_existing",
        &tst_res_s(&tst::append_or_start(
            tst_st3.clone(),
            b"k2",
            &tst_delta(Some(b"ZZ"), Some(b"ZZ"), b"1}"),
            Vec::from(&b"MISS"[..]),
        )),
    );
    p(
        "tst_aos_existing_noident",
        &tst_res_s(&tst::append_or_start(
            tst_st3.clone(),
            b"k2",
            &tst_delta(None, None, b"1}"),
            Vec::from(&b"MISS"[..]),
        )),
    );
    p(
        "tst_aos_dup_first",
        &tst_res_s(&tst::append_or_start(
            tst_dup.clone(),
            b"k",
            &tst_delta(None, None, b"!"),
            Vec::from(&b"MISS"[..]),
        )),
    );
    let tst_missing_deltas: Vec<tst::Delta> = vec![
        tst_delta(None, Some(b"n"), b"x"),
        tst_delta(Some(b"i"), None, b"x"),
        tst_delta(None, None, b"x"),
        tst_delta(Some(b""), Some(b"n"), b"x"),
        tst_delta(Some(b"i"), Some(b""), b"x"),
        tst_delta(Some(b""), Some(b""), b""),
    ];
    for (i, delta) in tst_missing_deltas.iter().enumerate() {
        p(
            &format!("tst_aos_missing_{}", i),
            &tst_res_s(&tst::append_or_start(
                tst_st3.clone(),
                b"new",
                delta,
                Vec::from(&b"MISS"[..]),
            )),
        );
    }
    p(
        "tst_aos_missing_int",
        &match tst::append_or_start(
            tst_st3.clone(),
            b"new",
            &tst_delta(None, None, b"x"),
            42i64,
        ) {
            Ok(_) => Vec::from(&b"Ok"[..]),
            Err(n) => format!("Error {}", n).into_bytes(),
        },
    );
    p(
        "tst_ae_missing",
        &tst_res_s(&tst::append_existing(
            tst_st3.clone(),
            b"nope",
            b"x",
            Vec::from(&b"MISS2"[..]),
        )),
    );
    p(
        "tst_ae_ok",
        &tst_res_s(&tst::append_existing(
            tst_st3.clone(),
            b"k2",
            b"1}",
            Vec::from(&b"MISS2"[..]),
        )),
    );
    p(
        "tst_ae_empty_text",
        &tst_res_s(&tst::append_existing(
            tst_st3.clone(),
            b"k2",
            b"",
            Vec::from(&b"MISS2"[..]),
        )),
    );
    fn tst_mk(
        entries: Vec<(&[u8], &[u8], &[u8], &[u8], bool)>,
    ) -> tst::State {
        let mut state = tst::empty();
        for (key, id, name, text, provider_executed) in entries {
            state = tst::start(state, key, id, name, text, provider_executed);
        }
        state
    }
    fn tst_fin(
        label: &str,
        state: tst::State,
        key: &[u8],
        final_input: Option<&[u8]>,
    ) {
        p(
            label,
            &tst_res_s(&tst::finish(state, key, final_input)),
        );
    }
    tst_fin(
        "tst_fin_ok",
        tst_mk(vec![
            (b"a", b"i1", b"read", b"{\"x\":1}", false),
            (b"b", b"i2", b"w", b"{}", false),
        ]),
        b"a",
        None,
    );
    tst_fin(
        "tst_fin_middle",
        tst_mk(vec![
            (b"a", b"i1", b"read", b"{}", false),
            (b"b", b"i2", b"write", b"{\"x\":2}", false),
            (b"c", b"i3", b"edit", b"{}", false),
        ]),
        b"b",
        None,
    );
    tst_fin(
        "tst_fin_final_override",
        tst_mk(vec![(b"a", b"i1", b"read", b"{\"x\":", false)]),
        b"a",
        Some(b"{\"y\":2}"),
    );
    tst_fin(
        "tst_fin_final_empty",
        tst_mk(vec![(b"a", b"i1", b"read", b"{\"x\":1}", false)]),
        b"a",
        Some(b""),
    );
    tst_fin(
        "tst_fin_final_blank",
        tst_mk(vec![(b"a", b"i1", b"read", b"{\"x\":1}", false)]),
        b"a",
        Some(b" \x0c "),
    );
    tst_fin(
        "tst_fin_final_vt",
        tst_mk(vec![(b"a", b"i1", b"read", b"{\"x\":1}", false)]),
        b"a",
        Some(b" \x0b "),
    );
    tst_fin(
        "tst_fin_empty_text",
        tst_mk(vec![(b"a", b"i1", b"read", b"", false)]),
        b"a",
        None,
    );
    tst_fin(
        "tst_fin_bad_local",
        tst_mk(vec![(b"a", b"i1", b"read", b"{bad", false)]),
        b"a",
        None,
    );
    tst_fin(
        "tst_fin_bad_prov",
        tst_mk(vec![(b"a", b"i1", b"read", b"{bad", true)]),
        b"a",
        None,
    );
    tst_fin(
        "tst_fin_bad_final_prov",
        tst_mk(vec![(b"a", b"i1", b"read", b"{}", true)]),
        b"a",
        Some(b"nope"),
    );
    tst_fin(
        "tst_fin_bad_final_local",
        tst_mk(vec![(b"a", b"i1", b"read", b"{}", false)]),
        b"a",
        Some(b"nope"),
    );
    tst_fin(
        "tst_fin_missing",
        tst_mk(vec![(b"a", b"i1", b"read", b"{}", false)]),
        b"zz",
        None,
    );
    tst_fin("tst_fin_missing_empty", tst::empty(), b"zz", None);
    tst_fin(
        "tst_fin_scalar",
        tst_mk(vec![(b"a", b"i1", b"read", b"42", false)]),
        b"a",
        None,
    );
    tst_fin(
        "tst_fin_jsonc",
        tst_mk(vec![(b"a", b"i1", b"read", b"{\"x\":1,}", false)]),
        b"a",
        None,
    );
    tst_fin("tst_fin_dup", tst_dup.clone(), b"k", None);
    p(
        "tst_fin_entry_direct",
        &match tst::finish_entry(
            &tst::Entry {
                id: Vec::from(&b"i9"[..]),
                name: Vec::from(&b"tool"[..]),
                text: Vec::from(&b"[1,2]"[..]),
                provider_executed: true,
            },
            None,
        ) {
            Ok(events) => {
                let mut out = Vec::from(&b"Ok ["[..]);
                out.extend_from_slice(&tst_events_s(&events));
                out.push(b']');
                out
            }
            Err(message) => {
                let mut out = Vec::from(&b"Error "[..]);
                out.extend_from_slice(&message);
                out
            }
        },
    );
    fn tst_fall(label: &str, state: tst::State) {
        p(label, &tst_res_s(&tst::finish_all(state)));
    }
    tst_fall("tst_fall_empty", tst::empty());
    tst_fall(
        "tst_fall_order",
        tst_mk(vec![
            (b"a", b"i1", b"read", b"{\"x\":1}", false),
            (b"b", b"i2", b"write", b"{bad", false),
            (b"c", b"i3", b"edit", b"{}", true),
        ]),
    );
    tst_fall(
        "tst_fall_prov_bad",
        tst_mk(vec![
            (b"a", b"i1", b"read", b"{}", false),
            (b"b", b"i2", b"write", b"{bad", true),
            (b"c", b"i3", b"edit", b"{}", false),
        ]),
    );
    tst_fall(
        "tst_fall_prov_bad_first",
        tst_mk(vec![
            (b"a", b"i1", b"read", b"{bad", true),
            (b"b", b"i2", b"w", b"{}", false),
        ]),
    );
    tst_fall(
        "tst_fall_all_local_bad",
        tst_mk(vec![
            (b"a", b"i1", b"read", b"{bad", false),
            (b"b", b"i2", b"w", b"nope", false),
        ]),
    );
    tst_fall("tst_fall_dup", tst_dup);
}

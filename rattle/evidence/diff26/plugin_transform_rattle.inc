// Differential scenario: plugin_transform (slice 26).
// Mirror of plugin_transform_oracle.inc, same labels in
// the same order. Assumes the driver head declares
// pub mod json / plugin_transform /
// plugin_transform_state and provides p(label, &[u8])
// (hex), pi(label, i64), pb(label, bool). Every string /
// JSON output goes through p (hex). The Err channel
// prints ERR:<payload>; a Result<Json, Vec<u8>> prints
// OK:<to_string> or ERRSTR:<message>. Duplicate-key and
// non-UTF-8 inputs are constructed directly; other JSON
// inputs are parsed from the same text on both sides.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

use crate::json::Json;

fn pt_v(bytes: &[u8]) -> Vec<u8> {
    Vec::from(bytes)
}

fn pt_cat(parts: &[&[u8]]) -> Vec<u8> {
    let mut out = Vec::new();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn pt_o(fields: Vec<(Vec<u8>, Json)>) -> Json {
    Json::Object(fields)
}

fn pt_kv(key: &[u8], value: Json) -> (Vec<u8>, Json) {
    (pt_v(key), value)
}

fn pt_s(bytes: &[u8]) -> Json {
    Json::String(pt_v(bytes))
}

fn pt_n(bytes: &[u8]) -> Json {
    Json::Number(pt_v(bytes))
}

fn pt_a(items: Vec<Json>) -> Json {
    Json::Array(items)
}

fn pt_j(text: &[u8]) -> Json {
    crate::json::parse(text).unwrap()
}

fn pt_pj(label: &str, value: &Json) {
    p(label, &crate::json::to_string(value));
}

fn pt_pjo(label: &str, value: &Option<Json>) {
    match value {
        None => p(label, b"None"),
        Some(value) => p(label, &pt_cat(&[b"Some:", &crate::json::to_string(value)])),
    }
}

fn pt_pso(label: &str, value: &Option<Vec<u8>>) {
    match value {
        None => p(label, b"None"),
        Some(s) => p(label, &pt_cat(&[b"Some:", s])),
    }
}

fn pt_pjl(label: &str, values: &[Json]) {
    pt_pj(label, &Json::Array(Vec::from(values)));
}

fn pt_pss(label: &str, values: &[Vec<u8>]) {
    let mut out = Vec::new();
    for (i, value) in values.iter().enumerate() {
        if i > 0 {
            out.push(b',');
        }
        out.extend_from_slice(value);
    }
    p(label, &out);
}

fn pt_pairs(label: &str, pairs: &[(Vec<u8>, Json)]) {
    pt_pj(label, &Json::Object(Vec::from(pairs)));
}

fn pt_record_json(record: &plugin_transform::ProviderRecord) -> Json {
    let mut fields = vec![
        pt_kv(b"provider", record.provider.clone()),
        pt_kv(b"models", Json::Object(record.models.clone())),
    ];
    if let Some(connection) = &record.source_connection {
        fields.push(pt_kv(b"sourceConnection", connection.clone()));
    }
    Json::Object(fields)
}

fn pt_prec(label: &str, record: &plugin_transform::ProviderRecord) {
    pt_pj(label, &pt_record_json(record));
}

fn pt_preco(label: &str, record: &Option<plugin_transform::ProviderRecord>) {
    match record {
        None => p(label, b"None"),
        Some(record) => p(
            label,
            &pt_cat(&[b"Some:", &crate::json::to_string(&pt_record_json(record))]),
        ),
    }
}

fn pt_pprov(label: &str, state: &plugin_transform::ProviderState) {
    pt_pj(
        label,
        &Json::Object(
            state
                .iter()
                .map(|(id, record)| (id.clone(), pt_record_json(record)))
                .collect(),
        ),
    );
}

fn pt_agent_json(state: &plugin_transform::AgentState) -> Json {
    pt_o(vec![
        pt_kv(b"agents", Json::Object(state.agents.clone())),
        pt_kv(
            b"default",
            match &state.default {
                Some(d) => Json::String(d.clone()),
                None => Json::Null,
            },
        ),
    ])
}

fn pt_pagent(label: &str, state: &plugin_transform::AgentState) {
    pt_pj(label, &pt_agent_json(state));
}

fn pt_model_json(state: &plugin_transform::ModelState) -> Json {
    pt_o(vec![
        pt_kv(
            b"models",
            Json::Object(
                state
                    .models
                    .iter()
                    .map(|(id, models)| (id.clone(), Json::Object(models.clone())))
                    .collect(),
            ),
        ),
        pt_kv(
            b"defaultModel",
            match &state.default_model {
                Some((pid, mid)) => pt_o(vec![
                    pt_kv(b"providerID", Json::String(pid.clone())),
                    pt_kv(b"modelID", Json::String(mid.clone())),
                ]),
                None => Json::Null,
            },
        ),
        pt_kv(
            b"providers",
            Json::Object(
                state
                    .providers
                    .iter()
                    .map(|(id, record)| (id.clone(), pt_record_json(record)))
                    .collect(),
            ),
        ),
    ])
}

fn pt_pmodel(label: &str, state: &plugin_transform::ModelState) {
    pt_pj(label, &pt_model_json(state));
}

fn pt_pdm(label: &str, value: &Option<(Vec<u8>, Vec<u8>)>) {
    match value {
        None => p(label, b"None"),
        Some((pid, mid)) => p(label, &pt_cat(&[b"Some:", pid, b"/", mid])),
    }
}

fn pt_try(label: &str, result: Result<(), Vec<u8>>) {
    match result {
        Ok(()) => p(label, b"OK"),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_res(label: &str, result: &Result<Json, Vec<u8>>) {
    match result {
        Ok(value) => p(label, &pt_cat(&[b"OK:", &crate::json::to_string(value)])),
        Err(msg) => p(label, &pt_cat(&[b"ERRSTR:", msg])),
    }
}

fn pt_client_res(label: &str, result: plugin_transform::ClientResult) {
    match result {
        Ok(inner) => pt_res(label, &inner),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_ok_json(label: &str, value: &Json) {
    p(label, &pt_cat(&[b"OK:", &crate::json::to_string(value)]));
}

fn pt_reg_agents(label: &str, registry: &plugin_transform::DomainRegistry) {
    match plugin_transform::registry_agents(registry) {
        Ok(state) => pt_ok_json(label, &pt_agent_json(&state)),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_reg_commands(label: &str, registry: &plugin_transform::DomainRegistry) {
    match plugin_transform::registry_commands(registry) {
        Ok(state) => pt_ok_json(label, &Json::Object(state)),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_reg_skills(label: &str, registry: &plugin_transform::DomainRegistry) {
    match plugin_transform::registry_skills(registry) {
        Ok(state) => pt_ok_json(label, &Json::Object(state)),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_reg_providers(label: &str, registry: &plugin_transform::DomainRegistry) {
    match plugin_transform::registry_providers(registry) {
        Ok(state) => pt_ok_json(
            label,
            &Json::Object(
                state
                    .iter()
                    .map(|(id, record)| (id.clone(), pt_record_json(record)))
                    .collect(),
            ),
        ),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_reg_models(label: &str, registry: &plugin_transform::DomainRegistry) {
    match plugin_transform::registry_models(registry) {
        Ok(state) => pt_ok_json(label, &pt_model_json(&state)),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_reg_seed(label: &str, registry: &plugin_transform::DomainRegistry) {
    match plugin_transform::registry_seed_json(registry) {
        Ok(value) => pt_ok_json(label, &value),
        Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
    }
}

fn pt_print_registry(label: &str, registry: &plugin_transform::DomainRegistry) {
    pt_reg_agents(&format!("{}.agents", label), registry);
    pt_reg_commands(&format!("{}.commands", label), registry);
    pt_reg_skills(&format!("{}.skills", label), registry);
    pt_reg_providers(&format!("{}.providers", label), registry);
    pt_reg_models(&format!("{}.models", label), registry);
    pt_pss(
        &format!("{}.events", label),
        &plugin_transform::registry_events(registry),
    );
}

fn pt_full_seed() -> Json {
    pt_j(br#"{"agent":{"agents":{"build":{"id":"build"},"plan":{"id":"plan","mode":"primary"}},"default":"plan"},"command":{"c1":{"name":"c1","description":"d1","extra":"seed-kept"}},"skill":{"s1":{"id":"s1"}},"provider":{"p1":{"provider":{"id":"p1"},"models":{"m1":{"id":"m1"}},"sourceConnection":{"kind":"oauth"}},"p2":{"provider":{"id":"p2"},"models":{}}},"model":{"models":{"p1":{"m1":{"id":"m1","providerID":"p1"}}},"defaultModel":{"providerID":"p1","modelID":"m1"},"providers":{"bogus":{"provider":{"id":"bogus"}}}}}"#)
}

fn pt_upd_const(value: Json) -> plugin_transform::UpdateFn {
    Rc::new(move |_: &Json| Ok(value.clone()))
}

fn pt_upd_id() -> plugin_transform::UpdateFn {
    Rc::new(|current: &Json| Ok(current.clone()))
}

fn pt_upd_fail(msg: &'static [u8]) -> plugin_transform::UpdateFn {
    Rc::new(move |_: &Json| Err(pt_v(msg)))
}

fn plugin_transform_run() {
    // ---- field / string_field / set_field / clone ----
    let dup = pt_o(vec![
        pt_kv(b"a", pt_n(b"1")),
        pt_kv(b"a", pt_n(b"2")),
        pt_kv(b"b", pt_n(b"3")),
    ]);
    pt_pjo("fld01", &plugin_transform::field(b"a", &dup));
    pt_pjo("fld02", &plugin_transform::field(b"b", &dup));
    pt_pjo("fld03", &plugin_transform::field(b"z", &dup));
    pt_pjo(
        "fld04",
        &plugin_transform::field(b"a", &pt_a(vec![pt_o(vec![pt_kv(b"a", pt_n(b"1"))])])),
    );
    pt_pjo("fld05", &plugin_transform::field(b"a", &pt_s(b"a")));
    pt_pjo("fld06", &plugin_transform::field(b"a", &Json::Null));
    pt_pjo("fld07", &plugin_transform::field(b"a", &pt_n(b"1")));
    pt_pjo("fld08", &plugin_transform::field(b"a", &Json::Bool(true)));
    pt_pso(
        "fld09",
        &plugin_transform::string_field(
            b"a",
            &pt_o(vec![pt_kv(b"a", pt_s(b"first")), pt_kv(b"a", pt_s(b"second"))]),
        ),
    );
    pt_pso(
        "fld10",
        &plugin_transform::string_field(
            b"a",
            &pt_o(vec![pt_kv(b"a", pt_n(b"1")), pt_kv(b"a", pt_s(b"second"))]),
        ),
    );
    pt_pso(
        "fld11",
        &plugin_transform::string_field(b"a", &pt_o(vec![pt_kv(b"a", Json::Null)])),
    );
    pt_pso("fld12", &plugin_transform::string_field(b"a", &pt_a(vec![])));
    pt_pso("fld13", &plugin_transform::string_field(b"a", &pt_o(vec![])));
    pt_pj(
        "fld14",
        &plugin_transform::set_field(
            b"a",
            pt_n(b"9"),
            pt_o(vec![
                pt_kv(b"b", pt_n(b"1")),
                pt_kv(b"a", pt_n(b"2")),
                pt_kv(b"c", pt_n(b"3")),
                pt_kv(b"a", pt_n(b"4")),
            ]),
        ),
    );
    pt_pj(
        "fld15",
        &plugin_transform::set_field(b"z", pt_n(b"9"), pt_j(br#"{"b":1,"c":2}"#)),
    );
    pt_pj(
        "fld16",
        &plugin_transform::set_field(b"z", pt_n(b"9"), pt_o(vec![])),
    );
    pt_pj(
        "fld17",
        &plugin_transform::set_field(b"a", pt_n(b"9"), pt_a(vec![pt_n(b"1")])),
    );
    pt_pj(
        "fld18",
        &plugin_transform::set_field(b"a", pt_n(b"9"), pt_s(b"x")),
    );
    pt_pj(
        "fld19",
        &plugin_transform::set_field(b"a", pt_n(b"9"), pt_n(b"1")),
    );
    pt_pj(
        "fld20",
        &plugin_transform::set_field(b"a", pt_n(b"9"), Json::Null),
    );
    pt_pj(
        "fld21",
        &plugin_transform::set_field(b"a", pt_n(b"9"), Json::Bool(true)),
    );
    pt_pj("cln01", &plugin_transform::clone_json(&dup));
    pt_pj(
        "cln02",
        &plugin_transform::clone_json(&pt_o(vec![
            pt_kv(
                b"x",
                pt_o(vec![
                    pt_kv(b"k", pt_n(b"1")),
                    pt_kv(b"y", pt_n(b"0")),
                    pt_kv(b"k", pt_n(b"2")),
                ]),
            ),
            pt_kv(b"x", pt_s(b"last")),
        ])),
    );
    pt_pj(
        "cln03",
        &plugin_transform::clone_json(&pt_a(vec![pt_o(vec![
            pt_kv(b"k", pt_n(b"1")),
            pt_kv(b"k", pt_n(b"2")),
        ])])),
    );
    pt_pj("cln04", &plugin_transform::clone_json(&pt_n(b"1.50e+03")));
    pt_pj("cln05", &plugin_transform::clone_json(&pt_n(b"-0")));
    pt_pj("cln06", &plugin_transform::clone_json(&pt_n(b"1E-9")));
    pt_pj("cln07", &plugin_transform::clone_json(&pt_n(b"0.1000")));
    pt_pj("cln08", &plugin_transform::clone_json(&pt_n(b"01")));
    pt_pj("cln09", &plugin_transform::clone_json(&pt_n(b"abc")));
    // Oracle pin cln10 is physical identity of the fallback;
    // the Rattle clone returns an equal copy.
    let bad = pt_n(b"abc");
    pb(
        "cln10",
        crate::json::to_string(&plugin_transform::clone_json(&bad)) == crate::json::to_string(&bad),
    );
    pt_pj("cln11", &plugin_transform::clone_json(&pt_n(b"")));
    pt_pj(
        "cln12",
        &pt_a(vec![
            plugin_transform::clone_json(&Json::Null),
            plugin_transform::clone_json(&Json::Bool(false)),
            plugin_transform::clone_json(&pt_s(b"s")),
        ]),
    );
    let escaped = pt_j(br#""\u0041\/\u00e9\ud83d\ude00\n\t""#);
    pt_pj("cln13", &escaped);
    pt_pj("cln14", &plugin_transform::clone_json(&escaped));
    pt_pj(
        "cln15",
        &plugin_transform::clone_json(&pt_s(
            b"a\nb\tc\rd\x08e\x0cf\x01g\x1fh\x7fi\"j\\k/l",
        )),
    );
    pt_pj(
        "cln16",
        &plugin_transform::clone_json(&pt_s(b"\\u0041")),
    );
    let non_utf8 = pt_s(b"\xff\xfe\x80abc\xc3\x28\xe2\x82");
    pt_pj("cln17", &non_utf8);
    pt_pj("cln18", &plugin_transform::clone_json(&non_utf8));
    pb(
        "cln19",
        crate::json::to_string(&plugin_transform::clone_json(&non_utf8))
            == crate::json::to_string(&non_utf8),
    );
    pt_pj(
        "cln20",
        &plugin_transform::clone_json(&pt_o(vec![
            pt_kv(b"\xffkey", pt_n(b"1")),
            pt_kv(b"\xffkey", pt_n(b"2")),
        ])),
    );
    pt_pj(
        "cln21",
        &plugin_transform::clone_json(&pt_s(b"\xc3\xa9\xf0\x9f\x98\x80")),
    );
    pt_pj(
        "cln22",
        &plugin_transform::clone_json(&pt_j(br#"{"a":[1,{"b":2}],"c":null}"#)),
    );
    // ---- agent editor ----
    let (editor, get) = plugin_transform::agent_editor(plugin_transform::AgentState {
        agents: vec![
            (
                pt_v(b"a"),
                pt_o(vec![
                    pt_kv(b"id", pt_s(b"a")),
                    pt_kv(b"v", pt_n(b"1")),
                    pt_kv(b"v", pt_n(b"2")),
                ]),
            ),
            (pt_v(b"b"), pt_j(br#"{"id":"b"}"#)),
            (pt_v(b"a"), pt_j(br#"{"id":"a2","v":3}"#)),
        ],
        default: Some(pt_v(b"b")),
    });
    pt_pjl("agt01", &(editor.list)());
    pt_pjo("agt02", &(editor.get)(b"a"));
    pt_pjo("agt03", &(editor.get)(b"z"));
    let seen = Rc::new(RefCell::new(Json::Null));
    let calls = Rc::new(Cell::new(0i64));
    let seen2 = seen.clone();
    let calls2 = calls.clone();
    let _ = (editor.update)(
            b"a",
            Rc::new(move |current: &Json| {
                calls2.set(calls2.get() + 1);
                *seen2.borrow_mut() = current.clone();
                Ok(pt_o(vec![
                    pt_kv(b"id", pt_s(b"WRONG")),
                    pt_kv(b"x", pt_n(b"1")),
                    pt_kv(b"id", pt_s(b"also-wrong")),
                ]))
            }),
        );
    pt_pj("agt04", &seen.borrow());
    pi("agt05", calls.get());
    pt_pagent("agt06", &get());
    let seen2 = seen.clone();
    let _ = (editor.update)(
            b"c",
            Rc::new(move |current: &Json| {
                *seen2.borrow_mut() = current.clone();
                Ok(pt_j(br#"{"name":"see","id":"WRONG"}"#))
            }),
        );
    pt_pj("agt07", &seen.borrow());
    pt_pagent("agt08", &get());
    let _ = (editor.update)(b"d", pt_upd_const(pt_s(b"not-object")));
    let _ = (editor.update)(b"e", pt_upd_const(pt_a(vec![pt_n(b"1")])));
    let _ = (editor.update)(b"b", pt_upd_const(Json::Null));
    pt_pagent("agt09", &get());
    pt_pjo("agt10", &(editor.get)(b"b"));
    (editor.default)(Some(pt_v(b"no-such-agent")));
    pt_pagent("agt11", &get());
    (editor.default)(None);
    pt_pagent("agt12", &get());
    (editor.remove)(b"a");
    pt_pagent("agt13", &get());
    (editor.remove)(b"missing");
    pt_pagent("agt14", &get());
    pt_try("agt15", (editor.update)(b"new", pt_upd_fail(b"agent-boom")));
    pt_pagent("agt16", &get());
    pt_pjl("agt17", &(editor.list)());
    pt_pagent("agt18", &plugin_transform::empty_agents());
    // ---- selectable / selected_default / list_sorted ----
    pb("sel01", plugin_transform::selectable(&pt_o(vec![])));
    pb("sel02", plugin_transform::selectable(&pt_j(br#"{"mode":"primary"}"#)));
    pb("sel03", plugin_transform::selectable(&pt_j(br#"{"mode":"subagent"}"#)));
    pb("sel04", plugin_transform::selectable(&pt_j(br#"{"mode":"Subagent"}"#)));
    pb("sel05", plugin_transform::selectable(&pt_j(br#"{"mode":1}"#)));
    pb(
        "sel06",
        plugin_transform::selectable(&pt_o(vec![
            pt_kv(b"mode", pt_s(b"subagent")),
            pt_kv(b"mode", pt_s(b"primary")),
        ])),
    );
    pb(
        "sel07",
        plugin_transform::selectable(&pt_o(vec![
            pt_kv(b"mode", pt_s(b"primary")),
            pt_kv(b"mode", pt_s(b"subagent")),
        ])),
    );
    pb("sel08", plugin_transform::selectable(&pt_j(br#"{"hidden":true}"#)));
    pb("sel09", plugin_transform::selectable(&pt_j(br#"{"hidden":false}"#)));
    pb("sel10", plugin_transform::selectable(&pt_j(br#"{"hidden":"true"}"#)));
    pb("sel11", plugin_transform::selectable(&pt_j(br#"{"hidden":1}"#)));
    pb("sel12", plugin_transform::selectable(&pt_j(br#"{"hidden":null}"#)));
    pb(
        "sel13",
        plugin_transform::selectable(&pt_o(vec![
            pt_kv(b"hidden", Json::Bool(true)),
            pt_kv(b"hidden", Json::Bool(false)),
        ])),
    );
    pb("sel14", plugin_transform::selectable(&pt_s(b"x")));
    pb("sel15", plugin_transform::selectable(&Json::Null));
    pb("sel16", plugin_transform::selectable(&pt_a(vec![])));
    fn pt_agent(id: &[u8], fields: Vec<(Vec<u8>, Json)>) -> (Vec<u8>, Json) {
        let mut all = vec![pt_kv(b"id", pt_s(id))];
        all.extend(fields);
        (pt_v(id), pt_o(all))
    }
    fn pt_state(
        agents: Vec<(Vec<u8>, Json)>,
        default: Option<&[u8]>,
    ) -> plugin_transform::AgentState {
        plugin_transform::AgentState {
            agents,
            default: default.map(pt_v),
        }
    }
    let build = pt_agent(b"build", vec![]);
    let plan = pt_agent(b"plan", vec![]);
    let sub = pt_agent(b"sub", vec![pt_kv(b"mode", pt_s(b"subagent"))]);
    let hid = pt_agent(b"hid", vec![pt_kv(b"hidden", Json::Bool(true))]);
    pt_pjo(
        "sel17",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![build.clone(), plan.clone()],
            Some(b"plan"),
        )),
    );
    pt_pjo(
        "sel18",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![sub.clone(), build.clone()],
            Some(b"sub"),
        )),
    );
    pt_pjo(
        "sel19",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![hid.clone(), build.clone()],
            Some(b"hid"),
        )),
    );
    pt_pjo(
        "sel20",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![plan.clone(), build.clone()],
            Some(b"ghost"),
        )),
    );
    pt_pjo(
        "sel21",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![plan.clone(), build.clone()],
            None,
        )),
    );
    pt_pjo(
        "sel22",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![
                pt_agent(b"build", vec![pt_kv(b"mode", pt_s(b"subagent"))]),
                sub.clone(),
                plan.clone(),
            ],
            None,
        )),
    );
    pt_pjo(
        "sel23",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![
                pt_agent(b"build", vec![pt_kv(b"hidden", Json::Bool(true))]),
                hid.clone(),
                plan.clone(),
            ],
            None,
        )),
    );
    pt_pjo(
        "sel24",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![sub.clone(), hid.clone()],
            Some(b"sub"),
        )),
    );
    pt_pjo(
        "sel25",
        &plugin_transform::agent_selected_default(&pt_state(vec![], Some(b"build"))),
    );
    pt_pjo(
        "sel26",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![
                pt_agent(b"x", vec![pt_kv(b"mode", pt_s(b"subagent"))]),
                pt_agent(b"x", vec![]),
                build.clone(),
            ],
            Some(b"x"),
        )),
    );
    pt_pjo(
        "sel27",
        &plugin_transform::agent_selected_default(&pt_state(
            vec![
                plan.clone(),
                pt_agent(b"build", vec![pt_kv(b"hidden", Json::Bool(true))]),
            ],
            Some(b"build"),
        )),
    );
    pt_pjl(
        "sel28",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![plan.clone(), build.clone(), sub.clone()],
            None,
        )),
    );
    pt_pjl(
        "sel29",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![build.clone(), plan.clone(), sub.clone()],
            Some(b"plan"),
        )),
    );
    pt_pjl(
        "sel30",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![sub.clone(), hid.clone()],
            None,
        )),
    );
    pt_pjl(
        "sel31",
        &plugin_transform::agent_list_sorted(&pt_state(vec![], None)),
    );
    pt_pjl(
        "sel32",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![
                (pt_v(b"build"), pt_j(br#"{"mode":"primary"}"#)),
                (pt_v(b"noid"), pt_j(br#"{"mode":"primary"}"#)),
                plan.clone(),
                (pt_v(b"raw"), pt_s(b"not-object")),
            ],
            None,
        )),
    );
    pt_pjl(
        "sel33",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![
                pt_agent(b"build", vec![pt_kv(b"v", pt_n(b"1"))]),
                plan.clone(),
                pt_agent(b"build", vec![pt_kv(b"v", pt_n(b"2"))]),
            ],
            None,
        )),
    );
    pt_pjl(
        "sel34",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![
                (pt_v(b"build"), pt_j(br#"{"id":"zzz"}"#)),
                pt_agent(b"zzz", vec![]),
                pt_agent(b"build", vec![]),
            ],
            None,
        )),
    );
    pt_pjl(
        "sel35",
        &plugin_transform::agent_list_sorted(&pt_state(
            vec![
                (pt_v(b"build"), pt_s(b"raw")),
                plan.clone(),
                (pt_v(b"x"), Json::Null),
            ],
            None,
        )),
    );
    // ---- command editor ----
    let (editor, get) = plugin_transform::command_editor(vec![
        (pt_v(b"old"), pt_j(br#"{"name":"old","description":"d0"}"#)),
        (pt_v(b"dup"), pt_j(br#"{"name":"dup","v":1}"#)),
        (pt_v(b"dup"), pt_j(br#"{"name":"dup","v":2}"#)),
    ]);
    (editor.add)(&pt_j(br#"{"description":"no name"}"#));
    (editor.add)(&pt_j(br#"{"name":1}"#));
    (editor.add)(&pt_j(br#"{"name":null}"#));
    (editor.add)(&pt_s(b"raw"));
    (editor.add)(&pt_a(vec![pt_j(br#"{"name":"in-array"}"#)]));
    pt_pairs("cmd01", &get());
    (editor.add)(&pt_j(
        br#"{"name":"new","description":"desc","extra":1,"template":"dropped"}"#,
    ));
    pt_pairs("cmd02", &get());
    (editor.add)(&pt_j(br#"{"name":"nodesc","extra":1}"#));
    (editor.add)(&pt_j(br#"{"name":"objdesc","description":{"x":1}}"#));
    (editor.add)(&pt_j(br#"{"name":"nulldesc","description":null}"#));
    (editor.add)(&pt_j(br#"{"name":"arrdesc","description":[1]}"#));
    (editor.add)(&pt_j(br#"{"name":"booldesc","description":false}"#));
    pt_pairs("cmd03", &get());
    (editor.add)(&pt_o(vec![
        pt_kv(b"name", pt_s(b"dupdesc")),
        pt_kv(b"description", pt_s(b"first")),
        pt_kv(b"description", pt_s(b"second")),
    ]));
    (editor.add)(&pt_o(vec![
        pt_kv(b"name", pt_s(b"first-name")),
        pt_kv(b"name", pt_s(b"second-name")),
    ]));
    (editor.add)(&pt_o(vec![
        pt_kv(b"name", pt_n(b"1")),
        pt_kv(b"name", pt_s(b"blocked")),
    ]));
    pt_pairs("cmd04", &get());
    (editor.add)(&pt_j(br#"{"name":"old","description":"replaced"}"#));
    pt_pairs("cmd05", &get());
    (editor.add)(&pt_j(br#"{"name":"dup"}"#));
    pt_pairs("cmd06", &get());
    p("cmd07", &plugin_transform::command_not_found(b"xyz"));
    p("cmd08", &plugin_transform::command_not_found(b""));
    // ---- skill editor ----
    let (editor, get) = plugin_transform::skill_editor(vec![
        (pt_v(b"s1"), pt_j(br#"{"id":"s1","content":"c1"}"#)),
        (
            pt_v(b"dup"),
            pt_o(vec![
                pt_kv(b"id", pt_s(b"dup")),
                pt_kv(b"content", pt_s(b"a")),
                pt_kv(b"content", pt_s(b"b")),
            ]),
        ),
        (pt_v(b"dup"), pt_j(br#"{"id":"dup","content":"c"}"#)),
    ]);
    pt_pjl("skl01", &(editor.list)());
    pt_pjo("skl02", &(editor.get)(b"dup"));
    pt_pjo("skl03", &(editor.get)(b"z"));
    (editor.add)(&pt_j(br#"{"content":"no id"}"#));
    (editor.add)(&pt_j(br#"{"id":1,"content":"x"}"#));
    (editor.add)(&pt_s(b"raw"));
    pt_pairs("skl04", &get());
    (editor.add)(&pt_j(br#"{"id":"nocontent","extra":1}"#));
    pt_pairs("skl05", &get());
    (editor.add)(&pt_j(br#"{"id":"numcontent","content":5,"x":1}"#));
    (editor.add)(&pt_j(br#"{"id":"nullcontent","content":null}"#));
    (editor.add)(&pt_j(br#"{"id":"objcontent","content":{"x":1}}"#));
    pt_pairs("skl06", &get());
    (editor.add)(&pt_j(br#"{"extra":1,"id":"kept","content":"body"}"#));
    pt_pairs("skl07", &get());
    (editor.add)(&pt_j(br#"{"id":"s1","content":"replaced"}"#));
    pt_pairs("skl08", &get());
    (editor.add)(&pt_j(br#"{"id":"dup"}"#));
    pt_pairs("skl09", &get());
    let calls = Rc::new(Cell::new(0i64));
    let calls2 = calls.clone();
    let _ = (editor.update)(
            b"absent",
            Rc::new(move |current: &Json| {
                calls2.set(calls2.get() + 1);
                Ok(current.clone())
            }),
        );
    pi("skl10", calls.get());
    pt_pairs("skl11", &get());
    let seen = Rc::new(RefCell::new(Json::Null));
    let seen2 = seen.clone();
    let calls2 = calls.clone();
    let _ = (editor.update)(
            b"kept",
            Rc::new(move |current: &Json| {
                calls2.set(calls2.get() + 1);
                *seen2.borrow_mut() = current.clone();
                Ok(pt_j(br#"{"id":"WRONG","content":"new"}"#))
            }),
        );
    pt_pj("skl12", &seen.borrow());
    pt_pairs("skl13", &get());
    let calls2 = calls.clone();
    let _ = (editor.update)(
            b"dup",
            Rc::new(move |_: &Json| {
                calls2.set(calls2.get() + 1);
                Ok(pt_s(b"raw-skill"))
            }),
        );
    pi("skl14", calls.get());
    pt_pairs("skl15", &get());
    pt_try("skl16", (editor.update)(b"s1", pt_upd_fail(b"skill-boom")));
    pt_pairs("skl17", &get());
    (editor.remove)(b"dup");
    pt_pairs("skl18", &get());
    (editor.remove)(b"missing");
    pt_pairs("skl19", &get());
    // ---- provider editor ----
    let (editor, get) = plugin_transform::provider_editor(vec![]);
    pt_preco("prv01", &(editor.get)(b"p1"));
    pt_pjl(
        "prv02",
        &(editor.list)()
            .iter()
            .map(pt_record_json)
            .collect::<Vec<Json>>(),
    );
    (editor.models_remove)(b"p1", b"m1");
    pt_pprov("prv03", &get());
    pt_pj("prv04", &plugin_transform::empty_provider(b"px"));
    pt_pairs(
        "prv05",
        &plugin_transform::index_models(&[
            pt_o(vec![
                pt_kv(b"id", pt_s(b"m1")),
                pt_kv(b"v", pt_n(b"1")),
                pt_kv(b"v", pt_n(b"2")),
            ]),
            pt_j(br#"{"name":"no id"}"#),
            pt_j(br#"{"id":3}"#),
            pt_s(b"raw"),
            pt_j(br#"{"id":"m1","v":9}"#),
        ]),
    );
    let seen = Rc::new(RefCell::new(Json::Null));
    let seen2 = seen.clone();
    let _ = (editor.update)(
        b"p1",
        Rc::new(move |current: &Json| {
            *seen2.borrow_mut() = current.clone();
            Ok(pt_j(br#"{"name":"P1","id":"WRONG"}"#))
        }),
    );
    pt_pj("prv06", &seen.borrow());
    pt_pprov("prv07", &get());
    (editor.models_set)(
        b"p2",
        &[
            pt_o(vec![
                pt_kv(b"id", pt_s(b"m1")),
                pt_kv(b"v", pt_n(b"1")),
                pt_kv(b"v", pt_n(b"2")),
            ]),
            pt_j(br#"{"name":"no id"}"#),
            pt_j(br#"{"id":3}"#),
            pt_s(b"raw"),
            pt_j(br#"{"id":"m1","v":9}"#),
            pt_j(br#"{"id":"m2"}"#),
        ],
    );
    pt_pprov("prv08", &get());
    let seen2 = seen.clone();
    let _ = (editor.models_update)(
        b"p3",
        b"m1",
        Rc::new(move |current: &Json| {
            *seen2.borrow_mut() = current.clone();
            Ok(current.clone())
        }),
    );
    pt_pj("prv09", &seen.borrow());
    pt_pprov("prv10", &get());
    let _ = (editor.models_update)(
        b"p3",
        b"m2",
        pt_upd_const(pt_j(br#"{"providerID":"changed","id":"WRONG","x":1}"#)),
    );
    pt_pprov("prv11", &get());
    (editor.models_set)(
        b"p3",
        &[
            pt_j(br#"{"id":"bare","x":1}"#),
            pt_j(br#"{"id":"withpid","providerID":"orig"}"#),
        ],
    );
    let _ = (editor.models_update)(b"p3", b"bare", pt_upd_id());
    let _ = (editor.models_update)(
        b"p3",
        b"withpid",
        pt_upd_const(pt_j(br#"{"id":"withpid"}"#)),
    );
    pt_pprov("prv12", &get());
    let _ = (editor.models_update)(b"p3", b"bare", pt_upd_const(pt_s(b"raw-model")));
    pt_pprov("prv13", &get());
    (editor.models_remove)(b"p3", b"withpid");
    (editor.models_remove)(b"p3", b"missing-model");
    (editor.models_remove)(b"ghost", b"m1");
    pt_pprov("prv14", &get());
    for provider in [
        pt_j(br#"{"name":"no id"}"#),
        pt_j(br#"{"id":1}"#),
        pt_s(b"raw"),
        Json::Null,
    ] {
        (editor.add)(&plugin_transform::ProviderRecord {
            provider,
            models: vec![],
            source_connection: None,
        });
    }
    pt_pprov("prv15", &get());
    (editor.add)(&plugin_transform::ProviderRecord {
        provider: pt_o(vec![
            pt_kv(b"id", pt_s(b"p4")),
            pt_kv(b"v", pt_n(b"1")),
            pt_kv(b"v", pt_n(b"2")),
        ]),
        models: vec![(
            pt_v(b"m1"),
            pt_o(vec![
                pt_kv(b"id", pt_s(b"m1")),
                pt_kv(b"v", pt_n(b"1")),
                pt_kv(b"v", pt_n(b"2")),
            ]),
        )],
        source_connection: Some(pt_j(br#"{"kind":"oauth"}"#)),
    });
    pt_pprov("prv16", &get());
    (editor.add)(&plugin_transform::ProviderRecord {
        provider: pt_j(br#"{"id":"p1","name":"replaced"}"#),
        models: vec![],
        source_connection: None,
    });
    pt_pprov("prv17", &get());
    (editor.remove)(b"p2");
    (editor.remove)(b"missing");
    pt_pprov("prv18", &get());
    pt_try(
        "prv19",
        (editor.update)(b"boom", pt_upd_fail(b"provider-boom")),
    );
    pt_pprov("prv20", &get());
    pt_preco("prv21", &(editor.get)(b"boom"));
    pt_try(
        "prv22",
        (editor.models_update)(b"boom2", b"m1", pt_upd_fail(b"models-boom")),
    );
    pt_pprov("prv23", &get());
    pt_try(
        "prv24",
        (editor.update)(b"p1", pt_upd_fail(b"provider-boom2")),
    );
    pt_preco("prv25", &(editor.get)(b"p1"));
    pt_try(
        "prv26",
        (editor.models_update)(b"p4", b"m1", pt_upd_fail(b"models-boom2")),
    );
    pt_preco("prv27", &(editor.get)(b"p4"));
    pt_pjl(
        "prv28",
        &(editor.list)()
            .iter()
            .map(pt_record_json)
            .collect::<Vec<Json>>(),
    );
    // duplicate provider / model keys
    fn pt_record(
        id: &[u8],
        v: &[u8],
        models: Vec<(Vec<u8>, Json)>,
    ) -> plugin_transform::ProviderRecord {
        plugin_transform::ProviderRecord {
            provider: pt_o(vec![pt_kv(b"id", pt_s(id)), pt_kv(b"v", pt_n(v))]),
            models,
            source_connection: None,
        }
    }
    let (editor, get) = plugin_transform::provider_editor(vec![
        (
            pt_v(b"p"),
            pt_record(b"p", b"1", vec![(pt_v(b"m1"), pt_j(br#"{"id":"m1"}"#))]),
        ),
        (pt_v(b"q"), pt_record(b"q", b"0", vec![])),
        (
            pt_v(b"p"),
            pt_record(b"p", b"2", vec![(pt_v(b"m2"), pt_j(br#"{"id":"m2"}"#))]),
        ),
    ]);
    pt_preco("prv29", &(editor.get)(b"p"));
    let _ = (editor.update)(
        b"p",
        Rc::new(|current: &Json| {
            Ok(plugin_transform::set_field(
                b"touched",
                Json::Bool(true),
                current.clone(),
            ))
        }),
    );
    pt_pprov("prv30", &get());
    (editor.models_set)(b"p", &[pt_j(br#"{"id":"only"}"#)]);
    pt_pprov("prv31", &get());
    (editor.models_remove)(b"p", b"only");
    pt_pprov("prv32", &get());
    (editor.add)(&pt_record(b"p", b"9", vec![]));
    pt_pprov("prv33", &get());
    (editor.remove)(b"p");
    pt_pprov("prv34", &get());
    let (editor2, get2) = plugin_transform::provider_editor(vec![(
        pt_v(b"p"),
        pt_record(
            b"p",
            b"1",
            vec![
                (pt_v(b"m"), pt_j(br#"{"id":"m","v":1}"#)),
                (pt_v(b"n"), pt_j(br#"{"id":"n"}"#)),
                (pt_v(b"m"), pt_j(br#"{"id":"m","v":2}"#)),
            ],
        ),
    )]);
    let calls = Rc::new(Cell::new(0i64));
    let calls2 = calls.clone();
    let _ = (editor2.models_update)(
        b"p",
        b"m",
        Rc::new(move |current: &Json| {
            calls2.set(calls2.get() + 1);
            Ok(plugin_transform::set_field(
                b"touched",
                Json::Bool(true),
                current.clone(),
            ))
        }),
    );
    pi("prv35", calls.get());
    pt_pprov("prv36", &get2());
    (editor2.models_remove)(b"p", b"m");
    pt_pprov("prv37", &get2());
    // ---- model editor ----
    fn pt_provider_record(id: &[u8]) -> plugin_transform::ProviderRecord {
        plugin_transform::ProviderRecord {
            provider: pt_o(vec![pt_kv(b"id", pt_s(id))]),
            models: vec![],
            source_connection: None,
        }
    }
    let (editor, get) = plugin_transform::model_editor(plugin_transform::ModelState {
        models: vec![
            (
                pt_v(b"p1"),
                vec![
                    (
                        pt_v(b"m1"),
                        pt_o(vec![
                            pt_kv(b"id", pt_s(b"m1")),
                            pt_kv(b"v", pt_n(b"1")),
                            pt_kv(b"v", pt_n(b"2")),
                        ]),
                    ),
                    (pt_v(b"m2"), pt_j(br#"{"id":"m2"}"#)),
                    (pt_v(b"m1"), pt_j(br#"{"id":"m1","v":3}"#)),
                ],
            ),
            (pt_v(b"p2"), vec![(pt_v(b"m3"), pt_j(br#"{"id":"m3"}"#))]),
            (pt_v(b"p1"), vec![(pt_v(b"mx"), pt_j(br#"{"id":"mx"}"#))]),
        ],
        default_model: Some((pt_v(b"p1"), pt_v(b"m1"))),
        providers: vec![
            (pt_v(b"p1"), pt_provider_record(b"p1")),
            (pt_v(b"p9"), pt_provider_record(b"p9")),
        ],
    });
    pt_pjl("mdl01", &(editor.list)(Some(b"p1")));
    pt_pjl("mdl02", &(editor.list)(Some(b"ghost")));
    pt_pjl("mdl03", &(editor.list)(None));
    pt_pjo("mdl04", &(editor.get)(b"p1", b"m1"));
    pt_pjo("mdl05", &(editor.get)(b"ghost", b"m1"));
    pt_pjo("mdl06", &(editor.get)(b"p1", b"ghost"));
    pt_pdm("mdl07", &(editor.default_get)());
    let calls = Rc::new(Cell::new(0i64));
    let calls2 = calls.clone();
    let _ = (editor.update)(
        b"ghost",
        b"m1",
        Rc::new(move |current: &Json| {
            calls2.set(calls2.get() + 1);
            Ok(current.clone())
        }),
    );
    pi("mdl08", calls.get());
    pt_pmodel("mdl09", &get());
    let seen = Rc::new(RefCell::new(Json::Null));
    let seen2 = seen.clone();
    let _ = (editor.update)(
        b"p2",
        b"new",
        Rc::new(move |current: &Json| {
            *seen2.borrow_mut() = current.clone();
            Ok(current.clone())
        }),
    );
    pt_pj("mdl10", &seen.borrow());
    pt_pmodel("mdl11", &get());
    let _ = (editor.update)(
        b"p2",
        b"m3",
        pt_upd_const(pt_j(br#"{"id":"WRONG","providerID":"WRONG","x":1}"#)),
    );
    pt_pmodel("mdl12", &get());
    let _ = (editor.update)(b"p2", b"new", pt_upd_const(pt_s(b"raw-model")));
    pt_pmodel("mdl13", &get());
    let calls2 = calls.clone();
    let _ = (editor.update)(
        b"p1",
        b"m1",
        Rc::new(move |current: &Json| {
            calls2.set(calls2.get() + 1);
            Ok(plugin_transform::set_field(
                b"touched",
                Json::Bool(true),
                current.clone(),
            ))
        }),
    );
    pi("mdl14", calls.get());
    pt_pmodel("mdl15", &get());
    (editor.remove)(b"p1", b"m1");
    pt_pmodel("mdl16", &get());
    (editor.remove)(b"ghost", b"m1");
    (editor.remove)(b"p2", b"missing");
    pt_pmodel("mdl17", &get());
    (editor.default_set)(b"ghost", b"whatever");
    pt_pdm("mdl18", &(editor.default_get)());
    pt_pjl(
        "mdl19",
        &(editor.provider_list)()
            .iter()
            .map(pt_record_json)
            .collect::<Vec<Json>>(),
    );
    pt_preco("mdl20", &(editor.provider_get)(b"p9"));
    pt_preco("mdl21", &(editor.provider_get)(b"p2"));
    pt_try(
        "mdl22",
        (editor.update)(b"p2", b"m3", pt_upd_fail(b"model-boom")),
    );
    pt_pmodel("mdl23", &get());
    // ---- generic replayable registry ----
    type PtLog = Rc<RefCell<Vec<Vec<u8>>>>;
    fn pt_push(log: &PtLog, entry: &[u8]) {
        log.borrow_mut().push(pt_v(entry));
    }
    fn pt_reg_cb(
        log: &PtLog,
        entry: &'static [u8],
    ) -> Rc<dyn Fn(&PtLog) -> Result<(), Vec<u8>> + Drop + 'static> {
        let log = log.clone();
        Rc::new(move |editor: &PtLog| {
            pt_push(&log, entry);
            pt_push(editor, entry);
            Ok(())
        })
    }
    fn pt_rebuild_pss(
        label: &str,
        reg: &plugin_transform::Registry<PtLog>,
    ) {
        match plugin_transform::rebuild(reg) {
            Ok(editor) => pt_pss(label, &editor.borrow()),
            Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
        }
    }
    let initial_calls = Rc::new(Cell::new(0i64));
    let log: PtLog = Rc::new(RefCell::new(vec![]));
    let initial_calls2 = initial_calls.clone();
    let reg = plugin_transform::registry(Rc::new(move || {
        initial_calls2.set(initial_calls2.get() + 1);
        Rc::new(RefCell::new(vec![]))
    }));
    pi("reg01", initial_calls.get());
    let mut dispose_a = plugin_transform::register(&reg, pt_reg_cb(&log, b"a"));
    let mut dispose_b = plugin_transform::register(&reg, pt_reg_cb(&log, b"b"));
    pi("reg02", initial_calls.get());
    pt_pss("reg03", &log.borrow());
    pt_rebuild_pss("reg04", &reg);
    pt_pss("reg05", &log.borrow());
    pt_rebuild_pss("reg06", &reg);
    pt_pss("reg07", &log.borrow());
    pi("reg08", initial_calls.get());
    match plugin_transform::reload_registry(&reg) {
        Ok(editor) => pt_pss("reg09", &editor.borrow()),
        Err(payload) => p("reg09", &pt_cat(&[b"ERR:", &payload])),
    }
    pt_pss("reg10", &log.borrow());
    dispose_a();
    pt_rebuild_pss("reg11", &reg);
    dispose_a();
    pt_rebuild_pss("reg12", &reg);
    let mut dispose_c = plugin_transform::register(&reg, pt_reg_cb(&log, b"c"));
    pt_rebuild_pss("reg13", &reg);
    dispose_b();
    dispose_c();
    pt_rebuild_pss("reg14", &reg);
    pt_pss("reg15", &log.borrow());
    let log2: PtLog = Rc::new(RefCell::new(vec![]));
    let reg2 = plugin_transform::registry(Rc::new(|| Rc::new(RefCell::new(vec![]))));
    let _dispose_first = plugin_transform::register(&reg2, pt_reg_cb(&log2, b"first"));
    let log2b = log2.clone();
    let mut dispose_boom = plugin_transform::register(
        &reg2,
        Rc::new(move |_: &PtLog| {
            pt_push(&log2b, b"boom");
            Err(pt_v(b"registry-boom"))
        }),
    );
    let _dispose_never = plugin_transform::register(&reg2, pt_reg_cb(&log2, b"never"));
    pt_try("reg16", plugin_transform::rebuild(&reg2).map(|_| ()));
    pt_pss("reg17", &log2.borrow());
    pt_try("reg18", plugin_transform::rebuild(&reg2).map(|_| ()));
    pt_pss("reg19", &log2.borrow());
    dispose_boom();
    pt_rebuild_pss("reg20", &reg2);
    pt_pss("reg21", &log2.borrow());
    let reg3 = plugin_transform::registry(Rc::new(|| Rc::new(RefCell::new(vec![]))));
    let callback: Rc<dyn Fn(&PtLog) -> Result<(), Vec<u8>> + Drop + 'static> =
        Rc::new(|editor: &PtLog| {
            pt_push(editor, b"x");
            Ok(())
        });
    let mut dispose_first = plugin_transform::register(&reg3, callback.clone());
    let _dispose_second = plugin_transform::register(&reg3, callback);
    pt_rebuild_pss("reg22", &reg3);
    dispose_first();
    pt_rebuild_pss("reg23", &reg3);
    dispose_first();
    pt_rebuild_pss("reg24", &reg3);
    // ---- method tables / not_found / reverse_handler ----
    pt_pss("rev01", &plugin_transform::session_methods());
    pt_pss("rev02", &plugin_transform::session_form_methods());
    pt_pss("rev03", &plugin_transform::session_instruction_methods());
    pt_pss("rev04", &plugin_transform::credential_methods());
    pt_res("rev05", &plugin_transform::not_found(b"Agent", b"x1"));
    pt_res("rev06", &plugin_transform::not_found(b"Provider", b""));
    let log: PtLog = Rc::new(RefCell::new(vec![]));
    fn pt_client(log: &PtLog) -> plugin_transform::Client {
        let l = log.clone();
        let session = Rc::new(move |name: &[u8], params: &Json| {
            pt_push(
                &l,
                &pt_cat(&[b"session:", name, b":", &crate::json::to_string(params)]),
            );
            Ok(Ok(pt_o(vec![
                pt_kv(b"via", pt_s(&pt_cat(&[b"session.", name]))),
                pt_kv(b"params", params.clone()),
            ])))
        });
        let l = log.clone();
        let credential_activate = Rc::new(move |params: &Json| {
            pt_push(
                &l,
                &pt_cat(&[b"credential.activate:", &crate::json::to_string(params)]),
            );
            Ok(Ok(pt_j(br#"{"via":"credential.activate"}"#)))
        });
        let l = log.clone();
        let agent_list = Rc::new(move |params: &Json| {
            pt_push(&l, &pt_cat(&[b"agent.list:", &crate::json::to_string(params)]));
            Ok(Ok(pt_a(vec![pt_s(b"agent-list")])))
        });
        let l = log.clone();
        let agent_get = Rc::new(move |id: &[u8]| {
            pt_push(&l, &pt_cat(&[b"agent.get:", id]));
            Ok(Ok(pt_o(vec![pt_kv(b"id", pt_s(id))])))
        });
        let l = log.clone();
        let provider_list = Rc::new(move || {
            pt_push(&l, b"provider.list");
            Ok(Ok(pt_a(vec![pt_s(b"provider-list")])))
        });
        let l = log.clone();
        let provider_get = Rc::new(move |id: &[u8]| {
            pt_push(&l, &pt_cat(&[b"provider.get:", id]));
            Ok(Ok(pt_o(vec![pt_kv(b"id", pt_s(id))])))
        });
        let l = log.clone();
        let model_list = Rc::new(move |params: &Json| {
            pt_push(&l, &pt_cat(&[b"model.list:", &crate::json::to_string(params)]));
            Ok(Ok(pt_a(vec![pt_s(b"model-list")])))
        });
        let l = log.clone();
        let model_default = Rc::new(move || {
            pt_push(&l, b"model.default");
            Ok(Ok(pt_j(br#"{"providerID":"p","modelID":"m"}"#)))
        });
        let l = log.clone();
        let command_list = Rc::new(move || {
            pt_push(&l, b"command.list");
            Ok(Ok(pt_a(vec![pt_s(b"command-list")])))
        });
        let l = log.clone();
        let reload = Rc::new(move |domain: &[u8]| {
            pt_push(&l, &pt_cat(&[b"reload:", domain]));
            Ok(Ok(pt_o(vec![pt_kv(b"reloaded", pt_s(domain))])))
        });
        plugin_transform::Client {
            session,
            credential_activate,
            agent_list,
            agent_get,
            provider_list,
            provider_get,
            model_list,
            model_default,
            command_list,
            reload,
        }
    }
    let client = pt_client(&log);
    fn pt_call(
        log: &PtLog,
        client: &plugin_transform::Client,
        label: &str,
        method: &[u8],
        params: &Json,
    ) {
        log.borrow_mut().clear();
        pt_client_res(
            label,
            plugin_transform::reverse_handler(client, method, params),
        );
        pt_pss(&format!("{}.log", label), &log.borrow());
    }
    for name in plugin_transform::session_methods() {
        pt_call(
            &log,
            &client,
            &format!("rev.s.{}", String::from_utf8_lossy(&name)),
            &pt_cat(&[b"session.", &name]),
            &pt_j(br#"{"x":1}"#),
        );
    }
    pt_call(&log, &client, "rev10", b"session.command", &pt_j(br#"{"name":"foo","other":1}"#));
    pt_call(
        &log,
        &client,
        "rev11",
        b"session.command",
        &pt_o(vec![
            pt_kv(b"command", pt_s(b"old")),
            pt_kv(b"name", pt_s(b"foo")),
            pt_kv(b"command", pt_s(b"older")),
        ]),
    );
    pt_call(&log, &client, "rev12", b"session.command", &pt_j(br#"{"command":"kept","other":1}"#));
    pt_call(&log, &client, "rev13", b"session.command", &pt_j(br#"{"name":7}"#));
    pt_call(&log, &client, "rev14", b"session.command", &pt_j(br#"{"name":null}"#));
    pt_call(&log, &client, "rev15", b"session.command", &pt_j(br#"{"name":{"n":1}}"#));
    pt_call(
        &log,
        &client,
        "rev16",
        b"session.command",
        &pt_a(vec![pt_j(br#"{"name":"foo"}"#)]),
    );
    pt_call(&log, &client, "rev17", b"session.command", &pt_s(b"name=foo"));
    pt_call(&log, &client, "rev18", b"session.command", &Json::Null);
    pt_call(
        &log,
        &client,
        "rev19",
        b"session.command",
        &pt_o(vec![
            pt_kv(b"name", pt_s(b"first")),
            pt_kv(b"name", pt_s(b"second")),
        ]),
    );
    pt_call(&log, &client, "rev20", b"session.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev21", b"session.List", &pt_o(vec![]));
    pt_call(&log, &client, "rev22", b"session.", &pt_o(vec![]));
    for name in plugin_transform::session_form_methods() {
        pt_call(
            &log,
            &client,
            &format!("rev.f.{}", String::from_utf8_lossy(&name)),
            &pt_cat(&[b"session.form.", &name]),
            &pt_j(br#"{"x":1}"#),
        );
    }
    pt_call(&log, &client, "rev30", b"session.form.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev31", b"session.form", &pt_o(vec![]));
    pt_call(&log, &client, "rev32", b"session.form.list.extra", &pt_o(vec![]));
    for name in plugin_transform::session_instruction_methods() {
        pt_call(
            &log,
            &client,
            &format!("rev.i.{}", String::from_utf8_lossy(&name)),
            &pt_cat(&[b"session.instructions.entry.", &name]),
            &pt_j(br#"{"x":1}"#),
        );
    }
    pt_call(&log, &client, "rev40", b"session.instructions.entry.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev41", b"session.instructions.list", &pt_o(vec![]));
    pt_call(&log, &client, "rev42", b"session.instructions.entry", &pt_o(vec![]));
    pt_call(&log, &client, "rev43", b"session.instructions.entry.list.extra", &pt_o(vec![]));
    pt_call(&log, &client, "rev50", b"credential.activate", &pt_j(br#"{"id":"c1"}"#));
    pt_call(&log, &client, "rev51", b"credential.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev52", b"credential.activate.extra", &pt_o(vec![]));
    pt_call(&log, &client, "rev53", b"credential", &pt_o(vec![]));
    pt_call(&log, &client, "rev60", b"agent.list", &pt_j(br#"{"x":1}"#));
    pt_call(&log, &client, "rev61", b"agent.get", &pt_j(br#"{"agentID":"a1"}"#));
    pt_call(&log, &client, "rev62", b"agent.get", &pt_o(vec![]));
    pt_call(&log, &client, "rev63", b"agent.get", &pt_j(br#"{"agentID":1}"#));
    pt_call(&log, &client, "rev64", b"agent.get", &pt_s(b"a1"));
    pt_call(
        &log,
        &client,
        "rev65",
        b"agent.get",
        &pt_o(vec![
            pt_kv(b"agentID", pt_n(b"1")),
            pt_kv(b"agentID", pt_s(b"a2")),
        ]),
    );
    pt_call(&log, &client, "rev66", b"agent.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev67", b"provider.list", &pt_j(br#"{"x":1}"#));
    pt_call(&log, &client, "rev68", b"provider.get", &pt_j(br#"{"providerID":"p1"}"#));
    pt_call(&log, &client, "rev69", b"provider.get", &pt_o(vec![]));
    pt_call(&log, &client, "rev70", b"provider.get", &pt_j(br#"{"providerID":true}"#));
    pt_call(&log, &client, "rev71", b"provider.get", &Json::Null);
    pt_call(&log, &client, "rev72", b"provider.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev73", b"model.list", &pt_j(br#"{"providerID":"p1"}"#));
    pt_call(&log, &client, "rev74", b"model.default", &pt_j(br#"{"x":1}"#));
    pt_call(&log, &client, "rev75", b"model.bogus", &pt_o(vec![]));
    pt_call(&log, &client, "rev76", b"command.list", &pt_j(br#"{"x":1}"#));
    pt_call(&log, &client, "rev77", b"command.bogus", &pt_o(vec![]));
    for domain in [
        &b"agent"[..],
        b"command",
        b"provider",
        b"model",
        b"skill",
        b"session",
        b"bogus",
    ] {
        pt_call(
            &log,
            &client,
            &format!("rev.r.{}", String::from_utf8_lossy(domain)),
            &pt_cat(&[domain, b".reload"]),
            &pt_o(vec![]),
        );
    }
    pt_call(&log, &client, "rev80", b"reload", &pt_o(vec![]));
    pt_call(&log, &client, "rev81", b"agent.reload.extra", &pt_o(vec![]));
    pt_call(&log, &client, "rev82", b"", &pt_o(vec![]));
    pt_call(&log, &client, "rev83", b".", &pt_o(vec![]));
    pt_call(&log, &client, "rev84", b"agent.", &pt_o(vec![]));
    pt_call(&log, &client, "rev85", b".list", &pt_o(vec![]));
    pt_call(&log, &client, "rev86", b"agent.list.", &pt_o(vec![]));
    pt_call(&log, &client, "rev87", b"a.b.c", &pt_o(vec![]));
    pt_call(&log, &client, "rev88", b"..", &pt_o(vec![]));
    pt_call(&log, &client, "rev89", b"session..list", &pt_o(vec![]));
    pt_call(&log, &client, "rev90", b"session.form..list", &pt_o(vec![]));
    let mut error_client = client.clone();
    error_client.session = Rc::new(|_: &[u8], _: &Json| Ok(Err(pt_v(b"client-session-error"))));
    error_client.agent_list = Rc::new(|_: &Json| Ok(Err(pt_v(b"client-agent-error"))));
    error_client.reload = Rc::new(|_: &[u8]| Ok(Err(pt_v(b"client-reload-error"))));
    pt_client_res(
        "rev91",
        plugin_transform::reverse_handler(&error_client, b"session.list", &pt_o(vec![])),
    );
    pt_client_res(
        "rev92",
        plugin_transform::reverse_handler(&error_client, b"agent.list", &pt_o(vec![])),
    );
    pt_client_res(
        "rev93",
        plugin_transform::reverse_handler(&error_client, b"model.reload", &pt_o(vec![])),
    );
    let mut throwing_client = client.clone();
    throwing_client.session =
        Rc::new(|_: &[u8], _: &Json| Err(pt_v(b"client-session-boom")));
    throwing_client.reload = Rc::new(|_: &[u8]| Err(pt_v(b"client-reload-boom")));
    throwing_client.agent_get = Rc::new(|_: &[u8]| Err(pt_v(b"client-agent-boom")));
    throwing_client.credential_activate =
        Rc::new(|_: &Json| Err(pt_v(b"client-credential-boom")));
    pt_client_res(
        "rev94",
        plugin_transform::reverse_handler(&throwing_client, b"session.list", &pt_o(vec![])),
    );
    pt_client_res(
        "rev95",
        plugin_transform::reverse_handler(&throwing_client, b"agent.reload", &pt_o(vec![])),
    );
    pt_client_res(
        "rev96",
        plugin_transform::reverse_handler(
            &throwing_client,
            b"agent.get",
            &pt_j(br#"{"agentID":"a1"}"#),
        ),
    );
    pt_client_res(
        "rev97",
        plugin_transform::reverse_handler(
            &throwing_client,
            b"credential.activate",
            &pt_o(vec![]),
        ),
    );
    // ---- seed parsing ----
    pt_pagent(
        "seed01",
        &plugin_transform::agent_state_of_json(&pt_o(vec![
            pt_kv(
                b"agents",
                pt_a(vec![
                    pt_o(vec![
                        pt_kv(b"id", pt_s(b"a")),
                        pt_kv(b"v", pt_n(b"1")),
                        pt_kv(b"v", pt_n(b"2")),
                    ]),
                    pt_j(br#"{"name":"no id"}"#),
                    pt_j(br#"{"id":3}"#),
                    pt_s(b"raw"),
                    pt_j(br#"{"id":"a","v":9}"#),
                ]),
            ),
            pt_kv(b"default", pt_s(b"a")),
        ])),
    );
    pt_pagent(
        "seed02",
        &plugin_transform::agent_state_of_json(&pt_o(vec![
            pt_kv(
                b"agents",
                pt_o(vec![
                    pt_kv(b"key1", pt_j(br#"{"id":"other"}"#)),
                    pt_kv(b"key2", pt_s(b"raw")),
                    pt_kv(b"key1", Json::Null),
                ]),
            ),
            pt_kv(b"default", pt_s(b"key1")),
        ])),
    );
    pt_pagent(
        "seed03",
        &plugin_transform::agent_state_of_json(&pt_j(br#"{"agents":"x","default":"a"}"#)),
    );
    pt_pagent(
        "seed04",
        &plugin_transform::agent_state_of_json(&pt_j(br#"{"default":"a"}"#)),
    );
    pt_pagent(
        "seed05",
        &plugin_transform::agent_state_of_json(&pt_j(br#"{"agents":[],"default":1}"#)),
    );
    pt_pagent(
        "seed06",
        &plugin_transform::agent_state_of_json(&pt_j(br#"{"default":null}"#)),
    );
    pt_pagent(
        "seed07",
        &plugin_transform::agent_state_of_json(&pt_o(vec![
            pt_kv(b"default", pt_n(b"1")),
            pt_kv(b"default", pt_s(b"a")),
        ])),
    );
    pt_pagent(
        "seed08",
        &plugin_transform::agent_state_of_json(&pt_a(vec![])),
    );
    pt_pagent(
        "seed09",
        &plugin_transform::agent_state_of_json(&pt_s(b"x")),
    );
    pt_pagent(
        "seed10",
        &plugin_transform::agent_state_of_json(&Json::Null),
    );
    pt_pairs(
        "seed11",
        &plugin_transform::command_state_of_json(&pt_a(vec![
            pt_j(br#"{"name":"c1","extra":1}"#),
            pt_j(br#"{"description":"no name"}"#),
            pt_j(br#"{"name":2}"#),
            pt_s(b"raw"),
            pt_j(br#"{"name":"c1","description":"second"}"#),
        ])),
    );
    pt_pairs(
        "seed12",
        &plugin_transform::command_state_of_json(&pt_o(vec![
            pt_kv(b"key", pt_j(br#"{"name":"other"}"#)),
            pt_kv(b"raw", pt_s(b"x")),
        ])),
    );
    pt_pairs(
        "seed13",
        &plugin_transform::command_state_of_json(&pt_s(b"x")),
    );
    pt_pairs(
        "seed14",
        &plugin_transform::command_state_of_json(&Json::Null),
    );
    pt_pairs(
        "seed15",
        &plugin_transform::command_state_of_json(&pt_n(b"1")),
    );
    pt_pairs(
        "seed16",
        &plugin_transform::skill_state_of_json(&pt_a(vec![
            pt_j(br#"{"id":"s1"}"#),
            pt_j(br#"{"content":"no id"}"#),
            pt_j(br#"{"id":true}"#),
            pt_j(br#"{"id":"s1","content":5}"#),
        ])),
    );
    pt_pairs(
        "seed17",
        &plugin_transform::skill_state_of_json(&pt_o(vec![
            pt_kv(b"key", pt_j(br#"{"id":"other"}"#)),
            pt_kv(b"raw", Json::Null),
        ])),
    );
    pt_pairs(
        "seed18",
        &plugin_transform::skill_state_of_json(&Json::Bool(true)),
    );
    pt_pairs(
        "seed19",
        &plugin_transform::skill_state_of_json(&pt_a(vec![])),
    );
    pt_preco(
        "seed20",
        &plugin_transform::provider_record_of_json(&pt_j(br#"{"models":[]}"#)),
    );
    pt_preco(
        "seed21",
        &plugin_transform::provider_record_of_json(&pt_s(b"x")),
    );
    pt_preco(
        "seed22",
        &plugin_transform::provider_record_of_json(&pt_j(br#"{"provider":null}"#)),
    );
    pt_preco(
        "seed23",
        &plugin_transform::provider_record_of_json(&pt_j(br#"{"provider":"p"}"#)),
    );
    pt_preco(
        "seed24",
        &plugin_transform::provider_record_of_json(&pt_o(vec![
            pt_kv(b"provider", pt_j(br#"{"id":"p"}"#)),
            pt_kv(
                b"models",
                pt_a(vec![
                    pt_o(vec![
                        pt_kv(b"id", pt_s(b"m1")),
                        pt_kv(b"v", pt_n(b"1")),
                        pt_kv(b"v", pt_n(b"2")),
                    ]),
                    pt_j(br#"{"name":"no id"}"#),
                    pt_j(br#"{"id":"m1","v":9}"#),
                ]),
            ),
        ])),
    );
    pt_preco(
        "seed25",
        &plugin_transform::provider_record_of_json(&pt_o(vec![
            pt_kv(b"provider", pt_j(br#"{"id":"p"}"#)),
            pt_kv(
                b"models",
                pt_o(vec![
                    pt_kv(
                        b"key",
                        pt_o(vec![
                            pt_kv(b"id", pt_s(b"other")),
                            pt_kv(b"v", pt_n(b"1")),
                            pt_kv(b"v", pt_n(b"2")),
                        ]),
                    ),
                    pt_kv(b"raw", pt_s(b"x")),
                ]),
            ),
        ])),
    );
    pt_preco(
        "seed26",
        &plugin_transform::provider_record_of_json(
            &pt_j(br#"{"provider":{"id":"p"},"models":"x"}"#),
        ),
    );
    pt_preco(
        "seed27",
        &plugin_transform::provider_record_of_json(&pt_j(br#"{"provider":{"id":"p"}}"#)),
    );
    pt_preco(
        "seed28",
        &plugin_transform::provider_record_of_json(
            &pt_j(br#"{"provider":{"id":"p"},"sourceConnection":null}"#),
        ),
    );
    for (i, value) in [
        Json::Bool(false),
        pt_n(b"0"),
        pt_s(b""),
        pt_j(br#"{"kind":"oauth"}"#),
        pt_a(vec![]),
    ]
    .iter()
    .enumerate()
    {
        pt_preco(
            &format!("seed3{}", i),
            &plugin_transform::provider_record_of_json(&pt_o(vec![
                pt_kv(b"provider", pt_j(br#"{"id":"p"}"#)),
                pt_kv(b"sourceConnection", value.clone()),
            ])),
        );
    }
    pt_preco(
        "seed35",
        &plugin_transform::provider_record_of_json(&pt_o(vec![
            pt_kv(b"provider", pt_j(br#"{"id":"p"}"#)),
            pt_kv(b"sourceConnection", Json::Null),
            pt_kv(b"sourceConnection", pt_j(br#"{"kind":"oauth"}"#)),
        ])),
    );
    pt_pprov(
        "seed36",
        &plugin_transform::provider_state_of_json(&pt_a(vec![
            pt_j(br#"{"provider":{"id":"p1"},"models":[]}"#),
            pt_j(br#"{"models":[]}"#),
            pt_j(br#"{"provider":{"name":"no id"}}"#),
            pt_j(br#"{"provider":{"id":2}}"#),
            pt_j(br#"{"provider":null}"#),
            pt_s(b"raw"),
            pt_j(br#"{"provider":{"id":"p1","v":2},"sourceConnection":"conn"}"#),
        ])),
    );
    pt_pprov(
        "seed37",
        &plugin_transform::provider_state_of_json(&pt_o(vec![
            pt_kv(b"key1", pt_j(br#"{"provider":{"id":"other"}}"#)),
            pt_kv(b"key2", pt_j(br#"{"provider":null}"#)),
            pt_kv(b"key3", pt_j(br#"{"models":[]}"#)),
            pt_kv(b"key4", pt_s(b"raw")),
            pt_kv(b"key1", pt_j(br#"{"provider":{"id":"dup"}}"#)),
        ])),
    );
    pt_pprov(
        "seed38",
        &plugin_transform::provider_state_of_json(&pt_s(b"x")),
    );
    pt_pprov(
        "seed39",
        &plugin_transform::provider_state_of_json(&Json::Null),
    );
    let providers_arg: plugin_transform::ProviderState = vec![(
        pt_v(b"argp"),
        plugin_transform::ProviderRecord {
            provider: pt_j(br#"{"id":"argp"}"#),
            models: vec![],
            source_connection: None,
        },
    )];
    pt_pmodel(
        "seed40",
        &plugin_transform::model_state_of_json(
            providers_arg.clone(),
            &pt_o(vec![
                pt_kv(
                    b"models",
                    pt_o(vec![
                        pt_kv(
                            b"p1",
                            pt_a(vec![
                                pt_o(vec![
                                    pt_kv(b"id", pt_s(b"m1")),
                                    pt_kv(b"v", pt_n(b"1")),
                                    pt_kv(b"v", pt_n(b"2")),
                                ]),
                                pt_j(br#"{"name":"no id"}"#),
                                pt_j(br#"{"id":"m1","v":9}"#),
                            ]),
                        ),
                        pt_kv(
                            b"p2",
                            pt_o(vec![pt_kv(b"key", pt_j(br#"{"id":"other"}"#))]),
                        ),
                        pt_kv(b"p3", pt_s(b"raw")),
                        pt_kv(b"p4", Json::Null),
                    ]),
                ),
                pt_kv(
                    b"defaultModel",
                    pt_j(br#"{"providerID":"p1","modelID":"m1"}"#),
                ),
                pt_kv(b"providers", pt_j(br#"{"ignored":{"provider":null}}"#)),
            ]),
        ),
    );
    pt_pmodel(
        "seed41",
        &plugin_transform::model_state_of_json(
            providers_arg.clone(),
            &pt_j(br#"{"models":[{"id":"m1"}]}"#),
        ),
    );
    pt_pmodel(
        "seed42",
        &plugin_transform::model_state_of_json(providers_arg.clone(), &pt_o(vec![])),
    );
    pt_pmodel(
        "seed43",
        &plugin_transform::model_state_of_json(providers_arg.clone(), &pt_s(b"x")),
    );
    fn pt_dm(label: &str, value: Json) {
        pt_pdm(
            label,
            &plugin_transform::model_state_of_json(
                vec![],
                &pt_o(vec![pt_kv(b"defaultModel", value)]),
            )
            .default_model,
        );
    }
    pt_dm("seed44", pt_j(br#"{"providerID":"p","modelID":"m"}"#));
    pt_dm("seed45", pt_j(br#"{"providerID":"p"}"#));
    pt_dm("seed46", pt_j(br#"{"modelID":"m"}"#));
    pt_dm("seed47", pt_j(br#"{"providerID":1,"modelID":"m"}"#));
    pt_dm("seed48", pt_j(br#"{"providerID":"p","modelID":null}"#));
    pt_dm("seed49", pt_s(b"p/m"));
    pt_dm("seed50", Json::Null);
    pt_dm("seed51", pt_j(br#"{"providerID":"p","modelID":"m","x":1}"#));
    pt_pdm(
        "seed52",
        &plugin_transform::model_state_of_json(vec![], &pt_o(vec![])).default_model,
    );
    pt_pprov(
        "seed53",
        &plugin_transform::model_state_of_json(
            providers_arg.clone(),
            &pt_j(br#"{"providers":{"zzz":{"provider":null}}}"#),
        )
        .providers,
    );
    // ---- editor_ref sync ----
    type PtDispose = Box<dyn FnMut() -> Result<(), Vec<u8>> + Drop>;
    fn pt_noop_dispose() -> PtDispose {
        Box::new(|| Ok(()))
    }
    fn pt_store_dispose(label: &str, result: Result<PtDispose, Vec<u8>>, slot: &mut PtDispose) {
        match result {
            Ok(dispose) => {
                *slot = dispose;
                p(label, b"OK");
            }
            Err(payload) => p(label, &pt_cat(&[b"ERR:", &payload])),
        }
    }
    let cell = Rc::new(RefCell::new(plugin_transform::AgentState {
        agents: vec![(pt_v(b"a"), pt_j(br#"{"id":"a"}"#))],
        default: None,
    }));
    let editor = plugin_transform::agent_editor_ref(&cell);
    let _ = (editor.update)(b"b", pt_upd_id());
    pt_pagent("ref01", &cell.borrow());
    *cell.borrow_mut() = plugin_transform::AgentState {
        agents: vec![(pt_v(b"external"), pt_j(br#"{"id":"external"}"#))],
        default: Some(pt_v(b"external")),
    };
    pt_pjl("ref02", &(editor.list)());
    pt_pjo("ref03", &(editor.get)(b"external"));
    (editor.default)(Some(pt_v(b"b")));
    pt_pagent("ref04", &cell.borrow());
    pt_try("ref05", (editor.update)(b"boom", pt_upd_fail(b"ref-agent-boom")));
    pt_pagent("ref06", &cell.borrow());
    pt_pjl("ref07", &(editor.list)());
    let _ = (editor.update)(b"c", pt_upd_id());
    pt_pagent("ref08", &cell.borrow());
    (editor.remove)(b"a");
    pt_pagent("ref09", &cell.borrow());
    let ccell = Rc::new(RefCell::new(vec![(
        pt_v(b"c1"),
        pt_j(br#"{"name":"c1"}"#),
    )]));
    let ceditor = plugin_transform::command_editor_ref(&ccell);
    *ccell.borrow_mut() = vec![(pt_v(b"external"), pt_j(br#"{"name":"external"}"#))];
    (ceditor.add)(&pt_j(br#"{"description":"no name, no-op"}"#));
    pt_pairs("ref10", &ccell.borrow());
    (ceditor.add)(&pt_j(br#"{"name":"c2","description":"d"}"#));
    pt_pairs("ref11", &ccell.borrow());
    let scell = Rc::new(RefCell::new(vec![(
        pt_v(b"s1"),
        pt_j(br#"{"id":"s1","content":"b"}"#),
    )]));
    let seditor = plugin_transform::skill_editor_ref(&scell);
    *scell.borrow_mut() = vec![(pt_v(b"external"), pt_j(br#"{"id":"external"}"#))];
    let _ = (seditor.update)(b"absent", pt_upd_id());
    pt_pairs("ref12", &scell.borrow());
    pt_pjl("ref13", &(seditor.list)());
    pt_try(
        "ref14",
        (seditor.update)(b"s1", pt_upd_fail(b"ref-skill-boom")),
    );
    pt_pairs("ref15", &scell.borrow());
    (seditor.add)(&pt_j(br#"{"id":"s2"}"#));
    pt_pairs("ref16", &scell.borrow());
    (seditor.remove)(b"s1");
    pt_pairs("ref17", &scell.borrow());
    let pcell: Rc<RefCell<plugin_transform::ProviderState>> =
        Rc::new(RefCell::new(vec![]));
    let peditor = plugin_transform::provider_editor_ref(&pcell);
    pt_try(
        "ref18",
        (peditor.update)(b"boom", pt_upd_fail(b"ref-provider-boom")),
    );
    pt_pprov("ref19", &pcell.borrow());
    pt_pjl(
        "ref20",
        &(peditor.list)()
            .iter()
            .map(pt_record_json)
            .collect::<Vec<Json>>(),
    );
    pt_preco("ref21", &(peditor.get)(b"boom"));
    (peditor.remove)(b"missing");
    pt_pprov("ref22", &pcell.borrow());
    pt_try(
        "ref23",
        (peditor.models_update)(b"boom2", b"m1", pt_upd_fail(b"ref-models-boom")),
    );
    pt_pprov("ref24", &pcell.borrow());
    pt_preco("ref25", &(peditor.get)(b"boom2"));
    (peditor.models_set)(b"boom2", &[pt_j(br#"{"id":"m9"}"#)]);
    pt_pprov("ref26", &pcell.borrow());
    (peditor.add)(&plugin_transform::ProviderRecord {
        provider: pt_j(br#"{"id":"p9"}"#),
        models: vec![],
        source_connection: Some(pt_s(b"conn")),
    });
    pt_pprov("ref27", &pcell.borrow());
    (peditor.models_remove)(b"boom2", b"m9");
    pt_pprov("ref28", &pcell.borrow());
    let mcell = Rc::new(RefCell::new(plugin_transform::ModelState {
        models: vec![(pt_v(b"p1"), vec![(pt_v(b"m1"), pt_j(br#"{"id":"m1"}"#))])],
        default_model: None,
        providers: vec![],
    }));
    let meditor = plugin_transform::model_editor_ref(&mcell);
    (meditor.default_set)(b"p1", b"m1");
    pt_pmodel("ref29", &mcell.borrow());
    pt_try(
        "ref30",
        (meditor.update)(b"p1", b"m1", pt_upd_fail(b"ref-model-boom")),
    );
    pt_pmodel("ref31", &mcell.borrow());
    pt_pjl("ref32", &(meditor.list)(None));
    let _ = (meditor.update)(b"p1", b"m2", pt_upd_id());
    pt_pmodel("ref33", &mcell.borrow());
    (meditor.remove)(b"p1", b"m1");
    pt_pmodel("ref34", &mcell.borrow());
    pt_pdm("ref35", &(meditor.default_get)());
    pt_pjl(
        "ref36",
        &(meditor.provider_list)()
            .iter()
            .map(pt_record_json)
            .collect::<Vec<Json>>(),
    );
    // ---- create_registry / registry reads / seed_json ----
    let on_event_log: PtLog = Rc::new(RefCell::new(vec![]));
    let on_event_log2 = on_event_log.clone();
    let registry = plugin_transform::create_registry(
        Some(pt_full_seed()),
        Some(Rc::new(move |event: &[u8]| {
            pt_push(&on_event_log2, event);
            Ok(())
        })),
    );
    pt_print_registry("cre01", &registry);
    pt_pss("cre02", &on_event_log.borrow());
    pt_reg_seed("cre03", &registry);
    let mut dispose_slot = pt_noop_dispose();
    pt_store_dispose(
        "cre04",
        plugin_transform_state::transform(
            &registry.providers,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::ProviderEditor>()
                    .unwrap();
                (editor.add)(&plugin_transform::ProviderRecord {
                    provider: pt_j(br#"{"id":"p3"}"#),
                    models: vec![(pt_v(b"m9"), pt_j(br#"{"id":"m9"}"#))],
                    source_connection: None,
                });
                (editor.update)(
                    b"p1",
                    Rc::new(|current: &Json| {
                        Ok(plugin_transform::set_field(
                            b"name",
                            pt_s(b"P1-renamed"),
                            current.clone(),
                        ))
                    }),
                )
            }),
        ),
        &mut dispose_slot,
    );
    pt_reg_providers("cre05", &registry);
    pt_pprov(
        "cre06",
        &plugin_transform::registry_models(&registry)
            .unwrap()
            .providers,
    );
    pt_reg_seed("cre07", &registry);
    pt_pss("cre08", &plugin_transform::registry_events(&registry));
    pt_pss("cre09", &on_event_log.borrow());
    pt_try("cre10", dispose_slot());
    pt_print_registry("cre11", &registry);
    pt_reg_seed("cre12", &registry);
    pt_pss("cre13", &on_event_log.borrow());
    let registry = plugin_transform::create_registry(None, None);
    pt_print_registry("cre20", &registry);
    pt_reg_seed("cre21", &registry);
    let registry2 =
        plugin_transform::create_registry(Some(pt_s(b"not-object")), None);
    pt_print_registry("cre22", &registry2);
    pt_reg_seed("cre23", &registry2);
    let registry3 = plugin_transform::create_registry(
        Some(pt_j(
            br#"{"agent":"x","command":1,"skill":null,"provider":[],"model":"y"}"#,
        )),
        None,
    );
    pt_print_registry("cre24", &registry3);
    pt_reg_seed("cre25", &registry3);
    let registry4 = plugin_transform::create_registry(
        Some(pt_j(
            br#"{"agent":{"agents":[{"id":"a1"}],"default":"a1"},"command":[{"name":"c1","extra":1}],"skill":[{"id":"s1"}],"provider":[{"provider":{"id":"p1"},"models":[{"id":"m1"}]}],"model":{"models":{"p1":[{"id":"m1"}]}}}"#,
        )),
        None,
    );
    pt_print_registry("cre26", &registry4);
    pt_reg_seed("cre27", &registry4);
    let registry5 = plugin_transform::create_registry(
        Some(pt_o(vec![
            pt_kv(b"agent", pt_j(br#"{"agents":{"a":{"id":"a"}},"default":"a"}"#)),
            pt_kv(
                b"agent",
                pt_j(br#"{"agents":{},"default":"dup-ignored"}"#),
            ),
        ])),
        None,
    );
    pt_reg_agents("cre28", &registry5);
    // ---- apply_snapshot ----
    let report_log: PtLog = Rc::new(RefCell::new(vec![]));
    let report_calls = Rc::new(Cell::new(0i64));
    fn pt_apply(
        label: &str,
        registry: &plugin_transform::DomainRegistry,
        report_log: &PtLog,
        report_calls: &Rc<Cell<i64>>,
        snapshot: &Json,
        slot: &mut PtDispose,
    ) {
        let report_log = report_log.clone();
        let report_calls = report_calls.clone();
        let report: Rc<dyn Fn(&[u8], &[u8]) -> Result<(), Vec<u8>> + Drop + 'static> =
            Rc::new(move |state: &[u8], cause: &[u8]| {
                report_calls.set(report_calls.get() + 1);
                pt_push(&report_log, &pt_cat(&[state, b":", cause]));
                Ok(())
            });
        pt_store_dispose(
            label,
            plugin_transform::apply_snapshot(registry, report, snapshot),
            slot,
        );
    }
    let on_event_log: PtLog = Rc::new(RefCell::new(vec![]));
    let on_event_log2 = on_event_log.clone();
    let registry = plugin_transform::create_registry(
        Some(pt_full_seed()),
        Some(Rc::new(move |event: &[u8]| {
            pt_push(&on_event_log2, event);
            Ok(())
        })),
    );
    let snapshot = pt_j(
        br#"{"agent":{"agents":{"plan":{"id":"plan","mode":"subagent","extra":1},"newagent":{"id":"newagent"}},"default":"newagent"},"command":{"c1":{"name":"c1","description":"new-desc","extra":"dropped"},"c2":{"name":"c2"}},"skill":{"s1":{"id":"s1"},"s2":{"id":"s2","content":"body"}},"provider":{"p1":{"provider":{"id":"p1","name":"replaced"},"models":{"m2":{"id":"m2"}},"sourceConnection":null},"p3":{"provider":{"id":"p3"},"models":[{"id":"m9"}]}},"model":{"models":{"p1":{"m1":{"id":"m1","x":1},"mnew":{"id":"mnew"}},"ghostp":{"gm":{"id":"gm"}}},"defaultModel":{"providerID":"p1","modelID":"mnew"}}}"#,
    );
    let mut dispose_slot = pt_noop_dispose();
    pt_apply(
        "snap01",
        &registry,
        &report_log,
        &report_calls,
        &snapshot,
        &mut dispose_slot,
    );
    pt_print_registry("snap02", &registry);
    pt_pss("snap03", &on_event_log.borrow());
    pt_pss("snap04", &report_log.borrow());
    pi("snap05", report_calls.get());
    pt_reg_seed("snap06", &registry);
    pt_try("snap07", dispose_slot());
    pt_print_registry("snap08", &registry);
    pt_pss("snap09", &on_event_log.borrow());
    pt_try("snap10", dispose_slot());
    pt_pss("snap11", &plugin_transform::registry_events(&registry));
    pt_pss("snap12", &report_log.borrow());
    pi("snap13", report_calls.get());
    pt_apply(
        "snap14",
        &registry,
        &report_log,
        &report_calls,
        &snapshot,
        &mut dispose_slot,
    );
    pt_pss("snap15", &plugin_transform::registry_events(&registry));
    pt_reg_agents("snap16", &registry);
    pt_try("snap17", dispose_slot());
    pt_pss("snap18", &plugin_transform::registry_events(&registry));
    // identical snapshots / empty domains / default projection
    let seed = pt_j(
        br#"{"agent":{"agents":{"build":{"id":"build"}},"default":"build"},"command":{"c1":{"name":"c1"}},"skill":{"s1":{"id":"s1","content":"b"}},"provider":{"p1":{"provider":{"id":"p1"},"models":{}}},"model":{"models":{"p1":{"m1":{"id":"m1"}}},"defaultModel":{"providerID":"p1","modelID":"m1"}}}"#,
    );
    let identical = seed.clone();
    let registry = plugin_transform::create_registry(Some(seed.clone()), None);
    let mut d1 = pt_noop_dispose();
    let mut d2 = pt_noop_dispose();
    pt_apply("snap20", &registry, &report_log, &report_calls, &identical, &mut d1);
    pt_pss("snap21", &plugin_transform::registry_events(&registry));
    pt_apply("snap22", &registry, &report_log, &report_calls, &identical, &mut d2);
    pt_pss("snap23", &plugin_transform::registry_events(&registry));
    pt_try("snap24", d2());
    pt_pss("snap25", &plugin_transform::registry_events(&registry));
    pt_try("snap26", d1());
    pt_pss("snap27", &plugin_transform::registry_events(&registry));
    pt_pss("snap28", &report_log.borrow());
    let registry2 = plugin_transform::create_registry(Some(seed.clone()), None);
    let empty_domains = pt_j(br#"{"agent":{},"provider":{},"model":{}}"#);
    pt_apply("snap30", &registry2, &report_log, &report_calls, &empty_domains, &mut d1);
    pt_pss("snap31", &plugin_transform::registry_events(&registry2));
    pt_apply("snap32", &registry2, &report_log, &report_calls, &empty_domains, &mut d2);
    pt_pss("snap33", &plugin_transform::registry_events(&registry2));
    pt_try("snap34", d2());
    pt_try("snap35", d1());
    pt_pss("snap36", &plugin_transform::registry_events(&registry2));
    let registry3 = plugin_transform::create_registry(Some(seed.clone()), None);
    pt_apply(
        "snap40",
        &registry3,
        &report_log,
        &report_calls,
        &pt_j(br#"{"agent":{"agents":{},"default":"ghost1"}}"#),
        &mut d1,
    );
    pt_pss("snap41", &plugin_transform::registry_events(&registry3));
    pt_reg_agents("snap42", &registry3);
    pt_apply(
        "snap43",
        &registry3,
        &report_log,
        &report_calls,
        &pt_j(br#"{"agent":{"agents":{},"default":"ghost2"}}"#),
        &mut d2,
    );
    pt_pss("snap44", &plugin_transform::registry_events(&registry3));
    pt_reg_agents("snap45", &registry3);
    pt_try("snap46", d2());
    pt_pss("snap47", &plugin_transform::registry_events(&registry3));
    pt_reg_agents("snap48", &registry3);
    pt_try("snap49", d1());
    pt_pss("snap50", &plugin_transform::registry_events(&registry3));
    pt_reg_agents("snap51", &registry3);
    // missing domains / non-object / wrong types / key mismatch
    let registry = plugin_transform::create_registry(Some(pt_full_seed()), None);
    pt_apply(
        "snap60",
        &registry,
        &report_log,
        &report_calls,
        &pt_j(br#"{"agent":{"agents":{"x":{"id":"x"}}}}"#),
        &mut d1,
    );
    pt_print_registry("snap61", &registry);
    pt_try("snap62", d1());
    pt_pss("snap63", &plugin_transform::registry_events(&registry));
    for (i, snap) in [
        pt_s(b"x"),
        pt_a(vec![pt_j(br#"{"agent":{}}"#)]),
        Json::Null,
        pt_o(vec![]),
    ]
    .iter()
    .enumerate()
    {
        let registry = plugin_transform::create_registry(Some(pt_full_seed()), None);
        let mut d = pt_noop_dispose();
        pt_apply(
            &format!("snap7{}", i * 3),
            &registry,
            &report_log,
            &report_calls,
            snap,
            &mut d,
        );
        pt_pss(
            &format!("snap7{}", i * 3 + 1),
            &plugin_transform::registry_events(&registry),
        );
        pt_try(&format!("snap7{}", i * 3 + 2), d());
    }
    let registry2 = plugin_transform::create_registry(Some(pt_full_seed()), None);
    let wrong = pt_j(br#"{"agent":"x","command":1,"skill":null,"provider":"y","model":[]}"#);
    pt_apply("snap85", &registry2, &report_log, &report_calls, &wrong, &mut d1);
    pt_pss("snap86", &plugin_transform::registry_events(&registry2));
    pt_print_registry("snap87", &registry2);
    pt_apply("snap88", &registry2, &report_log, &report_calls, &wrong, &mut d2);
    pt_pss("snap89", &plugin_transform::registry_events(&registry2));
    pt_try("snap90", d2());
    pt_pss("snap91", &plugin_transform::registry_events(&registry2));
    pt_try("snap92", d1());
    pt_pss("snap93", &plugin_transform::registry_events(&registry2));
    let registry3 = plugin_transform::create_registry(Some(pt_full_seed()), None);
    pt_apply(
        "snap95",
        &registry3,
        &report_log,
        &report_calls,
        &pt_j(
            br#"{"agent":{"agents":{"keyname":{"id":"value-id"}}},"command":{"wrongkey":{"name":"real-cmd","description":"d"}},"skill":{"wrongkey":{"id":"real-skill"}},"provider":{"wrongkey":{"provider":{"id":"real-provider"},"models":{}},"nullprov":{"provider":null,"models":{}}},"model":{"models":{"p1":{"rawmodel":"not-object"}}}}"#,
        ),
        &mut d1,
    );
    pt_print_registry("snap96", &registry3);
    pt_try("snap97", d1());
    pt_pss("snap98", &plugin_transform::registry_events(&registry3));
    let registry4 = plugin_transform::create_registry(Some(pt_full_seed()), None);
    pt_apply(
        "snap100",
        &registry4,
        &report_log,
        &report_calls,
        &pt_j(
            br#"{"command":[{"name":"arr-cmd","extra":1}],"skill":[{"id":"arr-skill"}],"provider":[{"provider":{"id":"arr-provider"},"models":[{"id":"am"}]}]}"#,
        ),
        &mut d1,
    );
    pt_print_registry("snap101", &registry4);
    pt_try("snap102", d1());
    pt_pss("snap103", &plugin_transform::registry_events(&registry4));
    let registry5 = plugin_transform::create_registry(Some(pt_full_seed()), None);
    pt_apply(
        "snap105",
        &registry5,
        &report_log,
        &report_calls,
        &pt_j(
            br#"{"agent":{"agents":[{"id":"arr-agent"},{"name":"no id filtered"}]},"model":{"models":{"p1":[{"id":"arr-model"},{"name":"no id filtered"}]}}}"#,
        ),
        &mut d1,
    );
    pt_reg_agents("snap106", &registry5);
    pt_reg_models("snap107", &registry5);
    pt_pss("snap108", &plugin_transform::registry_events(&registry5));
    pt_try("snap109", d1());
    pt_pss("snap110", &plugin_transform::registry_events(&registry5));
    pt_pss("snap111", &report_log.borrow());
    pi("snap112", report_calls.get());
    // on_event throws during apply_snapshot: event is
    // appended before on_event runs
    let oe_log: PtLog = Rc::new(RefCell::new(vec![]));
    let oe_log2 = oe_log.clone();
    let registry6 = plugin_transform::create_registry(
        Some(pt_full_seed()),
        Some(Rc::new(move |event: &[u8]| {
            pt_push(&oe_log2, event);
            Err(pt_v(b"on-event-boom"))
        })),
    );
    let mut d6 = pt_noop_dispose();
    pt_apply(
        "snap120",
        &registry6,
        &report_log,
        &report_calls,
        &snapshot,
        &mut d6,
    );
    pt_pss("snap121", &plugin_transform::registry_events(&registry6));
    pt_pss("snap122", &oe_log.borrow());
    pt_pss("snap123", &report_log.borrow());
    pi("snap124", report_calls.get());
    pt_try("snap125", d6());
    pt_pss("snap126", &plugin_transform::registry_events(&registry6));
    // ---- State.transform per domain ----
    let registry = plugin_transform::create_registry(Some(pt_full_seed()), None);
    let mut d_agent = pt_noop_dispose();
    let mut d_command = pt_noop_dispose();
    let mut d_skill = pt_noop_dispose();
    let mut d_provider = pt_noop_dispose();
    let mut d_model = pt_noop_dispose();
    pt_store_dispose(
        "tr01",
        plugin_transform_state::transform(
            &registry.agents,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::AgentEditor>()
                    .unwrap();
                (editor.update)(b"via-transform", pt_upd_id())?;
                (editor.default)(Some(pt_v(b"via-transform")));
                Ok(())
            }),
        ),
        &mut d_agent,
    );
    pt_reg_agents("tr02", &registry);
    pt_pss("tr03", &plugin_transform::registry_events(&registry));
    pt_store_dispose(
        "tr04",
        plugin_transform_state::transform(
            &registry.commands,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::CommandEditor>()
                    .unwrap();
                (editor.add)(&pt_j(br#"{"name":"via-transform","extra":1}"#));
                Ok(())
            }),
        ),
        &mut d_command,
    );
    pt_reg_commands("tr05", &registry);
    pt_store_dispose(
        "tr06",
        plugin_transform_state::transform(
            &registry.skills,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::SkillEditor>()
                    .unwrap();
                (editor.add)(&pt_j(br#"{"id":"via-transform"}"#));
                Ok(())
            }),
        ),
        &mut d_skill,
    );
    pt_reg_skills("tr07", &registry);
    pt_store_dispose(
        "tr08",
        plugin_transform_state::transform(
            &registry.providers,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::ProviderEditor>()
                    .unwrap();
                (editor.models_update)(b"new-provider", b"m1", pt_upd_id())
            }),
        ),
        &mut d_provider,
    );
    pt_reg_providers("tr09", &registry);
    pt_store_dispose(
        "tr10",
        plugin_transform_state::transform(
            &registry.models,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::ModelEditor>()
                    .unwrap();
                (editor.update)(b"p1", b"via-transform", pt_upd_id())?;
                (editor.default_set)(b"p1", b"via-transform");
                Ok(())
            }),
        ),
        &mut d_model,
    );
    pt_reg_models("tr11", &registry);
    pt_pss("tr12", &plugin_transform::registry_events(&registry));
    pt_try("tr13", d_agent());
    pt_try("tr14", d_command());
    pt_try("tr15", d_skill());
    pt_try("tr16", d_provider());
    pt_try("tr17", d_model());
    pt_print_registry("tr18", &registry);
    // ungrouped throw: registration raises, reads re-raise
    let registry = plugin_transform::create_registry(Some(pt_full_seed()), None);
    let runs = Rc::new(Cell::new(0i64));
    let partial_calls = Rc::new(Cell::new(0i64));
    let runs2 = runs.clone();
    let partial_calls2 = partial_calls.clone();
    pt_try(
        "tr20",
        plugin_transform_state::transform(
            &registry.agents,
            Rc::new(move |editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::AgentEditor>()
                    .unwrap();
                runs2.set(runs2.get() + 1);
                let partial_calls3 = partial_calls2.clone();
                (editor.update)(
                    b"partial",
                    Rc::new(move |current: &Json| {
                        partial_calls3.set(partial_calls3.get() + 1);
                        Ok(current.clone())
                    }),
                )?;
                (editor.update)(b"boom", pt_upd_fail(b"transform-boom"))
            }),
        )
        .map(|_| ()),
    );
    pi("tr21", runs.get());
    pi("tr22", partial_calls.get());
    pt_pss("tr23", &plugin_transform::registry_events(&registry));
    pt_reg_agents("tr24", &registry);
    pi("tr25", runs.get());
    pt_reg_agents("tr26", &registry);
    pi("tr27", runs.get());
    pi("tr28", partial_calls.get());
    pt_reg_commands("tr29", &registry);
    pt_pss("tr30", &plugin_transform::registry_events(&registry));
    pt_reg_seed("tr31", &registry);
    let registry2 = plugin_transform::create_registry(Some(pt_full_seed()), None);
    let runs2 = Rc::new(Cell::new(0i64));
    let runs2b = runs2.clone();
    pt_try(
        "tr32",
        plugin_transform_state::transform(
            &registry2.providers,
            Rc::new(move |editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::ProviderEditor>()
                    .unwrap();
                runs2b.set(runs2b.get() + 1);
                (editor.update)(b"boom-provider", pt_upd_fail(b"transform-provider-boom"))
            }),
        )
        .map(|_| ()),
    );
    pi("tr33", runs2.get());
    pt_reg_providers("tr34", &registry2);
    pi("tr35", runs2.get());
    pt_pss("tr36", &plugin_transform::registry_events(&registry2));
    pt_reg_models("tr37", &registry2);
    // on_event throws at transform registration
    let oe_log: PtLog = Rc::new(RefCell::new(vec![]));
    let oe_log2 = oe_log.clone();
    let registry3 = plugin_transform::create_registry(
        Some(pt_full_seed()),
        Some(Rc::new(move |event: &[u8]| {
            pt_push(&oe_log2, event);
            Err(pt_v(b"on-event-boom"))
        })),
    );
    let mut dispose_slot = pt_noop_dispose();
    pt_store_dispose(
        "tr40",
        plugin_transform_state::transform(
            &registry3.providers,
            Rc::new(|editor: &crate::plugin_transform_state::EditorValue| {
                let editor = editor
                    .downcast_ref::<plugin_transform::ProviderEditor>()
                    .unwrap();
                (editor.update)(
                    b"p1",
                    Rc::new(|current: &Json| {
                        Ok(plugin_transform::set_field(
                            b"name",
                            pt_s(b"renamed"),
                            current.clone(),
                        ))
                    }),
                )
            }),
        ),
        &mut dispose_slot,
    );
    pt_pss("tr41", &plugin_transform::registry_events(&registry3));
    pt_pss("tr42", &oe_log.borrow());
    pt_reg_providers("tr43", &registry3);
    pt_pss("tr44", &plugin_transform::registry_events(&registry3));
    pt_try("tr45", dispose_slot());
    pt_pss("tr46", &plugin_transform::registry_events(&registry3));
    pt_reg_providers("tr47", &registry3);
    p("done", b"plugin_transform");
}

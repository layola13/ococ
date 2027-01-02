// mcp_resilience + mcp_types: scenario fragment, assumes
// hex/p/po/pj and crate::{json, sha256, kv, mcp_types,
// mcp_resilience} modules declared. Output lines
// prefixed mcp_, mirroring oracle_mcp.inc.
pub fn run_mcp() {
    use crate::json::Json;
    use crate::mcp_resilience as r;
    use crate::mcp_types as mt;

    fn pi(label: &str, n: i64) {
        println!("{} {}", label, n);
    }
    fn pb(label: &str, b: bool) {
        println!("{} {}", label, b);
    }
    fn js(s: &[u8]) -> Json {
        Json::String(Vec::from(s))
    }
    fn jn(s: &[u8]) -> Json {
        Json::Number(Vec::from(s))
    }
    fn jb(b: bool) -> Json {
        Json::Bool(b)
    }
    fn jobj(fields: Vec<(Vec<u8>, Json)>) -> Json {
        Json::Object(fields)
    }
    fn jarr(items: Vec<Json>) -> Json {
        Json::Array(items)
    }
    fn f(key: &[u8], value: Json) -> (Vec<u8>, Json) {
        (Vec::from(key), value)
    }
    fn retry(failures: i64, retry_at: i64) -> r::Retry {
        r::Retry {
            failures,
            retry_at,
        }
    }
    fn show_retry(label: &str, value: &Option<r::Retry>) {
        match value {
            None => println!("{} None", label),
            Some(value) => {
                pi(&format!("{}.failures", label), value.failures);
                pi(&format!("{}.retry_at", label), value.retry_at);
            }
        }
    }
    let max_int: i64 = 4611686018427387903;
    let min_int: i64 = -4611686018427387904;

    // ---- constants ----
    pi("mcp_const_backoff", r::BACKOFF_MS);
    pi("mcp_const_max_backoff", r::MAX_BACKOFF_MS);
    pi("mcp_const_cold_backoff", r::COLD_START_BACKOFF_MS);
    pi("mcp_const_cold_retries", r::COLD_START_RETRIES);
    p("mcp_const_prefix", r::SAVED_PREFIX);
    pi("mcp_const_ttl", r::SAVED_TTL_MS);

    // ---- next_retry ----
    let nr_cases: Vec<(Option<r::Retry>, i64)> = vec![
        (None, 0),
        (None, 1000),
        (Some(retry(0, 0)), 5000),
        (Some(retry(1, 0)), 5000),
        (Some(retry(2, 0)), 5000),
        (Some(retry(3, 0)), 5000),
        (Some(retry(4, 0)), 5000),
        (Some(retry(5, 0)), 5000),
        (Some(retry(10, 0)), 5000),
        (Some(retry(13, 0)), 5000),
        (Some(retry(14, 0)), 5000),
        (Some(retry(60, 0)), 5000),
        (Some(retry(61, 0)), 5000),
        (Some(retry(62, 0)), 5000),
        (Some(retry(63, 0)), 5000),
        (Some(retry(64, 0)), 5000),
        (Some(retry(100, 0)), 5000),
        (Some(retry(127, 0)), 5000),
        (Some(retry(128, 0)), 5000),
        (Some(retry(-1, 0)), 5000),
        (Some(retry(-2, 0)), 5000),
        (Some(retry(-3, 0)), 5000),
        (Some(retry(-63, 0)), 5000),
        (Some(retry(-64, 0)), 5000),
        (Some(retry(-65, 0)), 5000),
        (Some(retry(max_int, 0)), 5000),
        (Some(retry(max_int - 1, 0)), 5000),
        (Some(retry(min_int, 0)), 5000),
        (None, max_int),
        (None, min_int),
        (Some(retry(3, 0)), max_int),
        (Some(retry(61, 0)), max_int),
        (Some(retry(0, 999)), -5000),
    ];
    for (i, (prev, now)) in nr_cases.iter().enumerate() {
        show_retry(
            &format!("mcp_nr{}", i),
            &Some(r::next_retry(prev, *now)),
        );
    }

    // ---- next_cold_start_retry ----
    let cold_cases: Vec<(Option<r::Retry>, i64)> = vec![
        (None, 0),
        (None, 7000),
        (Some(retry(0, 0)), 7000),
        (Some(retry(1, 0)), 7000),
        (Some(retry(2, 0)), 7000),
        (Some(retry(3, 0)), 7000),
        (Some(retry(4, 0)), 7000),
        (Some(retry(5, 0)), 7000),
        (Some(retry(6, 0)), 7000),
        (Some(retry(7, 0)), 7000),
        (Some(retry(100, 0)), 7000),
        (None, max_int),
        (Some(retry(5, 0)), max_int),
        (None, min_int),
        (Some(retry(2, 0)), -100000),
    ];
    for (i, (prev, now)) in cold_cases.iter().enumerate() {
        show_retry(
            &format!("mcp_cold{}", i),
            &r::next_cold_start_retry(prev, *now),
        );
    }

    // ---- canonical_json ----
    let canon_cases: Vec<Json> = vec![
        Json::Null,
        jb(true),
        jb(false),
        jn(b"0"),
        jn(b"-0"),
        jn(b"1e2"),
        jn(b"007"),
        jn(b"1.50"),
        js(b""),
        js(b"a\"b\\c\nd"),
        js(b"\xff\x01\x7f"),
        jarr(vec![]),
        jobj(vec![]),
        jarr(vec![jn(b"3"), jn(b"1"), js(b"x")]),
        jobj(vec![f(b"b", jn(b"1")), f(b"a", jn(b"2"))]),
        jobj(vec![
            f(b"b", jn(b"1")),
            f(b"a", jn(b"2")),
            f(b"b", jn(b"3")),
            f(b"a", jn(b"4")),
            f(b"b", jn(b"5")),
        ]),
        jobj(vec![
            f(
                b"z",
                jobj(vec![
                    f(b"y", jn(b"1")),
                    f(
                        b"x",
                        jarr(vec![jobj(vec![
                            f(b"b", jb(true)),
                            f(b"a", Json::Null),
                        ])]),
                    ),
                ]),
            ),
            f(b"a", js(b"s")),
        ]),
        jobj(vec![
            f(b"\xff", jn(b"1")),
            f(b"a", jn(b"2")),
            f(b"", jn(b"3")),
            f(b"A", jn(b"4")),
            f(b"a\x00", jn(b"5")),
        ]),
        jarr(vec![
            jobj(vec![f(b"k2", jn(b"2")), f(b"k1", jn(b"1"))]),
            jobj(vec![f(b"k1", jn(b"9"))]),
        ]),
        jobj(vec![
            f(b"a\"b", jn(b"1")),
            f(b"a\\b", jn(b"2")),
            f(b"a\nb", jn(b"3")),
        ]),
        jobj(vec![
            f(b"10", jn(b"1")),
            f(b"2", jn(b"2")),
            f(b"1", jn(b"3")),
        ]),
    ];
    for (i, value) in canon_cases.iter().enumerate() {
        p(&format!("mcp_canon{}", i), &r::canonical_json(value));
    }

    // ---- saved_key ----
    fn remote(
        url: &[u8],
        headers: Option<Vec<(Vec<u8>, Vec<u8>)>>,
        codemode: Option<bool>,
        identity: Option<Vec<u8>>,
        disabled: Option<bool>,
    ) -> mt::ServerConfig {
        mt::ServerConfig::Remote(mt::Remote {
            url: Vec::from(url),
            headers,
            identity,
            disabled,
            codemode,
        })
    }
    fn local(
        command: Vec<Vec<u8>>,
        environment: Option<Vec<(Vec<u8>, Vec<u8>)>>,
        codemode: Option<bool>,
        cwd: Option<Vec<u8>>,
        disabled: Option<bool>,
    ) -> mt::ServerConfig {
        mt::ServerConfig::Local(mt::Local {
            command,
            cwd,
            environment,
            disabled,
            codemode,
        })
    }
    fn pair(a: &[u8], b: &[u8]) -> (Vec<u8>, Vec<u8>) {
        (Vec::from(a), Vec::from(b))
    }
    fn cmd(parts: &[&[u8]]) -> Vec<Vec<u8>> {
        parts.iter().map(|part| Vec::from(*part)).collect()
    }
    fn sk(
        label: &str,
        workspace_id: Option<&[u8]>,
        credential: Option<&[u8]>,
        cwd: Option<&[u8]>,
        config: &mt::ServerConfig,
    ) {
        p(label, &r::saved_key(workspace_id, credential, cwd, config));
    }
    let r0 = remote(b"https://example.com/mcp", None, None, None, None);
    sk("mcp_sk_r0", None, None, None, &r0);
    sk("mcp_sk_r_ws", Some(b"ws1"), None, None, &r0);
    sk("mcp_sk_r_ws_empty", Some(b""), None, None, &r0);
    sk("mcp_sk_r_cred", None, Some(b"cred1"), None, &r0);
    sk("mcp_sk_r_cred_empty", None, Some(b""), None, &r0);
    sk("mcp_sk_r_cwd_ignored", None, None, Some(b"/tmp/x"), &r0);
    sk(
        "mcp_sk_r_code_true",
        None, None, None,
        &remote(b"https://e/mcp", None, Some(true), None, None),
    );
    sk(
        "mcp_sk_r_code_false",
        None, None, None,
        &remote(b"https://e/mcp", None, Some(false), None, None),
    );
    sk(
        "mcp_sk_r_code_none",
        None, None, None,
        &remote(b"https://e/mcp", None, None, None, None),
    );
    sk(
        "mcp_sk_r_hdr_empty",
        None, None, None,
        &remote(b"https://e/mcp", Some(vec![]), None, None, None),
    );
    sk(
        "mcp_sk_r_hdr_one",
        None, None, None,
        &remote(
            b"https://e/mcp",
            Some(vec![pair(b"Authorization", b"Bearer x")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_r_hdr_order",
        None, None, None,
        &remote(
            b"https://e/mcp",
            Some(vec![pair(b"b", b"2"), pair(b"a", b"1")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_r_hdr_order_rev",
        None, None, None,
        &remote(
            b"https://e/mcp",
            Some(vec![pair(b"a", b"1"), pair(b"b", b"2")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_r_hdr_dup",
        None, None, None,
        &remote(
            b"https://e/mcp",
            Some(vec![pair(b"a", b"1"), pair(b"a", b"2")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_r_hdr_dup_rev",
        None, None, None,
        &remote(
            b"https://e/mcp",
            Some(vec![pair(b"a", b"2"), pair(b"a", b"1")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_r_identity",
        None, None, None,
        &remote(
            b"https://e/mcp",
            None, None,
            Some(Vec::from(&b"id1"[..])),
            None,
        ),
    );
    sk(
        "mcp_sk_r_disabled",
        None, None, None,
        &remote(b"https://e/mcp", None, None, None, Some(true)),
    );
    // Oracle oauth Oauth_disabled: projected out of
    // mcp_types, hashes as Null either way.
    sk(
        "mcp_sk_r_oauth_off",
        None, None, None,
        &remote(b"https://e/mcp", None, None, None, None),
    );
    sk(
        "mcp_sk_r_url_empty",
        None, None, None,
        &remote(b"", None, None, None, None),
    );
    sk(
        "mcp_sk_r_all",
        Some(b"w"), Some(b"c"), None,
        &remote(
            b"https://e/mcp?q=1",
            Some(vec![pair(b"x", b"y")]),
            Some(false), None, None,
        ),
    );
    sk(
        "mcp_sk_l0",
        None, None, None,
        &local(cmd(&[b"npx", b"-y", b"server"]), None, None, None, None),
    );
    sk(
        "mcp_sk_l_empty_cmd",
        None, None, None,
        &local(cmd(&[]), None, None, None, None),
    );
    let l_one = local(cmd(&[b"run"]), None, None, None, None);
    sk("mcp_sk_l_one", None, None, None, &l_one);
    sk("mcp_sk_l_ws", Some(b"ws1"), None, None, &l_one);
    sk("mcp_sk_l_cwd", None, None, Some(b"/home/u/proj"), &l_one);
    sk("mcp_sk_l_cwd_empty", None, None, Some(b""), &l_one);
    sk(
        "mcp_sk_l_cfg_cwd_ignored",
        None, None, None,
        &local(
            cmd(&[b"run"]),
            None, None,
            Some(Vec::from(&b"/cfg"[..])),
            None,
        ),
    );
    sk("mcp_sk_l_cred_ignored", None, Some(b"cred1"), None, &l_one);
    sk(
        "mcp_sk_l_env_empty",
        None, None, None,
        &local(cmd(&[b"run"]), Some(vec![]), None, None, None),
    );
    sk(
        "mcp_sk_l_env",
        None, None, None,
        &local(
            cmd(&[b"run"]),
            Some(vec![pair(b"B", b"2"), pair(b"A", b"1")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_l_env_rev",
        None, None, None,
        &local(
            cmd(&[b"run"]),
            Some(vec![pair(b"A", b"1"), pair(b"B", b"2")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_l_env_dup",
        None, None, None,
        &local(
            cmd(&[b"run"]),
            Some(vec![pair(b"A", b"1"), pair(b"A", b"2")]),
            None, None, None,
        ),
    );
    sk(
        "mcp_sk_l_code_true",
        None, None, None,
        &local(cmd(&[b"run"]), None, Some(true), None, None),
    );
    sk(
        "mcp_sk_l_code_false",
        None, None, None,
        &local(cmd(&[b"run"]), None, Some(false), None, None),
    );
    sk(
        "mcp_sk_l_disabled",
        None, None, None,
        &local(cmd(&[b"run"]), None, None, None, Some(true)),
    );
    sk(
        "mcp_sk_l_all",
        Some(b"w"), None, Some(b"/p"),
        &local(
            cmd(&[b"a", b"b c", b""]),
            Some(vec![pair(b"K", b"V")]),
            None, None, None,
        ),
    );

    // ---- tool_to_json / encode_saved ----
    fn tool(
        name: &[u8],
        input_schema: Json,
        title: Option<Vec<u8>>,
        description: Option<Vec<u8>>,
        output_schema: Option<Json>,
        annotations: Option<Json>,
        meta: Option<Json>,
        codemode: bool,
        server: &[u8],
    ) -> mt::Tool {
        mt::Tool {
            server: Vec::from(server),
            name: Vec::from(name),
            title,
            description,
            input_schema,
            output_schema,
            annotations,
            meta,
            codemode,
        }
    }
    fn some_bytes(s: &[u8]) -> Option<Vec<u8>> {
        Some(Vec::from(s))
    }
    let schema_obj = jobj(vec![f(b"type", js(b"object"))]);
    let t_full = tool(
        b"echo",
        schema_obj.clone(),
        some_bytes(b"T"),
        some_bytes(b"D"),
        Some(jobj(vec![f(b"type", js(b"string"))])),
        Some(jobj(vec![f(b"readOnly", jb(true))])),
        Some(jobj(vec![f(b"k", jn(b"1"))])),
        true,
        b"srv",
    );
    pj("mcp_tj_full", &r::tool_to_json(&t_full));
    pj(
        "mcp_tj_min",
        &r::tool_to_json(&tool(
            b"echo", schema_obj.clone(),
            None, None, None, None, None, true, b"srv",
        )),
    );
    pj(
        "mcp_tj_title_only",
        &r::tool_to_json(&tool(
            b"e", schema_obj.clone(),
            some_bytes(b""), None, None, None, None, true, b"srv",
        )),
    );
    pj(
        "mcp_tj_null_opts",
        &r::tool_to_json(&tool(
            b"e", jn(b"7"),
            None, None,
            Some(Json::Null),
            Some(jn(b"5")),
            Some(js(b"m")),
            true, b"srv",
        )),
    );
    pj(
        "mcp_tj_codemode_false",
        &r::tool_to_json(&tool(
            b"e", schema_obj.clone(),
            None, None, None, None, None, false, b"other",
        )),
    );
    let skill_dyn = mt::Skill {
        uri: Vec::from(&b"skill://a"[..]),
        frontmatter: jobj(vec![f(b"name", js(b"a"))]),
        resources: mt::Resources::Dynamic,
        raw: jobj(vec![f(b"uri", js(b"skill://a"))]),
    };
    let retained0 = r::Retained {
        tools: vec![],
        instructions: None,
        skills: vec![],
    };
    pj("mcp_enc0", &r::encode_saved(0, &retained0));
    pj("mcp_enc_neg", &r::encode_saved(-5, &retained0));
    pj("mcp_enc_max", &r::encode_saved(max_int, &retained0));
    pj(
        "mcp_enc_full",
        &r::encode_saved(
            1700000000000,
            &r::Retained {
                tools: vec![
                    t_full.clone(),
                    tool(
                        b"b", schema_obj.clone(),
                        None, None, None, None, None, true, b"srv",
                    ),
                ],
                instructions: some_bytes(b"do things"),
                skills: vec![skill_dyn.clone()],
            },
        ),
    );
    pj(
        "mcp_enc_instr_empty",
        &r::encode_saved(
            1,
            &r::Retained {
                tools: vec![],
                instructions: some_bytes(b""),
                skills: vec![],
            },
        ),
    );

    // ---- tool_of_json ----
    fn show_tool(label: &str, value: &Option<mt::Tool>) {
        match value {
            None => println!("{} None", label),
            Some(tool) => {
                p(&format!("{}.server", label), &tool.server);
                pb(&format!("{}.codemode", label), tool.codemode);
                pj(label, &r::tool_to_json(tool));
            }
        }
    }
    fn tof(label: &str, value: &Json) {
        show_tool(label, &r::tool_of_json(b"srv9", value));
    }
    tof(
        "mcp_tof_min",
        &jobj(vec![
            f(b"name", js(b"echo")),
            f(b"inputSchema", schema_obj.clone()),
        ]),
    );
    tof(
        "mcp_tof_full",
        &jobj(vec![
            f(b"name", js(b"echo")),
            f(b"title", js(b"T")),
            f(b"description", js(b"D")),
            f(b"inputSchema", schema_obj.clone()),
            f(b"outputSchema", jobj(vec![f(b"type", js(b"string"))])),
            f(b"annotations", jobj(vec![f(b"a", jb(false))])),
            f(b"_meta", jobj(vec![f(b"m", jn(b"2"))])),
            f(b"extra", jn(b"9")),
            f(b"codemode", jb(false)),
        ]),
    );
    tof("mcp_tof_nonobj", &js(b"x"));
    tof("mcp_tof_arr", &jarr(vec![]));
    tof(
        "mcp_tof_no_name",
        &jobj(vec![f(b"inputSchema", schema_obj.clone())]),
    );
    tof(
        "mcp_tof_name_num",
        &jobj(vec![
            f(b"name", jn(b"3")),
            f(b"inputSchema", schema_obj.clone()),
        ]),
    );
    tof("mcp_tof_no_schema", &jobj(vec![f(b"name", js(b"e"))]));
    tof(
        "mcp_tof_schema_str",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(b"inputSchema", js(b"object")),
        ]),
    );
    tof(
        "mcp_tof_schema_notype",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(b"inputSchema", jobj(vec![])),
        ]),
    );
    tof(
        "mcp_tof_schema_type_cap",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(
                b"inputSchema",
                jobj(vec![f(b"type", js(b"Object"))]),
            ),
        ]),
    );
    tof(
        "mcp_tof_schema_type_num",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(b"inputSchema", jobj(vec![f(b"type", jn(b"1"))])),
        ]),
    );
    tof(
        "mcp_tof_dup_name_first",
        &jobj(vec![
            f(b"name", js(b"first")),
            f(b"name", js(b"second")),
            f(b"inputSchema", schema_obj.clone()),
        ]),
    );
    tof(
        "mcp_tof_dup_name_bad_first",
        &jobj(vec![
            f(b"name", jn(b"1")),
            f(b"name", js(b"second")),
            f(b"inputSchema", schema_obj.clone()),
        ]),
    );
    tof(
        "mcp_tof_dup_type_first",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(
                b"inputSchema",
                jobj(vec![
                    f(b"type", js(b"object")),
                    f(b"type", js(b"string")),
                ]),
            ),
        ]),
    );
    tof(
        "mcp_tof_dup_type_bad_first",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(
                b"inputSchema",
                jobj(vec![
                    f(b"type", js(b"string")),
                    f(b"type", js(b"object")),
                ]),
            ),
        ]),
    );
    tof(
        "mcp_tof_dup_schema_first",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(b"inputSchema", schema_obj.clone()),
            f(
                b"inputSchema",
                jobj(vec![f(b"type", js(b"string"))]),
            ),
        ]),
    );
    tof(
        "mcp_tof_bad_opts",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(b"title", jn(b"1")),
            f(b"description", Json::Null),
            f(b"inputSchema", schema_obj.clone()),
            f(b"outputSchema", js(b"x")),
            f(b"annotations", jarr(vec![])),
            f(b"_meta", jn(b"4")),
        ]),
    );
    tof(
        "mcp_tof_null_opts",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(b"inputSchema", schema_obj.clone()),
            f(b"outputSchema", Json::Null),
            f(b"annotations", Json::Null),
            f(b"_meta", Json::Null),
        ]),
    );
    tof(
        "mcp_tof_schema_extra",
        &jobj(vec![
            f(b"name", js(b"e")),
            f(
                b"inputSchema",
                jobj(vec![
                    f(b"type", js(b"object")),
                    f(
                        b"properties",
                        jobj(vec![f(b"x", jobj(vec![]))]),
                    ),
                ]),
            ),
        ]),
    );

    // ---- decode_skill ----
    fn show_skill(label: &str, value: &Option<mt::Skill>) {
        match value {
            None => println!("{} None", label),
            Some(skill) => {
                p(&format!("{}.uri", label), &skill.uri);
                pj(&format!("{}.frontmatter", label), &skill.frontmatter);
                match &skill.resources {
                    mt::Resources::Dynamic => {
                        println!("{}.resources Dynamic", label)
                    }
                    mt::Resources::Files(files) => {
                        pi(&format!("{}.files.n", label), files.len() as i64);
                        for (i, file) in files.iter().enumerate() {
                            p(&format!("{}.f{}.uri", label, i), &file.uri);
                            p(
                                &format!("{}.f{}.digest", label, i),
                                &file.digest,
                            );
                            pi(&format!("{}.f{}.size", label, i), file.size);
                        }
                    }
                }
                pj(&format!("{}.raw", label), &skill.raw);
            }
        }
    }
    let fm = jobj(vec![
        f(b"name", js(b"sk")),
        f(b"description", js(b"d")),
    ]);
    fn skill_json(uri: Json, frontmatter: Json, resources: Json) -> Json {
        jobj(vec![
            f(b"uri", uri),
            f(b"frontmatter", frontmatter),
            f(b"resources", resources),
        ])
    }
    show_skill(
        "mcp_skill_dyn",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            js(b"dynamic"),
        )),
    );
    show_skill(
        "mcp_skill_files",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![
                jobj(vec![
                    f(b"uri", js(b"a.md")),
                    f(b"digest", js(b"sha256:x")),
                    f(b"size", jn(b"42")),
                ]),
                jobj(vec![
                    f(b"uri", js(b"b.md")),
                    f(b"digest", js(b"y")),
                    f(b"size", jn(b"-5")),
                    f(b"extra", jb(true)),
                ]),
            ]),
        )),
    );
    show_skill(
        "mcp_skill_files_empty",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![]),
        )),
    );
    show_skill(
        "mcp_skill_size_float",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![jobj(vec![
                f(b"uri", js(b"a")),
                f(b"digest", js(b"d")),
                f(b"size", jn(b"3.0")),
            ])]),
        )),
    );
    show_skill(
        "mcp_skill_size_frac",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![jobj(vec![
                f(b"uri", js(b"a")),
                f(b"digest", js(b"d")),
                f(b"size", jn(b"3.9")),
            ])]),
        )),
    );
    show_skill(
        "mcp_skill_size_exp",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![jobj(vec![
                f(b"uri", js(b"a")),
                f(b"digest", js(b"d")),
                f(b"size", jn(b"1e2")),
            ])]),
        )),
    );
    show_skill(
        "mcp_skill_size_huge",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![jobj(vec![
                f(b"uri", js(b"a")),
                f(b"digest", js(b"d")),
                f(b"size", jn(b"9007199254740992")),
            ])]),
        )),
    );
    show_skill(
        "mcp_skill_size_str",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![jobj(vec![
                f(b"uri", js(b"a")),
                f(b"digest", js(b"d")),
                f(b"size", js(b"42")),
            ])]),
        )),
    );
    show_skill(
        "mcp_skill_file_bad_one",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![
                jobj(vec![
                    f(b"uri", js(b"a")),
                    f(b"digest", js(b"d")),
                    f(b"size", jn(b"1")),
                ]),
                jobj(vec![
                    f(b"uri", js(b"b")),
                    f(b"size", jn(b"2")),
                ]),
            ]),
        )),
    );
    show_skill(
        "mcp_skill_file_nonobj",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jarr(vec![js(b"a")]),
        )),
    );
    show_skill(
        "mcp_skill_res_missing",
        &mt::decode_skill(&jobj(vec![
            f(b"uri", js(b"u")),
            f(b"frontmatter", fm.clone()),
        ])),
    );
    show_skill(
        "mcp_skill_res_other",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            js(b"static"),
        )),
    );
    show_skill(
        "mcp_skill_res_obj",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            fm.clone(),
            jobj(vec![]),
        )),
    );
    show_skill(
        "mcp_skill_no_uri",
        &mt::decode_skill(&jobj(vec![
            f(b"frontmatter", fm.clone()),
            f(b"resources", js(b"dynamic")),
        ])),
    );
    show_skill(
        "mcp_skill_uri_num",
        &mt::decode_skill(&skill_json(jn(b"1"), fm.clone(), js(b"dynamic"))),
    );
    show_skill(
        "mcp_skill_fm_no_name",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            jobj(vec![f(b"description", js(b"d"))]),
            js(b"dynamic"),
        )),
    );
    show_skill(
        "mcp_skill_fm_no_desc",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            jobj(vec![f(b"name", js(b"n"))]),
            js(b"dynamic"),
        )),
    );
    show_skill(
        "mcp_skill_fm_name_num",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            jobj(vec![
                f(b"name", jn(b"1")),
                f(b"description", js(b"d")),
            ]),
            js(b"dynamic"),
        )),
    );
    show_skill(
        "mcp_skill_fm_empty_strs",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            jobj(vec![
                f(b"name", js(b"")),
                f(b"description", js(b"")),
            ]),
            js(b"dynamic"),
        )),
    );
    show_skill(
        "mcp_skill_fm_nonobj",
        &mt::decode_skill(&skill_json(
            js(b"skill://a"),
            js(b"x"),
            js(b"dynamic"),
        )),
    );
    show_skill("mcp_skill_nonobj", &mt::decode_skill(&jarr(vec![])));
    show_skill(
        "mcp_skill_dup_uri",
        &mt::decode_skill(&jobj(vec![
            f(b"uri", js(b"first")),
            f(b"uri", js(b"second")),
            f(b"frontmatter", fm.clone()),
            f(b"resources", js(b"dynamic")),
        ])),
    );

    // ---- decode_saved ----
    fn show_retained(label: &str, value: &Option<r::Retained>) {
        match value {
            None => println!("{} None", label),
            Some(retained) => {
                pi(&format!("{}.tools.n", label), retained.tools.len() as i64);
                for (i, tool) in retained.tools.iter().enumerate() {
                    show_tool(
                        &format!("{}.t{}", label, i),
                        &Some(tool.clone()),
                    );
                }
                po(&format!("{}.instructions", label), &retained.instructions);
                pi(
                    &format!("{}.skills.n", label),
                    retained.skills.len() as i64,
                );
                for (i, skill) in retained.skills.iter().enumerate() {
                    show_skill(
                        &format!("{}.s{}", label, i),
                        &Some(skill.clone()),
                    );
                }
            }
        }
    }
    fn ds(label: &str, value: Option<&Json>) {
        show_retained(label, &r::decode_saved(b"srv9", value));
    }
    let good_tool = jobj(vec![
        f(b"name", js(b"echo")),
        f(b"inputSchema", schema_obj.clone()),
    ]);
    ds("mcp_ds_none", None);
    ds("mcp_ds_nonobj", Some(&jarr(vec![])));
    ds("mcp_ds_empty_obj", Some(&jobj(vec![])));
    ds(
        "mcp_ds_ok_empty",
        Some(&jobj(vec![
            f(b"updated", jn(b"123")),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_updated_str",
        Some(&jobj(vec![
            f(b"updated", js(b"123")),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_updated_null",
        Some(&jobj(vec![
            f(b"updated", Json::Null),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_updated_bool",
        Some(&jobj(vec![
            f(b"updated", jb(true)),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_updated_garbage_num",
        Some(&jobj(vec![
            f(b"updated", jn(b"abc")),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_updated_neg",
        Some(&jobj(vec![
            f(b"updated", jn(b"-9")),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_no_tools",
        Some(&jobj(vec![f(b"updated", jn(b"1"))])),
    );
    ds(
        "mcp_ds_tools_nonarr",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jobj(vec![])),
        ])),
    );
    ds(
        "mcp_ds_one_tool",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![good_tool.clone()])),
        ])),
    );
    ds(
        "mcp_ds_bad_tool_whole",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(
                b"tools",
                jarr(vec![
                    good_tool.clone(),
                    jobj(vec![f(b"name", js(b"x"))]),
                ]),
            ),
        ])),
    );
    ds(
        "mcp_ds_bad_tool_first",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![js(b"x"), good_tool.clone()])),
        ])),
    );
    ds(
        "mcp_ds_instructions",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![])),
            f(b"instructions", js(b"hi")),
        ])),
    );
    ds(
        "mcp_ds_instructions_nonstring",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![])),
            f(b"instructions", jn(b"5")),
        ])),
    );
    ds(
        "mcp_ds_skills_mixed",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![])),
            f(
                b"skills",
                jarr(vec![
                    skill_json(js(b"skill://a"), fm.clone(), js(b"dynamic")),
                    js(b"bad"),
                    skill_json(js(b"skill://b"), fm.clone(), js(b"dynamic")),
                ]),
            ),
        ])),
    );
    ds(
        "mcp_ds_skills_nonarr",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![])),
            f(b"skills", jobj(vec![])),
        ])),
    );
    ds(
        "mcp_ds_skills_missing",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![good_tool.clone()])),
        ])),
    );
    ds(
        "mcp_ds_dup_updated_bad_first",
        Some(&jobj(vec![
            f(b"updated", js(b"x")),
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_dup_updated_good_first",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"updated", js(b"x")),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_dup_tools_first",
        Some(&jobj(vec![
            f(b"updated", jn(b"1")),
            f(b"tools", jarr(vec![good_tool.clone()])),
            f(b"tools", jarr(vec![])),
        ])),
    );
    ds(
        "mcp_ds_roundtrip",
        Some(&r::encode_saved(
            999,
            &r::Retained {
                tools: vec![t_full.clone()],
                instructions: some_bytes(b"ins"),
                skills: vec![skill_dyn.clone()],
            },
        )),
    );

    // ---- prune SQL ----
    po(
        "mcp_prefix_end",
        &crate::kv::prefix_end(r::SAVED_PREFIX),
    );
    p("mcp_sql_text_prefix", &r::sql_text(r::SAVED_PREFIX));
    p("mcp_sql_text_quote", &r::sql_text(b"a'b\xff"));
    fn prune_case(label: &str, now: i64) {
        let mut captured: Vec<Vec<u8>> = Vec::new();
        {
            let mut exec = |sql: &[u8]| captured.push(Vec::from(sql));
            r::prune(now, &mut exec);
        }
        pi(&format!("{}.count", label), captured.len() as i64);
        p(label, &captured[0]);
    }
    prune_case("mcp_prune0", 0);
    prune_case("mcp_prune_now", 1700000000000);
    prune_case("mcp_prune_neg", -1000);
    prune_case("mcp_prune_ttl_edge", 2592000000);
    prune_case("mcp_prune_max", i64::MAX);
    prune_case("mcp_prune_min", i64::MIN);
}

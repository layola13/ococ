// managed_policy + permission managed subset: scenario
// fragment, assumes hex/p/po/pj and crate::json /
// crate::credential / crate::filename_util /
// crate::permission_managed / crate::managed_policy
// modules declared (auth_models too, as credential itself
// requires it). Output lines prefixed man_, mirroring
// oracle_man.inc line for line. Platform injection equals
// the oracle's actual values on this Linux machine
// (probe_man.out): os_type "Unix",
// platform_ignores_case false.
pub fn run_man() {
    use crate::auth_models::{CredentialEntry, CredentialValue};
    use crate::credential;
    use crate::json::Json;
    use crate::managed_policy as mp;
    use crate::permission_managed as pm;
    use std::cell::RefCell;
    use std::rc::Rc;

    let os_type: &[u8] = b"Unix";
    let pic = false;

    fn pi(label: &str, n: i64) {
        println!("{} {}", label, n);
    }
    fn pb(label: &str, b: bool) {
        println!("{} {}", label, b);
    }
    fn v(s: &[u8]) -> Vec<u8> {
        Vec::from(s)
    }
    fn js(s: &[u8]) -> Json {
        Json::String(v(s))
    }
    fn jn(s: &[u8]) -> Json {
        Json::Number(v(s))
    }
    fn jb(b: bool) -> Json {
        Json::Bool(b)
    }
    fn jobj(fields: Vec<(&[u8], Json)>) -> Json {
        Json::Object(
            fields
                .into_iter()
                .map(|(k, value)| (v(k), value))
                .collect(),
        )
    }
    fn jarr(items: Vec<Json>) -> Json {
        Json::Array(items)
    }
    fn stmt(
        a: &[u8],
        r: &[u8],
        e: &[u8],
        m: &[u8],
    ) -> pm::ManagedStatement {
        pm::ManagedStatement {
            m_action: v(a),
            m_resource: v(r),
            m_effect: v(e),
            m_message: v(m),
        }
    }
    fn show_stmts(label: &str, stmts: &[pm::ManagedStatement]) {
        pi(&format!("{}.n", label), stmts.len() as i64);
        for (i, s) in stmts.iter().enumerate() {
            let mut joined = s.m_action.clone();
            joined.push(b'|');
            joined.extend_from_slice(&s.m_resource);
            joined.push(b'|');
            joined.extend_from_slice(&s.m_effect);
            joined.push(b'|');
            joined.extend_from_slice(&s.m_message);
            p(&format!("{}.{}", label, i), &joined);
        }
    }
    fn pol(a: &[u8], r: &[u8], e: &[u8]) -> Json {
        jobj(vec![
            (b"action", js(a)),
            (b"resource", js(r)),
            (b"effect", js(e)),
        ])
    }
    fn polm(a: &[u8], r: &[u8], e: &[u8], m: &[u8]) -> Json {
        jobj(vec![
            (b"action", js(a)),
            (b"resource", js(r)),
            (b"effect", js(e)),
            (b"message", js(m)),
        ])
    }
    // --- platform pin (this machine: Linux) ---
    p("man_os_type", os_type);
    pb("man_platform_ignores_case", pic);
    pb("man_file_exists_core", false);
    // --- policy_blocked_message ---
    p("man_pbm_none", &pm::policy_blocked_message(None));
    p("man_pbm_empty", &pm::policy_blocked_message(Some(b"")));
    p("man_pbm_org", &pm::policy_blocked_message(Some(b"Acme")));
    p(
        "man_pbm_org_space",
        &pm::policy_blocked_message(Some(b"A B Corp")),
    );
    p(
        "man_pbm_org_utf8",
        &pm::policy_blocked_message(Some(b"\xc3\xa9")),
    );
    // --- statements_of_json: basics + message defaulting ---
    show_stmts("man_sj_empty", &mp::statements_of_json(None, &[]));
    show_stmts(
        "man_sj_basic",
        &mp::statements_of_json(
            None,
            &[
                pol(b"provider.use", b"gpt", b"deny"),
                polm(b"provider.use", b"claude", b"allow", b"custom msg"),
                pol(b"tool.use", b"*", b"deny"),
            ],
        ),
    );
    show_stmts(
        "man_sj_message_param",
        &mp::statements_of_json(
            Some(b"Custom default"),
            &[
                pol(b"a", b"r1", b"deny"),
                polm(b"a", b"r2", b"deny", b"own"),
                jobj(vec![
                    (b"action", js(b"a")),
                    (b"resource", js(b"r3")),
                    (b"effect", js(b"deny")),
                    (b"message", jn(b"7")),
                ]),
                polm(b"a", b"r4", b"deny", b""),
            ],
        ),
    );
    show_stmts(
        "man_sj_message_none",
        &mp::statements_of_json(None, &[pol(b"a", b"r", b"allow")]),
    );
    show_stmts(
        "man_sj_message_empty_param",
        &mp::statements_of_json(Some(b""), &[pol(b"a", b"r", b"deny")]),
    );
    // --- statements_of_json: filtering ---
    show_stmts(
        "man_sj_filter_missing",
        &mp::statements_of_json(
            None,
            &[
                jobj(vec![(b"resource", js(b"r")), (b"effect", js(b"deny"))]),
                jobj(vec![(b"action", js(b"a")), (b"effect", js(b"deny"))]),
                jobj(vec![(b"action", js(b"a")), (b"resource", js(b"r"))]),
                jobj(vec![]),
            ],
        ),
    );
    show_stmts(
        "man_sj_filter_types",
        &mp::statements_of_json(
            None,
            &[
                jobj(vec![
                    (b"action", jn(b"1")),
                    (b"resource", js(b"r")),
                    (b"effect", js(b"deny")),
                ]),
                jobj(vec![
                    (b"action", js(b"a")),
                    (b"resource", jb(true)),
                    (b"effect", js(b"deny")),
                ]),
                jobj(vec![
                    (b"action", js(b"a")),
                    (b"resource", js(b"r")),
                    (b"effect", Json::Null),
                ]),
                jobj(vec![
                    (b"action", js(b"a")),
                    (b"resource", jarr(vec![js(b"r")])),
                    (b"effect", js(b"deny")),
                ]),
                jobj(vec![
                    (b"action", jobj(vec![])),
                    (b"resource", js(b"r")),
                    (b"effect", js(b"allow")),
                ]),
            ],
        ),
    );
    show_stmts(
        "man_sj_filter_effect",
        &mp::statements_of_json(
            None,
            &[
                pol(b"a", b"r1", b"ask"),
                pol(b"a", b"r2", b"Allow"),
                pol(b"a", b"r3", b"DENY"),
                pol(b"a", b"r4", b"allow "),
                pol(b"a", b"r5", b" deny"),
                pol(b"a", b"r6", b""),
                pol(b"a", b"r7", b"allow"),
                pol(b"a", b"r8", b"deny"),
            ],
        ),
    );
    show_stmts(
        "man_sj_filter_nonobject",
        &mp::statements_of_json(
            None,
            &[
                js(b"x"),
                jn(b"3"),
                jb(false),
                Json::Null,
                jarr(vec![pol(b"a", b"r", b"deny")]),
                pol(b"a", b"r", b"deny"),
            ],
        ),
    );
    show_stmts(
        "man_sj_empty_strings",
        &mp::statements_of_json(
            None,
            &[pol(b"", b"", b"deny"), pol(b"", b"r", b"allow")],
        ),
    );
    show_stmts(
        "man_sj_extra_fields",
        &mp::statements_of_json(
            None,
            &[jobj(vec![
                (b"action", js(b"a")),
                (b"resource", js(b"r")),
                (b"effect", js(b"deny")),
                (b"extra", jn(b"1")),
                (b"message", js(b"m")),
                (b"zzz", Json::Null),
            ])],
        ),
    );
    // duplicate keys: Json.find first match wins
    show_stmts(
        "man_sj_dup_keys",
        &mp::statements_of_json(
            None,
            &[
                jobj(vec![
                    (b"action", js(b"first")),
                    (b"action", js(b"second")),
                    (b"resource", js(b"r1")),
                    (b"resource", js(b"r2")),
                    (b"effect", js(b"deny")),
                    (b"effect", js(b"allow")),
                    (b"message", js(b"m1")),
                    (b"message", js(b"m2")),
                ]),
                jobj(vec![
                    (b"action", jn(b"1")),
                    (b"action", js(b"a")),
                    (b"resource", js(b"r")),
                    (b"effect", js(b"deny")),
                ]),
                jobj(vec![
                    (b"action", js(b"a")),
                    (b"resource", js(b"r")),
                    (b"effect", js(b"ask")),
                    (b"effect", js(b"deny")),
                ]),
            ],
        ),
    );
    // --- statements_of_entries ---
    fn doc(policies: Option<Vec<Json>>) -> mp::PolicyEntry {
        mp::PolicyEntry::Document { policies }
    }
    fn wellknown(policies: Option<Vec<Json>>) -> mp::PolicyEntry {
        mp::PolicyEntry::Wellknown { policies }
    }
    fn integ(
        organization: Option<&[u8]>,
        policies: Option<Vec<Json>>,
    ) -> mp::PolicyEntry {
        mp::PolicyEntry::Integration {
            organization: organization.map(v),
            policies,
        }
    }
    fn dir() -> mp::PolicyEntry {
        mp::PolicyEntry::Directory
    }
    show_stmts("man_se_empty", &mp::statements_of_entries(&[]));
    show_stmts("man_se_directory", &mp::statements_of_entries(&[dir()]));
    show_stmts(
        "man_se_document_rev",
        &mp::statements_of_entries(&[doc(Some(vec![
            pol(b"a", b"r1", b"deny"),
            pol(b"a", b"r2", b"allow"),
            pol(b"a", b"r3", b"deny"),
        ]))]),
    );
    show_stmts(
        "man_se_document_none",
        &mp::statements_of_entries(&[doc(None)]),
    );
    show_stmts(
        "man_se_document_some_empty",
        &mp::statements_of_entries(&[doc(Some(vec![]))]),
    );
    show_stmts(
        "man_se_wellknown_rev",
        &mp::statements_of_entries(&[wellknown(Some(vec![
            pol(b"a", b"r1", b"deny"),
            pol(b"a", b"r2", b"allow"),
        ]))]),
    );
    show_stmts(
        "man_se_wellknown_none",
        &mp::statements_of_entries(&[wellknown(None)]),
    );
    show_stmts(
        "man_se_integration_org",
        &mp::statements_of_entries(&[integ(
            Some(b"Acme"),
            Some(vec![
                pol(b"a", b"r1", b"deny"),
                pol(b"a", b"r2", b"allow"),
            ]),
        )]),
    );
    show_stmts(
        "man_se_integration_org_none",
        &mp::statements_of_entries(&[integ(
            None,
            Some(vec![pol(b"a", b"r1", b"deny")]),
        )]),
    );
    show_stmts(
        "man_se_integration_org_empty",
        &mp::statements_of_entries(&[integ(
            Some(b""),
            Some(vec![pol(b"a", b"r1", b"deny")]),
        )]),
    );
    show_stmts(
        "man_se_integration_own_message",
        &mp::statements_of_entries(&[integ(
            Some(b"Acme"),
            Some(vec![polm(b"a", b"r1", b"deny", b"own msg")]),
        )]),
    );
    show_stmts(
        "man_se_integration_none",
        &mp::statements_of_entries(&[integ(Some(b"Acme"), None)]),
    );
    show_stmts(
        "man_se_mixed_order",
        &mp::statements_of_entries(&[
            integ(
                Some(b"Acme"),
                Some(vec![
                    pol(b"a", b"i1", b"deny"),
                    pol(b"a", b"i2", b"allow"),
                ]),
            ),
            dir(),
            doc(Some(vec![
                pol(b"a", b"d1", b"deny"),
                pol(b"a", b"d2", b"allow"),
            ])),
            wellknown(Some(vec![pol(b"a", b"w1", b"deny")])),
            doc(Some(vec![pol(b"a", b"d3", b"allow")])),
        ]),
    );
    // earliest entry wins over later document allow
    let entries_decision = mp::statements_of_entries(&[
        integ(
            Some(b"Acme"),
            Some(vec![pol(b"provider.use", b"gpt", b"deny")]),
        ),
        doc(Some(vec![pol(b"provider.use", b"gpt", b"allow")])),
    ]);
    p(
        "man_se_earliest_decision",
        &mp::decision(
            &entries_decision,
            b"provider.use",
            b"gpt",
            os_type,
            pic,
        ),
    );
    // within one document the last statement wins (rev)
    let doc_last = mp::statements_of_entries(&[doc(Some(vec![
        pol(b"provider.use", b"gpt", b"allow"),
        pol(b"provider.use", b"gpt", b"deny"),
    ]))]);
    p(
        "man_se_document_last_wins",
        &mp::decision(&doc_last, b"provider.use", b"gpt", os_type, pic),
    );
    // --- decision / denied / managed_decision ---
    let dec = |label: &str,
               stmts: &[pm::ManagedStatement],
               action: &[u8],
               resource: &[u8]| {
        p(label, &mp::decision(stmts, action, resource, os_type, pic));
    };
    dec("man_dec_empty", &[], b"provider.use", b"gpt");
    dec(
        "man_dec_deny",
        &[stmt(b"provider.use", b"gpt", b"deny", b"m")],
        b"provider.use",
        b"gpt",
    );
    dec(
        "man_dec_allow",
        &[stmt(b"provider.use", b"gpt", b"allow", b"m")],
        b"provider.use",
        b"gpt",
    );
    dec(
        "man_dec_no_match",
        &[stmt(b"provider.use", b"gpt", b"deny", b"m")],
        b"provider.use",
        b"claude",
    );
    dec(
        "man_dec_action_mismatch",
        &[stmt(b"mcp.use", b"gpt", b"deny", b"m")],
        b"provider.use",
        b"gpt",
    );
    dec(
        "man_dec_earliest_deny",
        &[
            stmt(b"a", b"r", b"deny", b"m"),
            stmt(b"a", b"r", b"allow", b"m"),
        ],
        b"a",
        b"r",
    );
    dec(
        "man_dec_earliest_allow",
        &[
            stmt(b"a", b"r", b"allow", b"m"),
            stmt(b"a", b"r", b"deny", b"m"),
        ],
        b"a",
        b"r",
    );
    dec(
        "man_dec_wildcard_star",
        &[stmt(b"a", b"*", b"deny", b"m")],
        b"a",
        b"anything",
    );
    dec(
        "man_dec_wildcard_prefix",
        &[stmt(b"a", b"gpt-*", b"deny", b"m")],
        b"a",
        b"gpt-5",
    );
    dec(
        "man_dec_wildcard_quest",
        &[stmt(b"a", b"gp?", b"deny", b"m")],
        b"a",
        b"gpt",
    );
    dec(
        "man_dec_effect_verbatim",
        &[stmt(b"a", b"r", b"ask", b"m")],
        b"a",
        b"r",
    );
    dec(
        "man_dec_backslash_resource",
        &[stmt(b"a", b"x\\y", b"deny", b"m")],
        b"a",
        b"x/y",
    );
    // path actions: ignores_case on Linux is platform (false)
    dec(
        "man_dec_read_case",
        &[stmt(b"read", b"/Foo/Bar", b"deny", b"m")],
        b"read",
        b"/foo/bar",
    );
    dec(
        "man_dec_read_exact",
        &[stmt(b"read", b"/Foo/Bar", b"deny", b"m")],
        b"read",
        b"/Foo/Bar",
    );
    dec(
        "man_dec_edit_case",
        &[stmt(b"edit", b"/Foo", b"deny", b"m")],
        b"edit",
        b"/foo",
    );
    dec(
        "man_dec_extdir_case",
        &[stmt(b"external_directory", b"/Foo", b"deny", b"m")],
        b"external_directory",
        b"/foo",
    );
    dec(
        "man_dec_provider_case",
        &[stmt(b"provider.use", b"GPT", b"deny", b"m")],
        b"provider.use",
        b"gpt",
    );
    pb(
        "man_denied_true",
        mp::denied(&[stmt(b"a", b"r", b"deny", b"m")], b"a", b"r", os_type, pic),
    );
    pb(
        "man_denied_false_allow",
        mp::denied(
            &[stmt(b"a", b"r", b"allow", b"m")],
            b"a",
            b"r",
            os_type,
            pic,
        ),
    );
    pb("man_denied_false_none", mp::denied(&[], b"a", b"r", os_type, pic));
    pb(
        "man_denied_false_ask",
        mp::denied(&[stmt(b"a", b"r", b"ask", b"m")], b"a", b"r", os_type, pic),
    );
    p(
        "man_managed_decision_direct",
        &pm::managed_decision(
            &[stmt(b"a", b"r", b"deny", b"m")],
            b"a",
            b"r",
            os_type,
            pic,
        ),
    );
    // --- ignores_case direct ---
    fn ci_true() -> pm::EvaluateOptions {
        pm::EvaluateOptions {
            case_insensitive: Some(true),
            machine_case_insensitive: None,
        }
    }
    fn ci_false() -> pm::EvaluateOptions {
        pm::EvaluateOptions {
            case_insensitive: Some(false),
            machine_case_insensitive: None,
        }
    }
    let machine_log: Rc<RefCell<Vec<Vec<u8>>>> =
        Rc::new(RefCell::new(Vec::new()));
    let machine_opts = |answer: Option<bool>| -> pm::EvaluateOptions {
        let log = machine_log.clone();
        pm::EvaluateOptions {
            case_insensitive: None,
            machine_case_insensitive: Some(Box::new(move |prefix: &[u8]| {
                log.borrow_mut().push(Vec::from(prefix));
                answer
            })),
        }
    };
    let ic = |label: &str,
              options: &mut pm::EvaluateOptions,
              action: &[u8],
              resource: Option<&[u8]>| {
        pb(
            label,
            pm::ignores_case(options, action, resource, os_type, pic),
        );
    };
    ic(
        "man_ic_nonpath_none",
        &mut pm::default_options(),
        b"provider.use",
        None,
    );
    ic(
        "man_ic_nonpath_windows",
        &mut pm::default_options(),
        b"provider.use",
        Some(b"C:\\Users\\X"),
    );
    ic("man_ic_nonpath_ci_true", &mut ci_true(), b"tool.use", None);
    ic(
        "man_ic_read_none_default",
        &mut pm::default_options(),
        b"read",
        None,
    );
    ic("man_ic_read_none_ci_true", &mut ci_true(), b"read", None);
    ic("man_ic_read_none_ci_false", &mut ci_false(), b"read", None);
    ic(
        "man_ic_read_posix_default",
        &mut pm::default_options(),
        b"read",
        Some(b"/home/User"),
    );
    ic(
        "man_ic_read_posix_ci_true",
        &mut ci_true(),
        b"read",
        Some(b"/home/User"),
    );
    ic(
        "man_ic_windows_backslash",
        &mut pm::default_options(),
        b"read",
        Some(b"C:\\Users\\X"),
    );
    ic(
        "man_ic_windows_backslash_ci_false",
        &mut ci_false(),
        b"read",
        Some(b"C:\\Users\\X"),
    );
    ic(
        "man_ic_windows_slash",
        &mut pm::default_options(),
        b"edit",
        Some(b"C:/Users/X"),
    );
    ic(
        "man_ic_windows_unc_slash",
        &mut pm::default_options(),
        b"read",
        Some(b"//server/share"),
    );
    ic(
        "man_ic_windows_unc_backslash",
        &mut pm::default_options(),
        b"read",
        Some(b"\\\\server\\share"),
    );
    ic(
        "man_ic_windows_drive_root",
        &mut pm::default_options(),
        b"read",
        Some(b"c:\\"),
    );
    ic(
        "man_ic_drive_no_slash_default",
        &mut pm::default_options(),
        b"read",
        Some(b"C:foo"),
    );
    ic(
        "man_ic_drive_no_slash_ci_true",
        &mut ci_true(),
        b"read",
        Some(b"C:foo"),
    );
    ic(
        "man_ic_machine_windows_rest",
        &mut ci_false(),
        b"read",
        Some(b"myhost:C:\\Users"),
    );
    ic(
        "man_ic_local_windows_rest",
        &mut ci_false(),
        b"read",
        Some(b"local:C:\\Users"),
    );
    ic(
        "man_ic_workspace_windows_rest",
        &mut ci_false(),
        b"read",
        Some(b"wrk_abc123:C:\\Users"),
    );
    ic(
        "man_ic_workspace_posix_ci_true",
        &mut ci_true(),
        b"read",
        Some(b"wrk_abc123:/home/x"),
    );
    ic(
        "man_ic_workspace_short_prefix",
        &mut ci_true(),
        b"read",
        Some(b"wrk_:/home/x"),
    );
    ic(
        "man_ic_workspace_bad_char",
        &mut ci_true(),
        b"read",
        Some(b"wrk_a b:/home/x"),
    );
    ic(
        "man_ic_local_posix_default",
        &mut pm::default_options(),
        b"read",
        Some(b"local:/home/x"),
    );
    ic(
        "man_ic_local_posix_ci_true",
        &mut ci_true(),
        b"read",
        Some(b"local:/home/x"),
    );
    ic(
        "man_ic_machine_posix_machine_true",
        &mut machine_opts(Some(true)),
        b"read",
        Some(b"myhost:/home/x"),
    );
    ic(
        "man_ic_machine_posix_machine_false",
        &mut pm::EvaluateOptions {
            case_insensitive: Some(true),
            machine_case_insensitive: Some(Box::new(|_| Some(false))),
        },
        b"read",
        Some(b"myhost:/home/x"),
    );
    ic(
        "man_ic_machine_posix_machine_none_ci_true",
        &mut pm::EvaluateOptions {
            case_insensitive: Some(true),
            machine_case_insensitive: Some(Box::new(|_| None)),
        },
        b"read",
        Some(b"myhost:/home/x"),
    );
    ic(
        "man_ic_machine_posix_machine_none_default",
        &mut machine_opts(None),
        b"read",
        Some(b"myhost:/home/x"),
    );
    ic(
        "man_ic_machine_tilde_rest",
        &mut machine_opts(Some(true)),
        b"read",
        Some(b"myhost:~"),
    );
    ic(
        "man_ic_machine_star_rest",
        &mut machine_opts(Some(true)),
        b"read",
        Some(b"myhost:*"),
    );
    ic(
        "man_ic_machine_backslash_rest",
        &mut machine_opts(Some(true)),
        b"read",
        Some(b"myhost:\\x"),
    );
    ic(
        "man_ic_machine_unc_rest",
        &mut ci_false(),
        b"read",
        Some(b"myhost://server/share"),
    );
    ic(
        "man_ic_machine_relative_rest_default",
        &mut pm::default_options(),
        b"read",
        Some(b"myhost:relative"),
    );
    ic(
        "man_ic_machine_relative_rest_ci_true",
        &mut ci_true(),
        b"read",
        Some(b"myhost:relative"),
    );
    ic(
        "man_ic_machine_empty_rest",
        &mut ci_true(),
        b"read",
        Some(b"myhost:"),
    );
    ic(
        "man_ic_machine_name_capital",
        &mut ci_true(),
        b"read",
        Some(b"MyHost:/home/x"),
    );
    ic(
        "man_ic_machine_name_two_chars",
        &mut machine_opts(Some(true)),
        b"read",
        Some(b"ab:/home/x"),
    );
    ic(
        "man_ic_machine_name_dash",
        &mut machine_opts(Some(true)),
        b"read",
        Some(b"a-b:/home/x"),
    );
    ic(
        "man_ic_machine_name_leading_dash",
        &mut ci_true(),
        b"read",
        Some(b"-ab:/home/x"),
    );
    ic("man_ic_colon_first", &mut ci_true(), b"read", Some(b":foo"));
    ic(
        "man_ic_no_colon",
        &mut ci_true(),
        b"read",
        Some(b"relative/path"),
    );
    ic(
        "man_ic_external_directory_windows",
        &mut pm::default_options(),
        b"external_directory",
        Some(b"D:\\Data"),
    );
    pi(
        "man_ic_machine_log_n",
        machine_log.borrow().len() as i64,
    );
    for (i, prefix) in machine_log.borrow().iter().enumerate() {
        p(&format!("man_ic_machine_log.{}", i), prefix);
    }
    // --- wildcard_match ---
    fn wm(label: &str, input: &[u8], pattern: &[u8], ignore_case: bool) {
        pb(label, pm::wildcard_match(input, pattern, ignore_case));
    }
    wm("man_wm_exact", b"abc", b"abc", false);
    wm("man_wm_mismatch", b"abc", b"abd", false);
    wm("man_wm_empty_empty", b"", b"", false);
    wm("man_wm_empty_star", b"", b"*", false);
    wm("man_wm_star_empty", b"abc", b"", false);
    wm("man_wm_quest_one", b"a", b"?", false);
    wm("man_wm_quest_empty", b"", b"?", false);
    wm("man_wm_quest_two", b"ab", b"?", false);
    wm("man_wm_quest_mid", b"abc", b"a?c", false);
    wm("man_wm_star_mid", b"aXXbYY", b"a*b*", false);
    wm("man_wm_star_backtrack", b"aaab", b"*a*a*a*b", false);
    wm("man_wm_star_backtrack_fail", b"aaa", b"*a*a*a*b", false);
    wm("man_wm_literal_dot", b"abc", b"a.c", false);
    wm("man_wm_literal_dot_match", b"a.c", b"a.c", false);
    wm("man_wm_literal_brackets", b"a", b"[a]", false);
    wm("man_wm_literal_plus", b"a+b", b"a+b", false);
    wm("man_wm_literal_plus_fail", b"aab", b"a+b", false);
    wm("man_wm_case_sensitive", b"AbC", b"aBc", false);
    wm("man_wm_case_insensitive", b"AbC", b"aBc", true);
    // trailing " *" optional group
    wm("man_wm_trail_bare", b"foo", b"foo *", false);
    wm("man_wm_trail_args", b"foo bar baz", b"foo *", false);
    wm("man_wm_trail_space_only", b"foo ", b"foo *", false);
    wm("man_wm_trail_no_space", b"foobar", b"foo *", false);
    wm("man_wm_trail_tab", b"foo\tbar", b"foo *", false);
    wm("man_wm_trail_star_only", b"anything", b"*", false);
    wm("man_wm_trail_space_star_empty", b"", b" *", false);
    wm("man_wm_trail_space_star_arg", b" x", b" *", false);
    wm("man_wm_trail_space_star_bare", b"x", b" *", false);
    wm("man_wm_trail_mid_star", b"foo xbar", b"foo *bar", false);
    wm("man_wm_trail_mid_star_empty", b"foo bar", b"foo *bar", false);
    wm("man_wm_trail_mid_star_bare", b"foo", b"foo *bar", false);
    wm("man_wm_trail_double", b"a", b"a * *", false);
    wm("man_wm_trail_double_space", b"a ", b"a * *", false);
    wm("man_wm_trail_double_args", b"a x y", b"a * *", false);
    wm("man_wm_trail_quest_prefix", b"ab", b"a? *", false);
    wm("man_wm_trail_quest_prefix_args", b"ab cd", b"a? *", false);
    // slash normalization, both sides; backslash is not escape
    wm("man_wm_slash_input", b"a\\b\\c", b"a/b/c", false);
    wm("man_wm_slash_pattern", b"a/b", b"a\\b", false);
    wm("man_wm_slash_star", b"a/xb", b"a\\*b", false);
    wm("man_wm_slash_star_literal", b"a*b", b"a\\*b", false);
    wm("man_wm_slash_quest", b"a\\b", b"a?b", false);
    // case folding ranges (JS RegExp i flag subset)
    wm("man_wm_fold_latin1", b"\xc3\xa0", b"\xc3\x80", true);
    wm("man_wm_fold_latin1_off", b"\xc3\xa0", b"\xc3\x80", false);
    wm("man_wm_fold_times_self", b"\xc3\x97", b"\xc3\x97", true);
    wm("man_wm_fold_times_divide", b"\xc3\xb7", b"\xc3\x97", true);
    wm("man_wm_fold_greek", b"\xce\xb1", b"\xce\x91", true);
    wm("man_wm_fold_sigma", b"\xcf\x83", b"\xce\xa3", true);
    wm("man_wm_fold_final_sigma", b"\xcf\x82", b"\xce\xa3", true);
    wm("man_wm_fold_cyrillic", b"\xd0\xb0", b"\xd0\x90", true);
    wm("man_wm_fold_kelvin", b"k", b"\xe2\x84\xaa", true);
    wm("man_wm_fold_kelvin_cap", b"K", b"\xe2\x84\xaa", true);
    wm("man_wm_fold_y_diaeresis", b"\xc3\xbf", b"\xc5\xb8", true);
    wm("man_wm_fold_long_s", b"s", b"\xc5\xbf", true);
    wm("man_wm_fold_long_s_cap", b"S", b"\xc5\xbf", true);
    wm("man_wm_fold_dotted_i", b"i", b"\xc4\xb0", true);
    wm("man_wm_fold_sharp_s", b"\xc3\x9f", b"\xc3\x9f", true);
    wm("man_wm_fold_sharp_s_ss", b"SS", b"\xc3\x9f", true);
    // UTF-16 code units
    wm("man_wm_astral_quest", b"\xf0\x9f\x98\x80", b"?", false);
    wm("man_wm_astral_quest2", b"\xf0\x9f\x98\x80", b"??", false);
    wm("man_wm_astral_star", b"\xf0\x9f\x98\x80", b"*", false);
    wm(
        "man_wm_astral_exact",
        b"\xf0\x9f\x98\x80",
        b"\xf0\x9f\x98\x80",
        false,
    );
    wm(
        "man_wm_astral_suffix_quest",
        b"\xf0\x9f\x98\x80x",
        b"\xf0\x9f\x98\x80?",
        false,
    );
    wm(
        "man_wm_astral_suffix_quest_missing",
        b"\xf0\x9f\x98\x80",
        b"\xf0\x9f\x98\x80?",
        false,
    );
    wm(
        "man_wm_astral_star_prefix",
        b"x\xf0\x9f\x98\x80",
        b"*\xf0\x9f\x98\x80",
        false,
    );
    wm("man_wm_bmp_quest", b"\xc3\xa9", b"?", false);
    wm("man_wm_combining_quest", b"e\xcc\x81", b"?", false);
    wm("man_wm_combining_quest2", b"e\xcc\x81", b"??", false);
    // invalid UTF-8: each bad byte is its own unit
    wm("man_wm_invalid_ff_quest", b"\xff", b"?", false);
    wm("man_wm_invalid_ff_exact", b"\xff", b"\xff", false);
    wm("man_wm_invalid_ff_vs_fe", b"\xfe", b"\xff", false);
    wm("man_wm_overlong_quest", b"\xc0\x80", b"?", false);
    wm("man_wm_overlong_quest2", b"\xc0\x80", b"??", false);
    wm("man_wm_truncated_quest", b"\xe2\x82", b"?", false);
    wm("man_wm_truncated_quest2", b"\xe2\x82", b"??", false);
    wm("man_wm_cesu_quest", b"\xed\xa0\x80", b"?", false);
    wm("man_wm_cesu_exact", b"\xed\xa0\x80", b"\xed\xa0\x80", false);
    wm("man_wm_beyond_max_quest", b"\xf4\x90\x80\x80", b"?", false);
    wm("man_wm_beyond_max_quest2", b"\xf4\x90\x80\x80", b"??", false);
    wm("man_wm_lone_cont_quest", b"\x80", b"?", false);
    // a bad byte pushes 0x110000+c, which push() then splits
    // into a surrogate pair: two units per bad byte
    wm("man_wm_invalid_ff_quest2", b"\xff", b"??", false);
    wm("man_wm_overlong_quest4", b"\xc0\x80", b"????", false);
    wm("man_wm_truncated_quest4", b"\xe2\x82", b"????", false);
    // --- plugin_denied ---
    fn plug(
        label: &str,
        stmts: &[pm::ManagedStatement],
        target: &[u8],
        spec: &[u8],
    ) {
        pb(label, mp::plugin_denied(stmts, target, spec));
    }
    fn pdeny(r: &[u8]) -> pm::ManagedStatement {
        stmt(b"plugin.use", r, b"deny", b"m")
    }
    fn pallow(r: &[u8]) -> pm::ManagedStatement {
        stmt(b"plugin.use", r, b"allow", b"m")
    }
    plug("man_plug_empty", &[], b"foo", b"foo");
    plug("man_plug_deny_target", &[pdeny(b"foo")], b"foo", b"foo@1");
    plug("man_plug_deny_spec", &[pdeny(b"foo@1")], b"foo", b"foo@1");
    plug("man_plug_deny_neither", &[pdeny(b"bar")], b"foo", b"foo@1");
    plug(
        "man_plug_deny_wildcard_target",
        &[pdeny(b"foo*")],
        b"foobar",
        b"spec",
    );
    plug(
        "man_plug_deny_wildcard_spec",
        &[pdeny(b"git+https://*")],
        b"/cache/plug",
        b"git+https://example.com/plug",
    );
    plug("man_plug_allow_exact", &[pallow(b"foo")], b"foo", b"foo");
    plug(
        "man_plug_allow_then_deny",
        &[pallow(b"foo"), pdeny(b"foo")],
        b"foo",
        b"foo",
    );
    plug(
        "man_plug_deny_then_allow",
        &[pdeny(b"foo"), pallow(b"foo")],
        b"foo",
        b"foo",
    );
    plug(
        "man_plug_other_action",
        &[stmt(b"provider.use", b"foo", b"deny", b"m")],
        b"foo",
        b"foo",
    );
    plug(
        "man_plug_other_then_allow",
        &[stmt(b"provider.use", b"*", b"deny", b"m"), pallow(b"foo")],
        b"foo",
        b"foo",
    );
    // allow wildcard never matches a scheme target unless bare *
    plug(
        "man_plug_allow_wildcard_scheme",
        &[pallow(b"git+https://*"), pdeny(b"*")],
        b"git+https://example.com/plug",
        b"git+https://example.com/plug",
    );
    plug(
        "man_plug_allow_bare_star_scheme",
        &[pallow(b"*"), pdeny(b"*")],
        b"git+https://example.com/plug",
        b"git+https://example.com/plug",
    );
    plug(
        "man_plug_allow_double_star_scheme",
        &[pallow(b"**"), pdeny(b"*")],
        b"git+https://example.com/plug",
        b"git+https://example.com/plug",
    );
    plug(
        "man_plug_allow_quest_scheme",
        &[pallow(b"git?https://example.com/plug"), pdeny(b"*")],
        b"git+https://example.com/plug",
        b"git+https://example.com/plug",
    );
    plug(
        "man_plug_allow_exact_scheme",
        &[pallow(b"git+https://example.com/plug"), pdeny(b"*")],
        b"git+https://example.com/plug",
        b"git+https://example.com/plug",
    );
    plug(
        "man_plug_allow_wildcard_absolute_colon",
        &[pallow(b"/abs:*"), pdeny(b"*")],
        b"/abs:path",
        b"/abs:path",
    );
    plug(
        "man_plug_allow_wildcard_relative_no_colon",
        &[pallow(b"plugins/*"), pdeny(b"*")],
        b"plugins/foo",
        b"plugins/foo",
    );
    plug(
        "man_plug_allow_wildcard_relative_colon",
        &[pallow(b"a:*"), pdeny(b"*")],
        b"a:b",
        b"a:b",
    );
    plug(
        "man_plug_deny_wildcard_scheme",
        &[pdeny(b"git+https://*")],
        b"git+https://example.com/plug",
        b"spec",
    );
    // allow is not consulted against the spec
    plug(
        "man_plug_allow_spec_not_consulted",
        &[pallow(b"git+https://*"), pdeny(b"*")],
        b"/cache/plug",
        b"git+https://example.com/plug",
    );
    plug(
        "man_plug_effect_ask_star",
        &[stmt(b"plugin.use", b"*", b"ask", b"m"), pdeny(b"*")],
        b"git+https://example.com/plug",
        b"spec",
    );
    plug("man_plug_deny_star_empty", &[pdeny(b"*")], b"", b"");
    plug("man_plug_deny_quest_empty", &[pdeny(b"?")], b"", b"");
    plug(
        "man_plug_allow_trail_space_star",
        &[pallow(b"foo *"), pdeny(b"*")],
        b"foo",
        b"foo",
    );
    // --- account_of_value ---
    type Metadata = Option<Vec<(Vec<u8>, Json)>>;
    fn keyv(metadata: Metadata) -> CredentialValue {
        CredentialValue::Key {
            key: v(b"k"),
            metadata,
        }
    }
    fn oauthv(metadata: Metadata) -> CredentialValue {
        CredentialValue::OAuth {
            method_id: v(b"m"),
            refresh: v(b"r"),
            access: v(b"a"),
            expires: 0,
            metadata,
        }
    }
    fn extv(metadata: Metadata) -> CredentialValue {
        CredentialValue::External {
            method_id: v(b"m"),
            metadata,
        }
    }
    fn mf(k: &[u8], value: Json) -> (Vec<u8>, Json) {
        (v(k), value)
    }
    fn acct(label: &str, value: &CredentialValue) {
        po(label, &mp::account_of_value(value));
    }
    acct("man_acct_key_none", &keyv(None));
    acct("man_acct_key_empty", &keyv(Some(vec![])));
    acct(
        "man_acct_org",
        &keyv(Some(vec![mf(b"orgID", js(b"org1"))])),
    );
    acct(
        "man_acct_account",
        &keyv(Some(vec![mf(b"accountID", js(b"acct1"))])),
    );
    acct(
        "man_acct_org_wins",
        &keyv(Some(vec![
            mf(b"accountID", js(b"acct1")),
            mf(b"orgID", js(b"org1")),
        ])),
    );
    acct(
        "man_acct_org_empty_fallback",
        &keyv(Some(vec![
            mf(b"orgID", js(b"")),
            mf(b"accountID", js(b"acct1")),
        ])),
    );
    acct(
        "man_acct_org_empty_only",
        &keyv(Some(vec![mf(b"orgID", js(b""))])),
    );
    acct(
        "man_acct_org_number_fallback",
        &keyv(Some(vec![
            mf(b"orgID", jn(b"5")),
            mf(b"accountID", js(b"acct1")),
        ])),
    );
    acct(
        "man_acct_org_bool",
        &keyv(Some(vec![mf(b"orgID", jb(true))])),
    );
    acct(
        "man_acct_account_empty",
        &keyv(Some(vec![mf(b"accountID", js(b""))])),
    );
    acct(
        "man_acct_dup_org_first_empty",
        &keyv(Some(vec![
            mf(b"orgID", js(b"")),
            mf(b"orgID", js(b"org2")),
            mf(b"accountID", js(b"acct1")),
        ])),
    );
    acct(
        "man_acct_dup_org_first_wins",
        &keyv(Some(vec![
            mf(b"orgID", js(b"org1")),
            mf(b"orgID", js(b"org2")),
        ])),
    );
    acct(
        "man_acct_dup_account_first_empty",
        &keyv(Some(vec![
            mf(b"accountID", js(b"")),
            mf(b"accountID", js(b"acct2")),
        ])),
    );
    acct(
        "man_acct_case_sensitive",
        &keyv(Some(vec![mf(b"OrgID", js(b"org1"))])),
    );
    acct(
        "man_acct_other_fields",
        &keyv(Some(vec![
            mf(b"other", js(b"x")),
            mf(b"orgID", js(b"org1")),
        ])),
    );
    acct(
        "man_acct_oauth",
        &oauthv(Some(vec![mf(b"orgID", js(b"org9"))])),
    );
    acct("man_acct_oauth_none", &oauthv(None));
    acct(
        "man_acct_external",
        &extv(Some(vec![mf(b"accountID", js(b"acct9"))])),
    );
    acct("man_acct_external_none", &extv(None));
    // --- integration_resource ---
    p("man_ires_none", &mp::integration_resource(b"svc", None));
    p(
        "man_ires_account",
        &mp::integration_resource(b"svc", Some(b"org1")),
    );
    p(
        "man_ires_empty_account",
        &mp::integration_resource(b"svc", Some(b"")),
    );
    p(
        "man_ires_empty_id",
        &mp::integration_resource(b"", Some(b"org1")),
    );
    // --- integration_denied ---
    fn entry(
        id: &[u8],
        integration_id: &[u8],
        active: bool,
        value: CredentialValue,
    ) -> CredentialEntry {
        CredentialEntry {
            id: v(id),
            integration_id: v(integration_id),
            label: v(id),
            active,
            value,
        }
    }
    fn store_of(rows: Vec<(i64, CredentialEntry)>) -> credential::Store {
        let mut store = credential::create_store();
        store.rows = rows
            .into_iter()
            .map(|(seq, entry)| credential::Stored { entry, seq })
            .collect();
        store
    }
    fn org_value(org: &[u8]) -> CredentialValue {
        keyv(Some(vec![mf(b"orgID", js(org))]))
    }
    fn ideny(r: &[u8]) -> pm::ManagedStatement {
        stmt(b"integration.use", r, b"deny", b"m")
    }
    fn iallow(r: &[u8]) -> pm::ManagedStatement {
        stmt(b"integration.use", r, b"allow", b"m")
    }
    let idec = |label: &str,
                stmts: &[pm::ManagedStatement],
                store: &credential::Store,
                integration_id: &[u8]| {
        pb(
            label,
            mp::integration_denied(
                stmts,
                store,
                integration_id,
                os_type,
                pic,
            ),
        );
    };
    idec(
        "man_idec_no_cred_bare_deny",
        &[ideny(b"svc")],
        &store_of(vec![]),
        b"svc",
    );
    idec(
        "man_idec_no_cred_account_deny",
        &[ideny(b"svc#org1")],
        &store_of(vec![]),
        b"svc",
    );
    let store_org1 = store_of(vec![(
        1,
        entry(b"c1", b"svc", true, org_value(b"org1")),
    )]);
    idec("man_idec_org_match", &[ideny(b"svc#org1")], &store_org1, b"svc");
    idec(
        "man_idec_org_bare_no_match",
        &[ideny(b"svc")],
        &store_org1,
        b"svc",
    );
    idec(
        "man_idec_org_wildcard",
        &[ideny(b"svc#*")],
        &store_org1,
        b"svc",
    );
    idec(
        "man_idec_allow_earliest",
        &[iallow(b"svc#org1"), ideny(b"*")],
        &store_org1,
        b"svc",
    );
    idec(
        "man_idec_other_action",
        &[stmt(b"provider.use", b"svc#org1", b"deny", b"m")],
        &store_org1,
        b"svc",
    );
    let store_no_meta =
        store_of(vec![(1, entry(b"c1", b"svc", true, keyv(None)))]);
    idec(
        "man_idec_no_metadata_bare",
        &[ideny(b"svc")],
        &store_no_meta,
        b"svc",
    );
    idec(
        "man_idec_no_metadata_account",
        &[ideny(b"svc#org1")],
        &store_no_meta,
        b"svc",
    );
    // active_entry selection: active flag, then seq, then id desc
    let store_active_wins = store_of(vec![
        (1, entry(b"c1", b"svc", false, org_value(b"org1"))),
        (2, entry(b"c2", b"svc", true, org_value(b"org2"))),
    ]);
    idec(
        "man_idec_active_wins_org2",
        &[ideny(b"svc#org2")],
        &store_active_wins,
        b"svc",
    );
    idec(
        "man_idec_active_wins_not_org1",
        &[ideny(b"svc#org1")],
        &store_active_wins,
        b"svc",
    );
    let store_newest_inactive = store_of(vec![
        (1, entry(b"c1", b"svc", false, org_value(b"org1"))),
        (5, entry(b"c2", b"svc", false, org_value(b"org2"))),
    ]);
    idec(
        "man_idec_newest_inactive",
        &[ideny(b"svc#org2")],
        &store_newest_inactive,
        b"svc",
    );
    let store_id_desc = store_of(vec![
        (3, entry(b"c1", b"svc", true, org_value(b"org1"))),
        (3, entry(b"c2", b"svc", true, org_value(b"org2"))),
    ]);
    idec(
        "man_idec_id_desc_tiebreak",
        &[ideny(b"svc#org2")],
        &store_id_desc,
        b"svc",
    );
    let store_other_integration = store_of(vec![(
        1,
        entry(b"c1", b"other", true, org_value(b"org1")),
    )]);
    idec(
        "man_idec_other_integration_bare",
        &[ideny(b"svc")],
        &store_other_integration,
        b"svc",
    );
    idec(
        "man_idec_other_integration_account",
        &[ideny(b"svc#org1")],
        &store_other_integration,
        b"svc",
    );
    let store_account_fallback = store_of(vec![(
        1,
        entry(
            b"c1",
            b"svc",
            true,
            keyv(Some(vec![
                mf(b"orgID", js(b"")),
                mf(b"accountID", js(b"acct7")),
            ])),
        ),
    )]);
    idec(
        "man_idec_account_fallback",
        &[ideny(b"svc#acct7")],
        &store_account_fallback,
        b"svc",
    );
}

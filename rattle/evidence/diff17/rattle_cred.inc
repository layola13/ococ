// credential: scenario fragment, assumes hex/p/po/pj and
// crate::credential / crate::json modules declared.
// Output lines prefixed cred_, mirroring oracle_cred.inc.
pub fn run_cred() {
    use crate::auth_models::{CredentialEntry, CredentialValue};
    use crate::credential as cred;
    use crate::json::Json;
    use std::cell::RefCell;
    use std::rc::Rc;

    fn key(k: &[u8]) -> CredentialValue {
        CredentialValue::Key {
            key: k.to_vec(),
            metadata: None,
        }
    }
    fn oauth(exp: i64) -> CredentialValue {
        CredentialValue::OAuth {
            method_id: b"m".to_vec(),
            refresh: b"r".to_vec(),
            access: b"a".to_vec(),
            expires: exp,
            metadata: None,
        }
    }
    fn show_v(label: &str, result: &Result<CredentialValue, Vec<u8>>) {
        match result {
            Ok(v) => println!("{} ok {}", label, hex(&cred::value_to_string(v))),
            Err(e) => println!("{} err {}", label, hex(e)),
        }
    }
    fn show_e(label: &str, result: &Result<CredentialEntry, Vec<u8>>) {
        match result {
            Ok(e) => println!("{} ok {}", label, hex(&cred::entry_to_string(e))),
            Err(e) => println!("{} err {}", label, hex(e)),
        }
    }
    fn ids(entries: &[CredentialEntry]) -> Vec<u8> {
        let mut out: Vec<u8> = Vec::new();
        for (i, e) in entries.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            out.extend_from_slice(&e.id);
            if e.active {
                out.push(b'*');
            }
        }
        out
    }
    fn opt_id(entry: &Option<CredentialEntry>) -> Vec<u8> {
        match entry {
            Some(e) => e.id.clone(),
            None => b"None".to_vec(),
        }
    }

    let values: Vec<&[u8]> = vec![
        b"{}",
        b"{\"type\":1}",
        b"{\"type\":\"key\",\"metadata\":1}",
        b"{\"type\":\"bogus\",\"metadata\":1}",
        b"{\"type\":\"bogus\"}",
        b"{\"type\":\"key\"}",
        b"{\"type\":\"key\",\"key\":2}",
        b"{\"type\":\"oauth\"}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\"}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\"}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\"}",
        b"{\"type\":\"external\"}",
        b"[]",
        b"\"x\"",
        b"null",
        b"42",
        b"true",
        b"{\"type\":\"key\",\"key\":\"k\",\"configuration\":1}",
        b"{\"type\":\"key\",\"configuration\":1}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":-1}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":1.5}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":\"5\"}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":9007199254740992}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":9007199254740991}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":1e3}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":-0}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":null}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":0,\"metadata\":{}}",
        b"{\"type\":\"key\",\"type\":\"external\",\"key\":\"k\",\"methodID\":\"m\"}",
        b"{\"type\":\"key\",\"key\":\"k\",\"metadata\":{\"a\":1,\"b\":2},\"configuration\":{\"b\":3,\"c\":4}}",
        b"{\"type\":\"key\",\"key\":\"k\",\"configuration\":{\"b\":3}}",
        b"{\"type\":\"key\",\"key\":\"k\",\"metadata\":{},\"configuration\":{}}",
        b"{\"type\":\"key\",\"key\":\"k\",\"metadata\":{\"a\":1},\"configuration\":{}}",
        b"{\"type\":\"oauth\",\"methodID\":\"m\",\"refresh\":\"r\",\"access\":\"a\",\"expires\":5,\"configuration\":{\"x\":1}}",
        b"{\"type\":\"external\",\"methodID\":\"m\",\"configuration\":1}",
        b"{\"type\":\"key\",\"key\":\"k\",\"zzz\":9,\"metadata\":null}",
        b"{\"type\":\"external\",\"methodID\":\"m\",\"metadata\":{\"n\":[1,true,null]},\"extra\":\"y\"}",
        b"{\"type\":\"KEY\",\"key\":\"k\"}",
        b"{\"type\":\"\",\"key\":\"k\"}",
        b"{",
        b"",
        b"{\"type\":\"key\",\"key\":\"k\",}",
    ];
    for (i, s) in values.iter().enumerate() {
        show_v(&format!("cred_v{}", i), &cred::value_of_string(s));
    }
    let public: Vec<&[u8]> = vec![
        b"{\"type\":\"key\",\"key\":\"k\",\"metadata\":{\"a\":1},\"configuration\":{\"b\":3}}",
        b"{\"type\":\"key\",\"key\":\"k\",\"configuration\":1}",
        b"{\"type\":\"key\",\"key\":\"k\",\"configuration\":{\"b\":3},\"configuration\":1}",
        b"[]",
        b"{\"type\":\"external\",\"methodID\":\"m\",\"configuration\":{\"x\":1}}",
    ];
    for (i, s) in public.iter().enumerate() {
        let result = match crate::json::parse(s) {
            Ok(j) => cred::value_of_json_public(&j),
            Err(e) => Err(crate::json::error_to_string(&e)),
        };
        show_v(&format!("cred_pub{}", i), &result);
    }
    let entries: Vec<&[u8]> = vec![
        b"{}",
        b"{\"id\":\"i\"}",
        b"{\"id\":\"i\",\"integrationID\":\"g\"}",
        b"{\"id\":\"i\",\"integrationID\":\"g\",\"label\":\"l\"}",
        b"{\"id\":\"i\",\"integrationID\":\"g\",\"label\":\"l\",\"active\":1}",
        b"{\"id\":\"i\",\"integrationID\":\"g\",\"label\":\"l\",\"active\":true}",
        b"{\"id\":\"i\",\"integrationID\":\"g\",\"label\":\"l\",\"active\":true,\"value\":{\"type\":\"bogus\"}}",
        b"[]",
        b"{\"id\":1,\"integrationID\":\"g\",\"label\":\"l\",\"active\":true,\"value\":{}}",
        b"{\"id\":\"i\",\"integrationID\":\"g\",\"label\":\"l\",\"active\":false,\"value\":{\"type\":\"key\",\"key\":\"k\",\"configuration\":{\"a\":1}},\"extra\":2}",
        b"{\"id\":\"i\",\"integrationID\":\"g\",\"label\":\"l\",\"active\":true,\"value\":null}",
        b"",
        b"{",
    ];
    for (i, s) in entries.iter().enumerate() {
        show_e(&format!("cred_e{}", i), &cred::entry_of_string(s));
    }
    // direct Json construction: duplicate keys, first match
    fn s(text: &[u8]) -> Json {
        Json::String(text.to_vec())
    }
    fn n(text: &[u8]) -> Json {
        Json::Number(text.to_vec())
    }
    let dup: Vec<Json> = vec![
        Json::Object(vec![
            (b"type".to_vec(), s(b"key")),
            (b"type".to_vec(), s(b"external")),
            (b"key".to_vec(), s(b"k")),
            (b"methodID".to_vec(), s(b"m")),
        ]),
        Json::Object(vec![
            (b"type".to_vec(), s(b"key")),
            (b"key".to_vec(), s(b"k")),
            (
                b"metadata".to_vec(),
                Json::Object(vec![(b"a".to_vec(), n(b"1"))]),
            ),
            (b"metadata".to_vec(), n(b"9")),
        ]),
        Json::Object(vec![
            (b"type".to_vec(), s(b"key")),
            (b"key".to_vec(), s(b"k")),
            (
                b"configuration".to_vec(),
                Json::Object(vec![(b"a".to_vec(), n(b"1"))]),
            ),
            (b"configuration".to_vec(), n(b"9")),
        ]),
        Json::Object(vec![
            (b"type".to_vec(), s(b"key")),
            (b"key".to_vec(), s(b"k")),
            (
                b"metadata".to_vec(),
                Json::Object(vec![
                    (b"a".to_vec(), n(b"1")),
                    (b"a".to_vec(), n(b"2")),
                    (b"b".to_vec(), n(b"3")),
                ]),
            ),
            (
                b"configuration".to_vec(),
                Json::Object(vec![(b"a".to_vec(), n(b"9")), (b"a".to_vec(), n(b"8"))]),
            ),
        ]),
        Json::Object(vec![
            (b"type".to_vec(), s(b"oauth")),
            (b"methodID".to_vec(), s(b"m")),
            (b"refresh".to_vec(), s(b"r")),
            (b"access".to_vec(), s(b"a")),
            (b"expires".to_vec(), n(b"5")),
            (b"expires".to_vec(), n(b"-1")),
        ]),
    ];
    for (i, j) in dup.iter().enumerate() {
        show_v(&format!("cred_dup{}", i), &cred::value_of_json(j));
    }
    for (i, j) in dup.iter().enumerate() {
        show_v(&format!("cred_duppub{}", i), &cred::value_of_json_public(j));
    }
    // encoding shapes
    let enc_values: Vec<CredentialValue> = vec![
        key(b"k"),
        CredentialValue::Key {
            key: b"k".to_vec(),
            metadata: Some(Vec::new()),
        },
        CredentialValue::Key {
            key: b"k\"\\\n".to_vec(),
            metadata: Some(vec![(b"a".to_vec(), n(b"1.50"))]),
        },
        oauth(0),
        CredentialValue::OAuth {
            method_id: b"m".to_vec(),
            refresh: b"r".to_vec(),
            access: b"a".to_vec(),
            expires: -5,
            metadata: Some(vec![(b"x".to_vec(), Json::Bool(true))]),
        },
        CredentialValue::External {
            method_id: b"m".to_vec(),
            metadata: Some(Vec::new()),
        },
    ];
    for (i, v) in enc_values.iter().enumerate() {
        pj(&format!("cred_enc{}", i), &cred::value_to_json(v));
        p(&format!("cred_encs{}", i), &cred::value_to_string(v));
        p(&format!("cred_method{}", i), &cred::method_name(v));
    }
    let entry0 = CredentialEntry {
        id: b"c0".to_vec(),
        integration_id: b"g".to_vec(),
        label: b"L".to_vec(),
        active: true,
        value: key(b"k"),
    };
    pj("cred_entry_json", &cred::entry_to_json(&entry0));
    show_e(
        "cred_roundtrip",
        &cred::entry_of_string(&cred::entry_to_string(&entry0)),
    );
    let info = cred::info_of_entry(&entry0);
    println!(
        "cred_info {} {} {} {}",
        hex(&info.id),
        hex(&info.integration_id),
        hex(&info.label),
        hex(&cred::method_name(&info.value))
    );
    // expiring boundaries; oracle max_int = 2^62-1
    let max_int: i64 = 4611686018427387903;
    let exp_cases: Vec<(i64, i64, Option<i64>)> = vec![
        (0, 0, None),
        (0, 10000000, None),
        (1000, 1000, Some(0)),
        (1001, 1000, Some(0)),
        (301000, 1000, None),
        (301001, 1000, None),
        (1000, 2000, Some(-500)),
        (1500, 2000, Some(-500)),
        (1501, 2000, Some(-500)),
        (1, 0, Some(0)),
        (5, max_int - 10, Some(100)),
        (5, max_int - 10, None),
        (-5, 0, Some(0)),
    ];
    for (i, (exp, now, margin)) in exp_cases.iter().enumerate() {
        let result = match margin {
            None => cred::expiring(&oauth(*exp), *now),
            Some(m) => cred::expiring_margin(&oauth(*exp), *now, *m),
        };
        println!("cred_exp{} {}", i, result);
    }
    println!(
        "cred_expkey {} cred_expext {}",
        cred::expiring(&key(b"k"), max_int),
        cred::expiring(
            &CredentialValue::External {
                method_id: b"m".to_vec(),
                metadata: None,
            },
            max_int
        )
    );
    // sorted direct: active asc, seq asc, id asc on tie
    fn row(id: &[u8], active: bool, seq: i64) -> cred::Stored {
        cred::Stored {
            entry: CredentialEntry {
                id: id.to_vec(),
                integration_id: b"g".to_vec(),
                label: b"l".to_vec(),
                active,
                value: CredentialValue::Key {
                    key: b"k".to_vec(),
                    metadata: None,
                },
            },
            seq,
        }
    }
    let sorted_rows = cred::sorted(&[
        row(b"b", true, 0),
        row(b"a", true, 0),
        row(b"z", false, 5),
        row(b"y", false, 5),
        row(b"q", false, 1),
        row(b"w", true, 9),
    ]);
    let sorted_entries: Vec<CredentialEntry> =
        sorted_rows.into_iter().map(|r| r.entry).collect();
    p("cred_sorted", &ids(&sorted_entries));

    // store scenario
    let mut ascending = || b"0123456789abcdef0123456789".to_vec();
    let log: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let mut st = cred::create_store();
    {
        let log1 = log.clone();
        cred::subscribe_switched(
            &mut st,
            Box::new(move |integration_id: &[u8], cid: Option<&[u8]>| {
                let mut line = integration_id.to_vec();
                line.push(b':');
                line.extend_from_slice(cid.unwrap_or(b"None"));
                log1.borrow_mut().push(line);
                Ok(())
            }),
        );
    }
    cred::subscribe_switched(
        &mut st,
        Box::new(|_: &[u8], _: Option<&[u8]>| Err(b"boom".to_vec())),
    );
    {
        let log2 = log.clone();
        cred::subscribe_switched(
            &mut st,
            Box::new(move |integration_id: &[u8], cid: Option<&[u8]>| {
                let mut line = b"second:".to_vec();
                line.extend_from_slice(integration_id);
                line.push(b':');
                line.extend_from_slice(cid.unwrap_or(b"None"));
                log2.borrow_mut().push(line);
                Ok(())
            }),
        );
    }
    fn dump(label: &str, st: &cred::Store, log: &Rc<RefCell<Vec<Vec<u8>>>>) {
        let mut joined: Vec<u8> = Vec::new();
        for (i, line) in log.borrow().iter().enumerate() {
            if i > 0 {
                joined.push(b',');
            }
            joined.extend_from_slice(line);
        }
        println!(
            "{} all={} log={}",
            label,
            hex(&ids(&cred::all(st))),
            hex(&joined)
        );
        log.borrow_mut().clear();
    }
    let c1 = cred::create(
        &mut st,
        Some(b"c1".to_vec()),
        None,
        None,
        b"g1",
        key(b"k1"),
        &mut ascending,
    )
    .unwrap_or(entry0.clone());
    println!("cred_c1 {} {} {}", hex(&c1.id), hex(&c1.label), c1.active);
    dump("cred_s1", &st, &log);
    let c2 = cred::create(
        &mut st,
        Some(b"c2".to_vec()),
        None,
        Some(false),
        b"g1",
        key(b"k2"),
        &mut ascending,
    )
    .unwrap_or(entry0.clone());
    println!("cred_c2_active {}", c2.active);
    dump("cred_s2", &st, &log);
    let c3 = cred::create(
        &mut st,
        Some(b"c3".to_vec()),
        None,
        Some(false),
        b"g2",
        key(b"k3"),
        &mut ascending,
    )
    .unwrap_or(entry0.clone());
    println!("cred_c3_active {}", c3.active);
    dump("cred_s3", &st, &log);
    let c4 = cred::create(
        &mut st,
        Some(b"c4".to_vec()),
        Some(b"four".to_vec()),
        Some(true),
        b"g1",
        key(b"k4"),
        &mut ascending,
    )
    .unwrap_or(entry0.clone());
    println!("cred_c4_active {}", c4.active);
    dump("cred_s4", &st, &log);
    println!(
        "cred_list_g1 {} cred_active_g1 {} cred_active_zz {} cred_get_c2 {} cred_get_zz {}",
        hex(&ids(&cred::list(&st, b"g1"))),
        hex(&opt_id(&cred::active_entry(&st, b"g1"))),
        hex(&opt_id(&cred::active_entry(&st, b"zz"))),
        hex(&opt_id(&cred::get(&st, b"c2"))),
        hex(&opt_id(&cred::get(&st, b"zz")))
    );
    match cred::create(
        &mut st,
        Some(b"c1".to_vec()),
        None,
        None,
        b"g9",
        key(b"kx"),
        &mut ascending,
    ) {
        Ok(_) => println!("cred_dup_create ok"),
        Err(e) => println!("cred_dup_create err {}", hex(&e)),
    }
    dump("cred_sdup", &st, &log);
    println!("cred_act_c4 {}", cred::activate(&mut st, b"c4"));
    dump("cred_s5", &st, &log);
    println!("cred_act_c1 {}", cred::activate(&mut st, b"c1"));
    dump("cred_s6", &st, &log);
    println!("cred_act_zz {}", cred::activate(&mut st, b"zz"));
    dump("cred_s7", &st, &log);
    println!(
        "cred_upd {} {} {} {}",
        cred::update(&mut st, b"c2", Some(b"L2".to_vec()), None),
        cred::update(&mut st, b"zz", Some(b"x".to_vec()), None),
        cred::update(&mut st, b"c2", None, None),
        cred::update(&mut st, b"c2", None, Some(oauth(7)))
    );
    println!(
        "cred_c2_after {}",
        hex(&match cred::get(&st, b"c2") {
            Some(e) => cred::entry_to_string(&e),
            None => b"None".to_vec(),
        })
    );
    dump("cred_s8", &st, &log);
    println!(
        "cred_ul {} {} {}",
        hex(&cred::unique_label(&st, b"g1", b"default")),
        hex(&cred::unique_label(&st, b"g1", b"L2")),
        hex(&cred::unique_label(&st, b"g9", b"default"))
    );
    let _ = cred::create(
        &mut st,
        Some(b"c5".to_vec()),
        Some(b"default 2".to_vec()),
        Some(false),
        b"g1",
        key(b"k5"),
        &mut ascending,
    );
    println!(
        "cred_ul2 {}",
        hex(&cred::unique_label(&st, b"g1", b"default"))
    );
    dump("cred_s9", &st, &log);
    println!("cred_rm_c5 {}", cred::remove(&mut st, b"c5"));
    dump("cred_s10", &st, &log);
    println!("cred_rm_c1 {}", cred::remove(&mut st, b"c1"));
    dump("cred_s11", &st, &log);
    println!("cred_rm_zz {}", cred::remove(&mut st, b"zz"));
    dump("cred_s12", &st, &log);
    cred::set_active(&mut st, b"g1", b"nope");
    dump("cred_s13", &st, &log);
    println!(
        "cred_active_after_setunknown {} list={}",
        hex(&opt_id(&cred::active_entry(&st, b"g1"))),
        hex(&ids(&cred::list(&st, b"g1")))
    );
    println!("cred_act_unflagged {}", cred::activate(&mut st, b"c4"));
    dump("cred_s14", &st, &log);
    println!("cred_rm_unflagged {}", cred::remove(&mut st, b"c4"));
    dump("cred_s15", &st, &log);
    for e in cred::all(&st) {
        if e.integration_id.as_slice() == b"g1" {
            cred::remove(&mut st, &e.id);
        }
    }
    dump("cred_s16", &st, &log);
    cred::publish_switched(&mut st, b"gx", None);
    dump("cred_s17_publish", &st, &log);
    // unique_label gap: default + default 3 taken -> default 2
    let mut stu = cred::create_store();
    let _ = cred::create(
        &mut stu,
        Some(b"u1".to_vec()),
        Some(b"default".to_vec()),
        None,
        b"g",
        key(b"k"),
        &mut ascending,
    );
    let _ = cred::create(
        &mut stu,
        Some(b"u2".to_vec()),
        Some(b"default 3".to_vec()),
        Some(false),
        b"g",
        key(b"k"),
        &mut ascending,
    );
    let _ = cred::create(
        &mut stu,
        Some(b"u3".to_vec()),
        Some(b"default 2".to_vec()),
        None,
        b"h",
        key(b"k"),
        &mut ascending,
    );
    p("cred_ul_gap", &cred::unique_label(&stu, b"g", b"default"));
    // connection order / getenv short-circuit
    let mut st2 = cred::create_store();
    let _ = cred::create(&mut st2, Some(b"a1".to_vec()), None, None, b"own", key(b"k"), &mut ascending);
    let _ = cred::create(&mut st2, Some(b"a2".to_vec()), None, Some(false), b"own", key(b"k"), &mut ascending);
    let _ = cred::create(&mut st2, Some(b"b1".to_vec()), None, None, b"shared", key(b"k"), &mut ascending);
    let _ = cred::create(&mut st2, Some(b"b2".to_vec()), None, Some(false), b"shared", key(b"k"), &mut ascending);
    let calls: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    fn conn(
        label: &str,
        st: &cred::Store,
        shared: &[Vec<u8>],
        env: &[Vec<u8>],
        identity: bool,
        calls: &Rc<RefCell<Vec<Vec<u8>>>>,
    ) {
        calls.borrow_mut().clear();
        let calls2 = calls.clone();
        let mut getenv = move |name: &[u8]| -> Option<Vec<u8>> {
            calls2.borrow_mut().push(name.to_vec());
            match name {
                b"E1" => Some(Vec::new()),
                b"E2" => Some(b"v".to_vec()),
                _ => None,
            }
        };
        let result = cred::connection_credential_id(st, b"own", shared, env, &mut getenv, identity);
        let mut joined: Vec<u8> = Vec::new();
        for (i, name) in calls.borrow().iter().enumerate() {
            if i > 0 {
                joined.push(b',');
            }
            joined.extend_from_slice(name);
        }
        println!(
            "{} {} calls={}",
            label,
            hex(&result.unwrap_or_else(|| b"None".to_vec())),
            hex(&joined)
        );
    }
    let shared1 = vec![b"shared".to_vec()];
    let env12 = vec![b"E1".to_vec(), b"E2".to_vec()];
    conn("cred_conn_shared", &st2, &shared1, &env12, false, &calls);
    conn("cred_conn_own", &st2, &[], &env12, false, &calls);
    conn("cred_conn_identity", &st2, &shared1, &[b"E2".to_vec()], true, &calls);
    conn(
        "cred_conn_shared_empty",
        &st2,
        &[b"empty".to_vec(), b"shared".to_vec()],
        &[],
        false,
        &calls,
    );
    conn(
        "cred_conn_shared_two",
        &st2,
        &[b"shared".to_vec(), b"own".to_vec()],
        &[],
        false,
        &calls,
    );
    let mut st3 = cred::create_store();
    conn(
        "cred_conn_env",
        &st3,
        &[],
        &[b"E1".to_vec(), b"E2".to_vec(), b"E3".to_vec()],
        false,
        &calls,
    );
    conn(
        "cred_conn_env_first",
        &st3,
        &[],
        &[b"E2".to_vec(), b"E1".to_vec()],
        false,
        &calls,
    );
    conn("cred_conn_none", &st3, &[], &[], false, &calls);
    println!(
        "cred_conn_entry {} {} {} {}",
        hex(&opt_id(&cred::connection_entry(&st2, b"own", &shared1))),
        hex(&opt_id(&cred::connection_entry(&st2, b"own", &[]))),
        hex(&opt_id(&cred::connection_entry(
            &st2,
            b"own",
            &[b"empty".to_vec(), b"shared".to_vec()]
        ))),
        hex(&opt_id(&cred::connection_entry(&st3, b"own", &[])))
    );
    p("cred_st2_all", &ids(&cred::all(&st2)));
    // auto id shape only: clock/random host-side
    let auto = cred::create(&mut st3, None, None, None, b"g", key(b"k"), &mut ascending)
        .unwrap_or(entry0.clone());
    println!(
        "cred_auto len={} prefix={} active={} label={}",
        auto.id.len(),
        hex(&auto.id[..5]),
        auto.active,
        hex(&auto.label)
    );
    let generated = cred::create_id(&mut ascending);
    println!(
        "cred_create_id len={} prefix={}",
        generated.len(),
        hex(&generated[..5])
    );
}

// flag_service + server_seed_flags: scenario fragment, assumes
// hex/p/po/pj and crate::json / crate::server_seed_flags /
// crate::flag_service modules declared. Output lines prefixed
// flg_, mirroring oracle_flg.inc. Entries/getenv doubles are
// mutable cells simulating config.updated.
pub fn run_flg() {
    use crate::flag_service as fs;
    use crate::json::Json;
    use crate::server_seed_flags as ss;
    use std::cell::{Cell, RefCell};
    use std::rc::Rc;

    fn pi(label: &str, n: i64) {
        println!("{} {}", label, n);
    }
    fn pb(label: &str, b: bool) {
        println!("{} {}", label, b);
    }
    fn pl(label: &str, xs: &[Vec<u8>]) {
        pi(&format!("{}.n", label), xs.len() as i64);
        for (i, s) in xs.iter().enumerate() {
            p(&format!("{}.{}", label, i), s);
        }
    }
    fn pst(label: &str, states: &[(Vec<u8>, ss::FlagState)]) {
        pi(&format!("{}.n", label), states.len() as i64);
        let mut out: Vec<u8> = Vec::new();
        for (i, (key, state)) in states.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            out.extend_from_slice(key);
            out.push(b'=');
            out.push(if state.enabled { b'1' } else { b'0' });
            out.push(b':');
            out.extend_from_slice(&state.source);
        }
        p(label, &out);
    }
    fn v(s: &[u8]) -> Vec<u8> {
        Vec::from(s)
    }
    fn fb(key: &[u8], value: bool) -> (Vec<u8>, Json) {
        (v(key), Json::Bool(value))
    }
    fn doc_exp(experimental: Json) -> ss::FlagEntry {
        ss::FlagEntry::Document(Some(experimental))
    }
    fn doc(fields: Vec<(Vec<u8>, Json)>) -> ss::FlagEntry {
        doc_exp(Json::Object(fields))
    }
    fn doc_none() -> ss::FlagEntry {
        ss::FlagEntry::Document(None)
    }
    // Host projection: first "experimental" value in extra.
    fn doc_extra(extra: Vec<(Vec<u8>, Json)>) -> ss::FlagEntry {
        let mut experimental: Option<Json> = None;
        for (name, value) in extra {
            if name.as_slice() == b"experimental" {
                experimental = Some(value);
                break;
            }
        }
        ss::FlagEntry::Document(experimental)
    }
    fn integ(fields: Vec<(Vec<u8>, Json)>) -> ss::FlagEntry {
        ss::FlagEntry::Integration(Some(Json::Object(fields)))
    }
    fn well(fields: Vec<(Vec<u8>, Json)>) -> ss::FlagEntry {
        ss::FlagEntry::Wellknown(Some(Json::Object(fields)))
    }
    fn dir() -> ss::FlagEntry {
        ss::FlagEntry::Directory
    }
    fn getenv_of(env: Option<&[u8]>) -> ss::GetenvFn {
        let env: Option<Vec<u8>> = env.map(|value| v(value));
        Rc::new(move |name: &[u8]| {
            if name == b"OPENCODE_FLAGS" {
                env.clone()
            } else {
                None
            }
        })
    }
    fn res(label: &str, channel: &[u8], env: Option<&[u8]>, entries: &[ss::FlagEntry]) {
        pst(label, &ss::resolve_flags(&getenv_of(env), channel, entries));
    }
    fn note(log: &Rc<RefCell<Vec<Vec<u8>>>>, entry: Vec<u8>) {
        log.borrow_mut().push(entry);
    }
    fn join_keys(keys: &[Vec<u8>]) -> Vec<u8> {
        let mut out: Vec<u8> = Vec::new();
        for (i, key) in keys.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            out.extend_from_slice(key);
        }
        out
    }
    fn subscriber(log: &Rc<RefCell<Vec<Vec<u8>>>>, prefix: &'static [u8]) -> fs::Subscriber {
        let log = log.clone();
        Rc::new(move |keys: &[Vec<u8>]| {
            let mut entry = v(prefix);
            entry.push(b':');
            entry.extend_from_slice(&join_keys(keys));
            note(&log, entry);
        })
    }
    fn fire(cb_ref: &Rc<RefCell<Option<fs::RefreshFn>>>) {
        let cb = cb_ref.borrow().clone().unwrap();
        cb();
    }
    // --- tables ---
    pl("flg_registry", &ss::flag_registry());
    pl("flg_ui", &ss::flag_ui());
    pl("flg_opt_in_only", &ss::flag_opt_in_only());
    pl("flg_local_only", &ss::flag_local_only());
    // --- resolve_flags: channel / default ---
    res("flg_res_local", b"local", None, &[]);
    res("flg_res_dev", b"dev", None, &[]);
    res("flg_res_prod", b"prod", None, &[]);
    res("flg_res_empty_channel", b"", None, &[]);
    res("flg_res_Local", b"Local", None, &[]);
    res("flg_res_local_space", b"local ", None, &[]);
    res("flg_res_local_dir_only", b"local", None, &[dir()]);
    // --- resolve_flags: OPENCODE_FLAGS ---
    res("flg_res_env_empty", b"prod", Some(b""), &[]);
    res("flg_res_env_all", b"prod", Some(b"all"), &[]);
    res("flg_res_env_minus_all", b"local", Some(b"-all"), &[]);
    res(
        "flg_res_env_all_minus",
        b"prod",
        Some(b"all,-todo,-artifacts"),
        &[],
    );
    res(
        "flg_res_env_explicit",
        b"prod",
        Some(b"todo,artifacts,opencode_api"),
        &[],
    );
    res(
        "flg_res_env_minus_local",
        b"local",
        Some(b"-artifacts,-todo"),
        &[],
    );
    res(
        "flg_res_env_repeat_off",
        b"prod",
        Some(b"artifacts,-artifacts"),
        &[],
    );
    res(
        "flg_res_env_repeat_on",
        b"prod",
        Some(b"-artifacts,artifacts"),
        &[],
    );
    res("flg_res_env_all_repeat_off", b"prod", Some(b"all,-all"), &[]);
    res(
        "flg_res_env_all_repeat_on",
        b"prod",
        Some(b" -all , all "),
        &[],
    );
    res(
        "flg_res_env_whitespace",
        b"prod",
        Some(b" \t artifacts \r\n , \x0b\x0c todo \x0b ,,-machines\x0c"),
        &[],
    );
    res(
        "flg_res_env_empty_items",
        b"prod",
        Some(b",, ,artifacts,,"),
        &[],
    );
    res(
        "flg_res_env_dash_forms",
        b"prod",
        Some(b"-,--artifacts,- artifacts,artifacts"),
        &[],
    );
    res(
        "flg_res_env_case_unknown",
        b"prod",
        Some(b"Artifacts,ARTIFACTS,unknown"),
        &[],
    );
    res("flg_res_env_all_plus_optin", b"prod", Some(b"all,todo"), &[]);
    res("flg_res_env_all_local", b"local", Some(b"all"), &[]);
    res(
        "flg_res_env_only_spaces",
        b"local",
        Some(b" \x0b\x0c\t "),
        &[],
    );
    // --- resolve_flags: experimental config ---
    res(
        "flg_res_cfg_all_flags",
        b"prod",
        None,
        &[doc(vec![fb(b"all_flags", true)])],
    );
    res(
        "flg_res_cfg_all_flags_false_local",
        b"local",
        None,
        &[doc(vec![fb(b"all_flags", false)])],
    );
    res(
        "flg_res_cfg_single",
        b"prod",
        None,
        &[doc(vec![
            fb(b"artifacts", true),
            fb(b"todo", true),
            fb(b"opencode_api", true),
        ])],
    );
    res(
        "flg_res_cfg_single_false_local",
        b"local",
        None,
        &[doc(vec![fb(b"artifacts", false)])],
    );
    res(
        "flg_res_cfg_last_wins_a",
        b"prod",
        None,
        &[
            doc(vec![fb(b"artifacts", true)]),
            doc(vec![fb(b"todo", true)]),
        ],
    );
    res(
        "flg_res_cfg_last_wins_b",
        b"prod",
        None,
        &[
            doc(vec![fb(b"todo", true)]),
            doc(vec![fb(b"artifacts", true)]),
        ],
    );
    res(
        "flg_res_cfg_noexp_keeps",
        b"prod",
        None,
        &[doc(vec![fb(b"artifacts", true)]), doc_none(), dir()],
    );
    res(
        "flg_res_cfg_empty_clears",
        b"prod",
        None,
        &[doc(vec![fb(b"artifacts", true)]), doc(vec![])],
    );
    res(
        "flg_res_cfg_nonobj_bool_clears",
        b"prod",
        None,
        &[doc(vec![fb(b"artifacts", true)]), doc_exp(Json::Bool(true))],
    );
    res(
        "flg_res_cfg_nonobj_string_clears",
        b"prod",
        None,
        &[
            doc(vec![fb(b"artifacts", true)]),
            doc_exp(Json::String(v(b"x"))),
        ],
    );
    res(
        "flg_res_cfg_nonobj_array_clears",
        b"prod",
        None,
        &[
            doc(vec![fb(b"artifacts", true)]),
            doc_exp(Json::Array(vec![Json::Bool(true)])),
        ],
    );
    res(
        "flg_res_cfg_nonobj_null_clears",
        b"prod",
        None,
        &[doc(vec![fb(b"artifacts", true)]), doc_exp(Json::Null)],
    );
    res(
        "flg_res_cfg_nonobj_number_clears",
        b"prod",
        None,
        &[
            doc(vec![fb(b"artifacts", true)]),
            doc_exp(Json::Number(v(b"1"))),
        ],
    );
    res(
        "flg_res_cfg_all_flags_fold",
        b"prod",
        None,
        &[
            doc(vec![fb(b"all_flags", true)]),
            doc(vec![fb(b"artifacts", false)]),
        ],
    );
    res(
        "flg_res_cfg_all_flags_later_false",
        b"prod",
        None,
        &[
            doc(vec![fb(b"all_flags", true)]),
            doc(vec![fb(b"all_flags", false)]),
        ],
    );
    res(
        "flg_res_cfg_all_flags_nonbool_later",
        b"prod",
        None,
        &[
            doc(vec![fb(b"all_flags", true)]),
            doc(vec![(v(b"all_flags"), Json::String(v(b"yes")))]),
        ],
    );
    res(
        "flg_res_cfg_all_flags_nonbool_alone",
        b"prod",
        None,
        &[doc(vec![(v(b"all_flags"), Json::Number(v(b"1")))])],
    );
    res(
        "flg_res_cfg_all_flags_nonobj_later",
        b"prod",
        None,
        &[
            doc(vec![fb(b"all_flags", true)]),
            doc_exp(Json::Bool(false)),
        ],
    );
    res(
        "flg_res_cfg_dup_key_first_false",
        b"prod",
        None,
        &[doc(vec![fb(b"artifacts", false), fb(b"artifacts", true)])],
    );
    res(
        "flg_res_cfg_dup_key_first_true",
        b"prod",
        None,
        &[doc(vec![fb(b"artifacts", true), fb(b"artifacts", false)])],
    );
    res(
        "flg_res_cfg_dup_all_flags_first",
        b"prod",
        None,
        &[doc(vec![fb(b"all_flags", false), fb(b"all_flags", true)])],
    );
    res(
        "flg_res_cfg_dup_experimental_first",
        b"prod",
        None,
        &[doc_extra(vec![
            (
                v(b"experimental"),
                Json::Object(vec![fb(b"artifacts", true)]),
            ),
            (v(b"experimental"), Json::Object(vec![fb(b"todo", true)])),
        ])],
    );
    res(
        "flg_res_cfg_dup_experimental_rev",
        b"prod",
        None,
        &[doc_extra(vec![
            (v(b"experimental"), Json::Object(vec![fb(b"todo", true)])),
            (
                v(b"experimental"),
                Json::Object(vec![fb(b"artifacts", true)]),
            ),
        ])],
    );
    res(
        "flg_res_cfg_entry_kinds",
        b"prod",
        None,
        &[
            integ(vec![fb(b"artifacts", true)]),
            dir(),
            well(vec![fb(b"todo", true)]),
        ],
    );
    res(
        "flg_res_cfg_integ_clears_well",
        b"prod",
        None,
        &[well(vec![fb(b"artifacts", true)]), integ(vec![])],
    );
    res(
        "flg_res_cfg_nonbool_values",
        b"prod",
        None,
        &[doc(vec![
            (v(b"artifacts"), Json::String(v(b"true"))),
            (v(b"todo"), Json::Number(v(b"1"))),
            (v(b"machines"), Json::Null),
        ])],
    );
    res(
        "flg_res_cfg_nonbool_false_local",
        b"local",
        None,
        &[doc(vec![(v(b"artifacts"), Json::String(v(b"false")))])],
    );
    res(
        "flg_res_cfg_all_flags_optin",
        b"prod",
        None,
        &[doc(vec![
            fb(b"all_flags", true),
            fb(b"todo", true),
            fb(b"env_secrets", false),
        ])],
    );
    // --- resolve_flags: precedence env > config > default ---
    res(
        "flg_res_env_beats_cfg_off",
        b"prod",
        Some(b"-artifacts"),
        &[doc(vec![fb(b"artifacts", true)])],
    );
    res(
        "flg_res_env_beats_cfg_on",
        b"prod",
        Some(b"artifacts"),
        &[doc(vec![fb(b"artifacts", false)])],
    );
    res(
        "flg_res_env_all_beats_cfg_false",
        b"prod",
        Some(b"all"),
        &[doc(vec![fb(b"artifacts", false)])],
    );
    res(
        "flg_res_minus_all_cfg_all_flags",
        b"prod",
        Some(b"-all"),
        &[doc(vec![fb(b"all_flags", true)])],
    );
    res(
        "flg_res_env_all_cfg_optin_false",
        b"prod",
        Some(b"all"),
        &[doc(vec![fb(b"todo", false), fb(b"artifacts", false)])],
    );
    // --- resolve_flags: local_only ---
    res(
        "flg_res_local_only_forced",
        b"prod",
        Some(b"all,opencode_api"),
        &[doc(vec![
            fb(b"all_flags", true),
            fb(b"opencode_api", true),
        ])],
    );
    res(
        "flg_res_local_only_env_off_local",
        b"local",
        Some(b"-opencode_api"),
        &[],
    );
    res(
        "flg_res_local_only_cfg_off_dev",
        b"dev",
        None,
        &[doc(vec![fb(b"opencode_api", false)])],
    );
    res(
        "flg_res_local_only_cfg_on_dev",
        b"dev",
        None,
        &[doc(vec![fb(b"opencode_api", true)])],
    );
    // --- resolve_flags: getenv consultation ---
    let getenv_calls: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let counting_getenv: ss::GetenvFn = {
        let getenv_calls = getenv_calls.clone();
        Rc::new(move |name: &[u8]| {
            getenv_calls.borrow_mut().push(v(name));
            Some(v(b"artifacts"))
        })
    };
    pst(
        "flg_res_getenv_counting",
        &ss::resolve_flags(&counting_getenv, b"prod", &[]),
    );
    pl("flg_res_getenv_calls", &getenv_calls.borrow());
    // --- flag_ui_json ---
    pj(
        "flg_ui_json_local",
        &ss::flag_ui_json(&ss::resolve_flags(&getenv_of(None), b"local", &[])),
    );
    pj(
        "flg_ui_json_prod",
        &ss::flag_ui_json(&ss::resolve_flags(&getenv_of(None), b"prod", &[])),
    );
    pj(
        "flg_ui_json_custom",
        &ss::flag_ui_json(&[
            (
                v(b"full_codemode"),
                ss::FlagState {
                    enabled: true,
                    source: v(b"env"),
                },
            ),
            (
                v(b"full_codemode"),
                ss::FlagState {
                    enabled: false,
                    source: v(b"config"),
                },
            ),
            (
                v(b"env_secrets"),
                ss::FlagState {
                    enabled: true,
                    source: v(b"config"),
                },
            ),
            (
                v(b"unknown"),
                ss::FlagState {
                    enabled: true,
                    source: v(b"env"),
                },
            ),
        ]),
    );
    pj("flg_ui_json_empty", &ss::flag_ui_json(&[]));
    // --- flag_service: make close-the-gap refresh ---
    let log: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let entries_ref: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(vec![doc(vec![fb(b"artifacts", true)])]));
    let env_ref: Rc<RefCell<Option<Vec<u8>>>> = Rc::new(RefCell::new(None));
    let entries_calls = Rc::new(Cell::new(0i64));
    let getenv_calls2 = Rc::new(Cell::new(0i64));
    let cb_ref: Rc<RefCell<Option<fs::RefreshFn>>> = Rc::new(RefCell::new(None));
    let subscribe_calls = Rc::new(Cell::new(0i64));
    let svc = {
        let entries: fs::EntriesFn = {
            let entries_ref = entries_ref.clone();
            let entries_calls = entries_calls.clone();
            Rc::new(move || {
                entries_calls.set(entries_calls.get() + 1);
                entries_ref.borrow().clone()
            })
        };
        let getenv: ss::GetenvFn = {
            let env_ref = env_ref.clone();
            let getenv_calls2 = getenv_calls2.clone();
            Rc::new(move |name: &[u8]| {
                getenv_calls2.set(getenv_calls2.get() + 1);
                if name == b"OPENCODE_FLAGS" {
                    env_ref.borrow().clone()
                } else {
                    None
                }
            })
        };
        let mut subscribe_updated = {
            let cb_ref = cb_ref.clone();
            let subscribe_calls = subscribe_calls.clone();
            let entries_ref = entries_ref.clone();
            move |cb: fs::RefreshFn| {
                subscribe_calls.set(subscribe_calls.get() + 1);
                *cb_ref.borrow_mut() = Some(cb);
                // config.updated lands between initial read and
                // the gap-closing refresh
                *entries_ref.borrow_mut() = vec![doc(vec![fb(b"todo", true)])];
            }
        };
        fs::make(entries, b"prod", getenv, &mut subscribe_updated)
    };
    pi("flg_svc_make_entries_calls", entries_calls.get());
    pi("flg_svc_make_getenv_calls", getenv_calls2.get());
    pi("flg_svc_make_subscribe_calls", subscribe_calls.get());
    pst("flg_svc_make_current", &fs::current(&svc));
    // synchronous fire during subscribe, then make refreshes again
    let entries_ref_b: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(vec![doc(vec![fb(b"artifacts", true)])]));
    let entries_calls_b = Rc::new(Cell::new(0i64));
    let svc_b = {
        let entries: fs::EntriesFn = {
            let entries_ref_b = entries_ref_b.clone();
            let entries_calls_b = entries_calls_b.clone();
            Rc::new(move || {
                entries_calls_b.set(entries_calls_b.get() + 1);
                entries_ref_b.borrow().clone()
            })
        };
        let mut subscribe_updated = {
            let entries_ref_b = entries_ref_b.clone();
            move |cb: fs::RefreshFn| {
                *entries_ref_b.borrow_mut() =
                    vec![doc(vec![fb(b"machines", true)])];
                cb();
            }
        };
        fs::make(entries, b"prod", getenv_of(None), &mut subscribe_updated)
    };
    pi("flg_svc_make_sync_entries_calls", entries_calls_b.get());
    pst("flg_svc_make_sync_current", &fs::current(&svc_b));
    // --- flag_service: lifecycle, changed flips, subscriber order ---
    let entries_ref: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(Vec::new()));
    let env_ref: Rc<RefCell<Option<Vec<u8>>>> = Rc::new(RefCell::new(None));
    let entries_calls = Rc::new(Cell::new(0i64));
    let cb_ref: Rc<RefCell<Option<fs::RefreshFn>>> = Rc::new(RefCell::new(None));
    let svc = {
        let entries: fs::EntriesFn = {
            let entries_ref = entries_ref.clone();
            let entries_calls = entries_calls.clone();
            Rc::new(move || {
                entries_calls.set(entries_calls.get() + 1);
                entries_ref.borrow().clone()
            })
        };
        let getenv: ss::GetenvFn = {
            let env_ref = env_ref.clone();
            Rc::new(move |name: &[u8]| {
                if name == b"OPENCODE_FLAGS" {
                    env_ref.borrow().clone()
                } else {
                    None
                }
            })
        };
        let mut subscribe_updated = {
            let cb_ref = cb_ref.clone();
            move |cb: fs::RefreshFn| {
                *cb_ref.borrow_mut() = Some(cb);
            }
        };
        fs::make(entries, b"local", getenv, &mut subscribe_updated)
    };
    pi("flg_svc_life_entries_calls_make", entries_calls.get());
    pst("flg_svc_life_current_make", &fs::current(&svc));
    fs::on_changes(&svc, subscriber(&log, b"s1"));
    fs::on_changes(&svc, subscriber(&log, b"s2"));
    fire(&cb_ref);
    pl("flg_svc_life_log_nochange", &log.borrow());
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"artifacts", false)])];
    fire(&cb_ref);
    pl("flg_svc_life_log_flip_off", &log.borrow());
    fire(&cb_ref);
    pl("flg_svc_life_log_repeat", &log.borrow());
    // source-only change: enabled stays off, no notification
    *entries_ref.borrow_mut() = Vec::new();
    *env_ref.borrow_mut() = Some(v(b"-artifacts"));
    fire(&cb_ref);
    pl("flg_svc_life_log_source_only", &log.borrow());
    pst("flg_svc_life_current_source_only", &fs::current(&svc));
    *env_ref.borrow_mut() = None;
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"todo", true)])];
    fire(&cb_ref);
    pl("flg_svc_life_log_flip_two", &log.borrow());
    // enabled/all resolve fresh; current stays stale until refresh
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"artifacts", false)])];
    pb("flg_svc_life_enabled_fresh", fs::enabled(&svc, b"artifacts"));
    pb("flg_svc_life_enabled_todo_fresh", fs::enabled(&svc, b"todo"));
    pb("flg_svc_life_enabled_unknown", fs::enabled(&svc, b"unknown"));
    pb("flg_svc_life_enabled_all_key", fs::enabled(&svc, b"all"));
    pst("flg_svc_life_all_fresh", &fs::all(&svc));
    pst("flg_svc_life_current_stale", &fs::current(&svc));
    fire(&cb_ref);
    pl("flg_svc_life_log_after_stale", &log.borrow());
    // late subscriber sees only later flips, in registration order
    fs::on_changes(&svc, subscriber(&log, b"s3"));
    *entries_ref.borrow_mut() = Vec::new();
    fs::refresh(&svc);
    pl("flg_svc_life_log_late_sub", &log.borrow());
    pst("flg_svc_life_current_final", &fs::current(&svc));
    pi("flg_svc_life_entries_calls_final", entries_calls.get());
    // env-only flip through the updated callback
    *env_ref.borrow_mut() = Some(v(b"-artifacts,-machines,todo"));
    fire(&cb_ref);
    pl("flg_svc_life_log_env_flip", &log.borrow());
    pst("flg_svc_life_current_env_flip", &fs::current(&svc));
    // --- flag_service: reentrant subscriber ---
    let log: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let entries_ref: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(Vec::new()));
    let cb_ref: Rc<RefCell<Option<fs::RefreshFn>>> = Rc::new(RefCell::new(None));
    let svc = {
        let entries: fs::EntriesFn = {
            let entries_ref = entries_ref.clone();
            Rc::new(move || entries_ref.borrow().clone())
        };
        let mut subscribe_updated = {
            let cb_ref = cb_ref.clone();
            move |cb: fs::RefreshFn| {
                *cb_ref.borrow_mut() = Some(cb);
            }
        };
        fs::make(entries, b"prod", getenv_of(None), &mut subscribe_updated)
    };
    let reentered = Rc::new(Cell::new(false));
    {
        let log = log.clone();
        let reentered = reentered.clone();
        let entries_ref = entries_ref.clone();
        let cb_ref = cb_ref.clone();
        fs::on_changes(
            &svc,
            Rc::new(move |keys: &[Vec<u8>]| {
                let mut entry = v(b"r1:");
                entry.extend_from_slice(&join_keys(keys));
                note(&log, entry);
                if !reentered.get() {
                    reentered.set(true);
                    *entries_ref.borrow_mut() = Vec::new();
                    fire(&cb_ref);
                }
            }),
        );
    }
    {
        let log = log.clone();
        let svc2 = svc.clone();
        fs::on_changes(
            &svc,
            Rc::new(move |keys: &[Vec<u8>]| {
                let mut entry = v(b"r2:");
                entry.extend_from_slice(&join_keys(keys));
                note(&log, entry);
                // registering during notify: not called this round
                fs::on_changes(&svc2, subscriber(&log, b"r3"));
            }),
        );
    }
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"artifacts", true)])];
    fire(&cb_ref);
    pl("flg_svc_reenter_log1", &log.borrow());
    *entries_ref.borrow_mut() = vec![doc(vec![
        fb(b"artifacts", true),
        fb(b"machines", true),
    ])];
    fire(&cb_ref);
    pl("flg_svc_reenter_log2", &log.borrow());
    pst("flg_svc_reenter_current", &fs::current(&svc));
    // --- start_session_search ---
    p("flg_session_search_id", &fs::session_search_id());
    let starts = Rc::new(Cell::new(0i64));
    let entries_ref: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(vec![doc(vec![fb(b"sqlite_fts", true)])]));
    let env_ref: Rc<RefCell<Option<Vec<u8>>>> = Rc::new(RefCell::new(None));
    let cb_ref: Rc<RefCell<Option<fs::RefreshFn>>> = Rc::new(RefCell::new(None));
    let svc = {
        let entries: fs::EntriesFn = {
            let entries_ref = entries_ref.clone();
            Rc::new(move || entries_ref.borrow().clone())
        };
        let getenv: ss::GetenvFn = {
            let env_ref = env_ref.clone();
            Rc::new(move |name: &[u8]| {
                if name == b"OPENCODE_FLAGS" {
                    env_ref.borrow().clone()
                } else {
                    None
                }
            })
        };
        let mut subscribe_updated = {
            let cb_ref = cb_ref.clone();
            move |cb: fs::RefreshFn| {
                *cb_ref.borrow_mut() = Some(cb);
            }
        };
        fs::make(entries, b"prod", getenv, &mut subscribe_updated)
    };
    {
        let starts = starts.clone();
        fs::start_session_search(
            &svc,
            Rc::new(move || starts.set(starts.get() + 1)),
        );
    }
    pi("flg_search_starts_initial_on", starts.get());
    fire(&cb_ref);
    pi("flg_search_starts_nochange", starts.get());
    *entries_ref.borrow_mut() = vec![doc(vec![
        fb(b"sqlite_fts", true),
        fb(b"artifacts", true),
    ])];
    fire(&cb_ref);
    pi("flg_search_starts_unrelated", starts.get());
    *entries_ref.borrow_mut() = Vec::new();
    *env_ref.borrow_mut() = Some(v(b"sqlite_fts"));
    fire(&cb_ref);
    pi("flg_search_starts_source_only", starts.get());
    *env_ref.borrow_mut() = None;
    fire(&cb_ref);
    pi("flg_search_starts_flip_off", starts.get());
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"sqlite_fts", true)])];
    fire(&cb_ref);
    pi("flg_search_starts_flip_on_again", starts.get());
    // initial off
    let starts = Rc::new(Cell::new(0i64));
    let entries_ref: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(Vec::new()));
    let cb_ref: Rc<RefCell<Option<fs::RefreshFn>>> = Rc::new(RefCell::new(None));
    let svc = {
        let entries: fs::EntriesFn = {
            let entries_ref = entries_ref.clone();
            Rc::new(move || entries_ref.borrow().clone())
        };
        let mut subscribe_updated = {
            let cb_ref = cb_ref.clone();
            move |cb: fs::RefreshFn| {
                *cb_ref.borrow_mut() = Some(cb);
            }
        };
        fs::make(entries, b"prod", getenv_of(None), &mut subscribe_updated)
    };
    {
        let starts = starts.clone();
        fs::start_session_search(
            &svc,
            Rc::new(move || starts.set(starts.get() + 1)),
        );
    }
    pi("flg_search_off_starts_initial", starts.get());
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"artifacts", true)])];
    fire(&cb_ref);
    pi("flg_search_off_starts_unrelated", starts.get());
    *entries_ref.borrow_mut() = vec![doc(vec![
        fb(b"artifacts", true),
        fb(b"sqlite_fts", true),
    ])];
    fire(&cb_ref);
    pi("flg_search_off_starts_flip_on", starts.get());
    // earlier subscriber mutates entries before the search
    // subscriber runs: apply() resolves fresh and sees it off
    let starts = Rc::new(Cell::new(0i64));
    let entries_ref: Rc<RefCell<Vec<ss::FlagEntry>>> =
        Rc::new(RefCell::new(Vec::new()));
    let cb_ref: Rc<RefCell<Option<fs::RefreshFn>>> = Rc::new(RefCell::new(None));
    let svc = {
        let entries: fs::EntriesFn = {
            let entries_ref = entries_ref.clone();
            Rc::new(move || entries_ref.borrow().clone())
        };
        let mut subscribe_updated = {
            let cb_ref = cb_ref.clone();
            move |cb: fs::RefreshFn| {
                *cb_ref.borrow_mut() = Some(cb);
            }
        };
        fs::make(entries, b"prod", getenv_of(None), &mut subscribe_updated)
    };
    {
        let entries_ref = entries_ref.clone();
        fs::on_changes(
            &svc,
            Rc::new(move |_keys: &[Vec<u8>]| {
                *entries_ref.borrow_mut() = Vec::new();
            }),
        );
    }
    {
        let starts = starts.clone();
        fs::start_session_search(
            &svc,
            Rc::new(move || starts.set(starts.get() + 1)),
        );
    }
    *entries_ref.borrow_mut() = vec![doc(vec![fb(b"sqlite_fts", true)])];
    fire(&cb_ref);
    pi("flg_search_race_starts", starts.get());
    pst("flg_search_race_current", &fs::current(&svc));
    // --- gated_tools_of_flags ---
    fn gated(label: &str, flags: &[(Vec<u8>, ss::FlagState)]) {
        let tools = fs::gated_tools_of_flags(flags);
        pl(&format!("{}.registered", label), &tools.registered);
        pl(&format!("{}.direct", label), &tools.direct);
    }
    fn on(key: &[u8]) -> (Vec<u8>, ss::FlagState) {
        (
            v(key),
            ss::FlagState {
                enabled: true,
                source: v(b"config"),
            },
        )
    }
    fn off(key: &[u8]) -> (Vec<u8>, ss::FlagState) {
        (
            v(key),
            ss::FlagState {
                enabled: false,
                source: v(b"config"),
            },
        )
    }
    gated("flg_gated_none", &[]);
    gated("flg_gated_artifacts", &[on(b"artifacts")]);
    gated("flg_gated_todo", &[on(b"todo")]);
    gated("flg_gated_full", &[on(b"full_codemode")]);
    gated(
        "flg_gated_all_three",
        &[on(b"artifacts"), on(b"todo"), on(b"full_codemode")],
    );
    gated("flg_gated_wait_only", &[on(b"codemode_wait")]);
    gated("flg_gated_dup_first_off", &[off(b"artifacts"), on(b"artifacts")]);
    gated("flg_gated_dup_first_on", &[on(b"artifacts"), off(b"artifacts")]);
    gated("flg_gated_unknown", &[on(b"unknown"), on(b"sqlite_fts")]);
    gated(
        "flg_gated_resolved_local",
        &ss::resolve_flags(&getenv_of(None), b"local", &[]),
    );
    gated(
        "flg_gated_resolved_prod",
        &ss::resolve_flags(&getenv_of(None), b"prod", &[]),
    );
    // --- gated_snapshot_changed: ten keys ---
    let snapshot_keys: &[&[u8]] = &[
        b"todo",
        b"artifacts",
        b"full_codemode",
        b"codemode_wait",
        b"env_secrets",
        b"sqlite_fts",
        b"machines",
        b"home_memory",
        b"project_overlay",
        b"opencode_api",
    ];
    for key in snapshot_keys {
        let name = String::from_utf8_lossy(key);
        pb(
            &format!("flg_snap_flip_{}", name),
            fs::gated_snapshot_changed(&[], &[on(key)]),
        );
        pb(
            &format!("flg_snap_flip_back_{}", name),
            fs::gated_snapshot_changed(&[on(key)], &[]),
        );
    }
    pb(
        "flg_snap_same",
        fs::gated_snapshot_changed(&[on(b"todo")], &[on(b"todo")]),
    );
    pb(
        "flg_snap_unrelated",
        fs::gated_snapshot_changed(&[], &[on(b"media_blob")]),
    );
    pb(
        "flg_snap_unrelated2",
        fs::gated_snapshot_changed(&[on(b"sidebar_multi_select")], &[]),
    );
    pb(
        "flg_snap_source_only",
        fs::gated_snapshot_changed(
            &[(
                v(b"todo"),
                ss::FlagState {
                    enabled: true,
                    source: v(b"env"),
                },
            )],
            &[(
                v(b"todo"),
                ss::FlagState {
                    enabled: true,
                    source: v(b"config"),
                },
            )],
        ),
    );
    pb(
        "flg_snap_dup_first_on",
        fs::gated_snapshot_changed(&[on(b"todo"), off(b"todo")], &[off(b"todo")]),
    );
    pb(
        "flg_snap_dup_first_off",
        fs::gated_snapshot_changed(&[off(b"todo"), on(b"todo")], &[]),
    );
    // --- registry rebuild counting ---
    let mut registry = fs::make_registry(Vec::new());
    pi("flg_reg_rebuilds_make", fs::registry_rebuilds(&registry));
    pl(
        "flg_reg_gated_make",
        &fs::registry_gated(&registry).registered,
    );
    pb(
        "flg_reg_refresh_same",
        fs::refresh_registry(&mut registry, Vec::new()),
    );
    pi("flg_reg_rebuilds_same", fs::registry_rebuilds(&registry));
    pb(
        "flg_reg_refresh_unrelated",
        fs::refresh_registry(&mut registry, vec![on(b"media_blob")]),
    );
    pi("flg_reg_rebuilds_unrelated", fs::registry_rebuilds(&registry));
    pb(
        "flg_reg_refresh_unrelated_back",
        fs::refresh_registry(&mut registry, Vec::new()),
    );
    pb(
        "flg_reg_refresh_todo",
        fs::refresh_registry(&mut registry, vec![on(b"todo")]),
    );
    pi("flg_reg_rebuilds_todo", fs::registry_rebuilds(&registry));
    pl(
        "flg_reg_gated_todo",
        &fs::registry_gated(&registry).registered,
    );
    pl("flg_reg_direct_todo", &fs::registry_gated(&registry).direct);
    pb(
        "flg_reg_refresh_todo_artifacts",
        fs::refresh_registry(&mut registry, vec![on(b"todo"), on(b"artifacts")]),
    );
    pi(
        "flg_reg_rebuilds_todo_artifacts",
        fs::registry_rebuilds(&registry),
    );
    pb(
        "flg_reg_refresh_identical",
        fs::refresh_registry(&mut registry, vec![on(b"todo"), on(b"artifacts")]),
    );
    pi("flg_reg_rebuilds_identical", fs::registry_rebuilds(&registry));
    pb(
        "flg_reg_refresh_artifacts_off",
        fs::refresh_registry(&mut registry, vec![on(b"todo")]),
    );
    pi("flg_reg_rebuilds_final", fs::registry_rebuilds(&registry));
    pl(
        "flg_reg_gated_final",
        &fs::registry_gated(&registry).registered,
    );
    // registry over a resolved local snapshot, then prod
    let local_flags = ss::resolve_flags(&getenv_of(None), b"local", &[]);
    let prod_flags = ss::resolve_flags(&getenv_of(None), b"prod", &[]);
    let mut registry = fs::make_registry(local_flags);
    pi("flg_reg_local_rebuilds_make", fs::registry_rebuilds(&registry));
    pl(
        "flg_reg_local_registered",
        &fs::registry_gated(&registry).registered,
    );
    pb(
        "flg_reg_local_to_prod",
        fs::refresh_registry(&mut registry, prod_flags.clone()),
    );
    pi("flg_reg_local_rebuilds_prod", fs::registry_rebuilds(&registry));
    pl(
        "flg_reg_prod_registered",
        &fs::registry_gated(&registry).registered,
    );
    pb(
        "flg_reg_prod_to_prod",
        fs::refresh_registry(&mut registry, prod_flags),
    );
}

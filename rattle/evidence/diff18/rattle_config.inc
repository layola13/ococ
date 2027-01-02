// config_observers: scenario fragment, assumes hex/p/po/pj
// and crate::config_observers / crate::json /
// crate::shell_select / crate::tool_output /
// crate::filename_util modules declared. Output lines
// prefixed cfg_, mirroring oracle_config.inc. The snapshot
// host double mirrors Snapshot.transform/reload (append
// editor, replay over a cell starting true, enabled =
// local && vcs_git && cell).
pub fn run_config() {
    use crate::config_observers as co;
    use crate::json::Json;
    use std::cell::{Cell, RefCell};
    use std::rc::Rc;

    fn pi(label: &str, n: i64) {
        println!("{} {}", label, n);
    }
    fn pb(label: &str, b: bool) {
        println!("{} {}", label, b);
    }
    fn poi(label: &str, value: Option<i64>) {
        match value {
            None => println!("{} None", label),
            Some(n) => pi(label, n),
        }
    }
    fn pob(label: &str, value: Option<bool>) {
        match value {
            None => println!("{} None", label),
            Some(b) => pb(label, b),
        }
    }
    fn pl(label: &str, xs: &[Vec<u8>]) {
        pi(&format!("{}.n", label), xs.len() as i64);
        for (i, s) in xs.iter().enumerate() {
            p(&format!("{}.{}", label, i), s);
        }
    }
    fn v(s: &[u8]) -> Vec<u8> {
        Vec::from(s)
    }
    fn note(log: &Rc<RefCell<Vec<Vec<u8>>>>, s: &[u8]) {
        log.borrow_mut().push(v(s));
    }
    fn js(s: &[u8]) -> Json {
        Json::String(v(s))
    }
    fn jn(s: &[u8]) -> Json {
        Json::Number(v(s))
    }
    fn ji(n: i64) -> Json {
        Json::Number(v(format!("{}", n).as_bytes()))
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
    fn ex(k: &[u8], value: Json) -> (Vec<u8>, Json) {
        (v(k), value)
    }
    fn mkcfg(
        shell: Option<&[u8]>,
        snapshots: Option<bool>,
        extra: Vec<(Vec<u8>, Json)>,
    ) -> co::Config {
        co::Config {
            shell: shell.map(v),
            snapshots,
            extra,
        }
    }
    fn doc(
        shell: Option<&[u8]>,
        snapshots: Option<bool>,
        extra: Vec<(Vec<u8>, Json)>,
    ) -> co::Entry {
        co::Entry::Document(mkcfg(shell, snapshots, extra))
    }
    fn integ(
        shell: Option<&[u8]>,
        snapshots: Option<bool>,
        extra: Vec<(Vec<u8>, Json)>,
    ) -> co::Entry {
        co::Entry::IntegrationDocument(mkcfg(shell, snapshots, extra))
    }
    fn dir(s: &[u8]) -> co::Entry {
        co::Entry::Directory(v(s))
    }
    fn loaded_of(entries: Vec<co::Entry>) -> co::Loaded {
        co::Loaded::new(entries)
    }
    fn describe(entries: &[co::Entry]) -> Vec<Vec<u8>> {
        let mut out: Vec<Vec<u8>> = Vec::new();
        for entry in entries {
            let tag = |kind: &[u8], c: &co::Config| {
                let mut s = v(kind);
                s.push(b':');
                match &c.shell {
                    Some(shell) => s.extend_from_slice(shell),
                    None => s.push(b'-'),
                }
                s.push(b':');
                for (i, (key, _)) in c.extra.iter().enumerate() {
                    if i > 0 {
                        s.push(b',');
                    }
                    s.extend_from_slice(key);
                }
                s
            };
            out.push(match entry {
                co::Entry::Document(c) => tag(b"D", c),
                co::Entry::IntegrationDocument(c) => tag(b"I", c),
                co::Entry::Directory(path) => {
                    let mut s = v(b"Dir:");
                    s.extend_from_slice(path);
                    s
                }
            });
        }
        out
    }
    fn latest_shell(entries: &[co::Entry]) -> Option<Vec<u8>> {
        co::latest(|c: &co::Config| c.shell.clone(), entries)
    }

    // --- ids, document/info_of/extra/latest ---
    p("cfg_id_shell", co::SHELL_ID);
    p("cfg_id_websearch", co::WEBSEARCH_ID);
    p("cfg_id_tool_output", co::TOOL_OUTPUT_ID);
    p("cfg_id_snapshot", co::SNAPSHOT_ID);
    p("cfg_id_image", co::IMAGE_ID);
    p("cfg_id_compaction", co::COMPACTION_ID);
    p("cfg_id_location_watcher", co::LOCATION_WATCHER_ID);
    p("cfg_id_worktree", co::WORKTREE_ID);
    let c1 = mkcfg(
        Some(b"sh1"),
        Some(true),
        vec![ex(b"k", ji(1)), ex(b"k", ji(2)), ex(b"n", Json::Null)],
    );
    match co::info_of(&co::document(c1.clone())) {
        Some(c) => po("cfg_info_document_shell", &c.shell),
        None => p("cfg_info_document_shell", b"none"),
    }
    pb("cfg_info_directory_none", co::info_of(&dir(b"/x")).is_none());
    match co::info_of(&integ(Some(b"ish"), None, vec![])) {
        Some(c) => po("cfg_info_integration_shell", &c.shell),
        None => p("cfg_info_integration_shell", b"none"),
    }
    match co::extra(b"k", &c1) {
        Some(j) => pj("cfg_extra_dup_first", &j),
        None => p("cfg_extra_dup_first", b"none"),
    }
    match co::extra(b"n", &c1) {
        Some(j) => pj("cfg_extra_null_present", &j),
        None => p("cfg_extra_null_present", b"none"),
    }
    pb("cfg_extra_absent", co::extra(b"zzz", &c1).is_none());
    po("cfg_latest_empty", &latest_shell(&[]));
    po(
        "cfg_latest_last_some",
        &latest_shell(&[
            doc(Some(b"a"), None, vec![]),
            doc(None, None, vec![]),
            doc(Some(b"b"), None, vec![]),
        ]),
    );
    po(
        "cfg_latest_none_tail",
        &latest_shell(&[
            doc(Some(b"a"), None, vec![]),
            doc(None, None, vec![]),
            dir(b"/d"),
        ]),
    );
    po(
        "cfg_latest_integration_counts",
        &latest_shell(&[
            doc(Some(b"a"), None, vec![]),
            integ(Some(b"i"), None, vec![]),
        ]),
    );
    po("cfg_latest_directory_only", &latest_shell(&[dir(b"/d")]));
    pob(
        "cfg_latest_snapshots",
        co::latest(
            |c: &co::Config| c.snapshots,
            &[
                doc(None, Some(true), vec![]),
                doc(None, None, vec![]),
                doc(None, Some(false), vec![]),
            ],
        ),
    );
    match co::latest(
        |c: &co::Config| co::extra(b"k", c),
        &[
            doc(None, None, vec![ex(b"k", ji(1))]),
            doc(None, None, vec![ex(b"other", ji(9))]),
            integ(None, None, vec![ex(b"k", Json::Null)]),
        ],
    ) {
        Some(j) => pj("cfg_latest_extra_null_wins", &j),
        None => p("cfg_latest_extra_null_wins", b"none"),
    }
    // --- layers ---
    fn layers_case(label: &str, entries: Vec<co::Entry>) {
        pl(label, &describe(&co::layers(&entries, b"media")));
    }
    layers_case("cfg_layers_empty", vec![]);
    layers_case(
        "cfg_layers_integ_then_doc",
        vec![
            integ(Some(b"i"), None, vec![ex(b"media", ji(1))]),
            doc(Some(b"d"), None, vec![ex(b"media", ji(2))]),
        ],
    );
    layers_case(
        "cfg_layers_doc_then_integ",
        vec![
            doc(Some(b"d"), None, vec![ex(b"media", ji(1))]),
            integ(Some(b"i"), None, vec![ex(b"media", ji(2))]),
        ],
    );
    layers_case(
        "cfg_layers_two_integ",
        vec![
            integ(Some(b"i1"), None, vec![ex(b"media", ji(1))]),
            integ(Some(b"i2"), None, vec![ex(b"media", ji(2))]),
        ],
    );
    layers_case(
        "cfg_layers_integ_nokey_doc_key",
        vec![
            integ(Some(b"i"), None, vec![]),
            doc(Some(b"d"), None, vec![ex(b"media", ji(2))]),
        ],
    );
    layers_case(
        "cfg_layers_no_key_at_all",
        vec![
            doc(Some(b"d"), None, vec![]),
            integ(Some(b"i"), None, vec![]),
        ],
    );
    layers_case(
        "cfg_layers_integ_key_doc_nokey",
        vec![
            integ(Some(b"i"), None, vec![ex(b"media", ji(1))]),
            doc(Some(b"d"), None, vec![]),
        ],
    );
    layers_case(
        "cfg_layers_dirs_around_integ",
        vec![
            dir(b"/a"),
            integ(Some(b"i"), None, vec![ex(b"media", ji(1))]),
            dir(b"/b"),
        ],
    );
    layers_case(
        "cfg_layers_integ_doc_integ_nokey",
        vec![
            integ(Some(b"i1"), None, vec![ex(b"media", ji(1))]),
            doc(Some(b"d"), None, vec![ex(b"media", ji(2))]),
            integ(Some(b"i2"), None, vec![]),
        ],
    );
    layers_case(
        "cfg_layers_null_value_counts",
        vec![
            integ(Some(b"i"), None, vec![ex(b"media", ji(1))]),
            doc(Some(b"d"), None, vec![ex(b"media", Json::Null)]),
        ],
    );
    pl(
        "cfg_layers_other_key",
        &describe(&co::layers(
            &[
                integ(Some(b"i"), None, vec![ex(b"media", ji(1))]),
                doc(Some(b"d"), None, vec![ex(b"compaction", ji(2))]),
            ],
            b"compaction",
        )),
    );
    // --- observe: initial/subscribe/re-read race, no select ---
    let log: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let calls = Rc::new(Cell::new(0i64));
    let current: Rc<RefCell<Vec<co::Entry>>> =
        Rc::new(RefCell::new(vec![doc(Some(b"third"), None, vec![])]));
    let entries_fn: co::EntriesFn = {
        let log = log.clone();
        let calls = calls.clone();
        let current = current.clone();
        Rc::new(move || {
            calls.set(calls.get() + 1);
            note(&log, format!("entries{}", calls.get()).as_bytes());
            match calls.get() {
                1 => vec![doc(Some(b"first"), None, vec![])],
                2 => vec![doc(Some(b"second"), None, vec![])],
                _ => current.borrow().clone(),
            }
        })
    };
    let refresh_ref: Rc<RefCell<Option<co::RefreshFn>>> =
        Rc::new(RefCell::new(None));
    let reloads = Rc::new(Cell::new(0i64));
    let loaded = {
        let log = log.clone();
        let refresh_ref = refresh_ref.clone();
        let mut subscribe = move |refresh: co::RefreshFn| {
            note(&log, b"subscribe");
            *refresh_ref.borrow_mut() = Some(refresh);
        };
        let reloads = reloads.clone();
        co::observe(
            entries_fn,
            &mut subscribe,
            Rc::new(move || reloads.set(reloads.get() + 1)),
        )
    };
    pl("cfg_observe_log", &log.borrow());
    pi("cfg_observe_calls", calls.get());
    po("cfg_observe_loaded_is_reread", &latest_shell(&loaded.entries()));
    pi("cfg_observe_reloads_initial", reloads.get());
    let refresh = refresh_ref.borrow().clone().unwrap();
    refresh();
    pi("cfg_observe_noselect_reload1", reloads.get());
    po("cfg_observe_noselect_loaded", &latest_shell(&loaded.entries()));
    refresh();
    pi("cfg_observe_noselect_reload_same", reloads.get());
    *current.borrow_mut() = vec![doc(Some(b"fourth"), None, vec![])];
    refresh();
    pi("cfg_observe_noselect_reload_changed", reloads.get());
    po("cfg_observe_noselect_loaded4", &latest_shell(&loaded.entries()));
    // observe with select: reload only on slice change
    let current2: Rc<RefCell<Vec<co::Entry>>> = Rc::new(RefCell::new(vec![
        doc(Some(b"a"), None, vec![ex(b"tag", ji(1))]),
    ]));
    let refresh2_ref: Rc<RefCell<Option<co::RefreshFn>>> =
        Rc::new(RefCell::new(None));
    let reloads2 = Rc::new(Cell::new(0i64));
    let loaded2 = {
        let current2 = current2.clone();
        let refresh2_ref = refresh2_ref.clone();
        let mut subscribe = move |refresh: co::RefreshFn| {
            *refresh2_ref.borrow_mut() = Some(refresh);
        };
        let reloads2 = reloads2.clone();
        co::observe_with_select(
            Rc::new(move || current2.borrow().clone()),
            &mut subscribe,
            Rc::new(move || reloads2.set(reloads2.get() + 1)),
            Rc::new(|entries: &[co::Entry]| latest_shell(entries)),
        )
    };
    pi("cfg_observe_select_initial_reloads", reloads2.get());
    let refresh2 = refresh2_ref.borrow().clone().unwrap();
    *current2.borrow_mut() =
        vec![doc(Some(b"a"), None, vec![ex(b"tag", ji(2))])];
    refresh2();
    pi("cfg_observe_select_same_slice", reloads2.get());
    match co::latest(|c: &co::Config| co::extra(b"tag", c), &loaded2.entries())
    {
        Some(j) => pj("cfg_observe_select_loaded_updated_anyway", &j),
        None => p("cfg_observe_select_loaded_updated_anyway", b"none"),
    }
    *current2.borrow_mut() =
        vec![doc(Some(b"b"), None, vec![ex(b"tag", ji(2))])];
    refresh2();
    pi("cfg_observe_select_changed", reloads2.get());
    refresh2();
    pi("cfg_observe_select_changed_again_same", reloads2.get());
    *current2.borrow_mut() = vec![doc(None, None, vec![])];
    refresh2();
    pi("cfg_observe_select_to_none", reloads2.get());
    // select structural equality: Number raw 1 vs 1.0 differ
    // (host encodes the JSON slice as to_string bytes)
    let current3: Rc<RefCell<Vec<co::Entry>>> = Rc::new(RefCell::new(vec![
        doc(None, None, vec![ex(b"x", jn(b"1"))]),
    ]));
    let refresh3_ref: Rc<RefCell<Option<co::RefreshFn>>> =
        Rc::new(RefCell::new(None));
    let reloads3 = Rc::new(Cell::new(0i64));
    let _loaded3 = {
        let current3 = current3.clone();
        let refresh3_ref = refresh3_ref.clone();
        let mut subscribe = move |refresh: co::RefreshFn| {
            *refresh3_ref.borrow_mut() = Some(refresh);
        };
        let reloads3 = reloads3.clone();
        co::observe_with_select(
            Rc::new(move || current3.borrow().clone()),
            &mut subscribe,
            Rc::new(move || reloads3.set(reloads3.get() + 1)),
            Rc::new(|entries: &[co::Entry]| {
                co::latest(|c: &co::Config| co::extra(b"x", c), entries)
                    .map(|j| crate::json::to_string(&j))
            }),
        )
    };
    let refresh3 = refresh3_ref.borrow().clone().unwrap();
    *current3.borrow_mut() = vec![doc(None, None, vec![ex(b"x", jn(b"1.0"))])];
    refresh3();
    pi("cfg_observe_select_number_raw", reloads3.get());
    *current3.borrow_mut() = vec![doc(None, None, vec![ex(b"x", jn(b"1.0"))])];
    refresh3();
    pi("cfg_observe_select_number_same", reloads3.get());
    // synchronous refresh during subscribe
    let seq: Rc<RefCell<Vec<Vec<co::Entry>>>> = Rc::new(RefCell::new(vec![
        vec![doc(Some(b"a"), None, vec![])],
        vec![doc(Some(b"b"), None, vec![])],
        vec![doc(Some(b"c"), None, vec![])],
    ]));
    let refresh4_ref: Rc<RefCell<Option<co::RefreshFn>>> =
        Rc::new(RefCell::new(None));
    let reloads4 = Rc::new(Cell::new(0i64));
    let loaded4 = {
        let refresh4_ref = refresh4_ref.clone();
        let mut subscribe = move |refresh: co::RefreshFn| {
            *refresh4_ref.borrow_mut() = Some(refresh.clone());
            refresh();
        };
        let reloads4 = reloads4.clone();
        co::observe_with_select(
            Rc::new(move || {
                let mut seq = seq.borrow_mut();
                if seq.is_empty() {
                    vec![doc(Some(b"c"), None, vec![])]
                } else {
                    seq.remove(0)
                }
            }),
            &mut subscribe,
            Rc::new(move || reloads4.set(reloads4.get() + 1)),
            Rc::new(|entries: &[co::Entry]| latest_shell(entries)),
        )
    };
    pi("cfg_observe_sync_refresh_reloads", reloads4.get());
    po(
        "cfg_observe_sync_refresh_loaded",
        &latest_shell(&loaded4.entries()),
    );
    let refresh4 = refresh4_ref.borrow().clone().unwrap();
    refresh4();
    pi("cfg_observe_sync_refresh_after", reloads4.get());
    // reload observes already-updated loaded
    let current5: Rc<RefCell<Vec<co::Entry>>> =
        Rc::new(RefCell::new(vec![doc(Some(b"one"), None, vec![])]));
    let refresh5_ref: Rc<RefCell<Option<co::RefreshFn>>> =
        Rc::new(RefCell::new(None));
    let loaded5_cell: Rc<RefCell<Option<co::Loaded>>> =
        Rc::new(RefCell::new(None));
    let seen_in_reload: Rc<RefCell<Vec<Vec<u8>>>> =
        Rc::new(RefCell::new(Vec::new()));
    let loaded5 = {
        let current5 = current5.clone();
        let refresh5_ref = refresh5_ref.clone();
        let mut subscribe = move |refresh: co::RefreshFn| {
            *refresh5_ref.borrow_mut() = Some(refresh);
        };
        let loaded5_cell = loaded5_cell.clone();
        let seen_in_reload = seen_in_reload.clone();
        co::observe(
            Rc::new(move || current5.borrow().clone()),
            &mut subscribe,
            Rc::new(move || {
                let cell = loaded5_cell.borrow();
                match &*cell {
                    Some(l) => {
                        let shell = match latest_shell(&l.entries()) {
                            Some(s) => s,
                            None => v(b"none"),
                        };
                        seen_in_reload.borrow_mut().push(shell);
                    }
                    None => {
                        seen_in_reload.borrow_mut().push(v(b"unbound"));
                    }
                }
            }),
        )
    };
    *loaded5_cell.borrow_mut() = Some(loaded5);
    *current5.borrow_mut() = vec![doc(Some(b"two"), None, vec![])];
    let refresh5 = refresh5_ref.borrow().clone().unwrap();
    refresh5();
    pl("cfg_observe_reload_sees_updated", &seen_in_reload.borrow());
    // --- is_directory_source ---
    fn ids_case(label: &str, entries: &[co::Entry], file: &[u8], names: &[Vec<u8>]) {
        pb(label, co::is_directory_source(entries, file, names));
    }
    let cfg_entries = vec![
        dir(b"/cfg"),
        doc(Some(b"d"), None, vec![]),
        dir(b"rel"),
        dir(b""),
    ];
    let names = vec![v(b"opencode"), v(b".opencode")];
    ids_case("cfg_ids_root_itself", &cfg_entries, b"/cfg/opencode", &names);
    ids_case("cfg_ids_child", &cfg_entries, b"/cfg/opencode/x.json", &names);
    ids_case("cfg_ids_deep_child", &cfg_entries, b"/cfg/.opencode/a/b", &names);
    ids_case("cfg_ids_prefix_trap", &cfg_entries, b"/cfg/opencode2", &names);
    ids_case(
        "cfg_ids_prefix_trap_child",
        &cfg_entries,
        b"/cfg/opencode2/x",
        &names,
    );
    ids_case("cfg_ids_parent", &cfg_entries, b"/cfg", &names);
    ids_case("cfg_ids_parent_slash", &cfg_entries, b"/cfg/", &names);
    ids_case("cfg_ids_double_slash", &cfg_entries, b"/cfg//opencode", &names);
    ids_case("cfg_ids_relative_dir", &cfg_entries, b"rel/opencode/a", &names);
    ids_case("cfg_ids_empty_dir", &cfg_entries, b"opencode", &names);
    ids_case("cfg_ids_empty_dir_child", &cfg_entries, b"opencode/x", &names);
    ids_case("cfg_ids_empty_dir_trap", &cfg_entries, b"opencode2", &names);
    ids_case(
        "cfg_ids_no_directory",
        &[doc(None, None, vec![])],
        b"/cfg/opencode",
        &names,
    );
    ids_case("cfg_ids_no_names", &cfg_entries, b"/cfg/opencode", &[]);
    ids_case("cfg_ids_empty_name_root", &[dir(b"/cfg")], b"/cfg/", &[v(b"")]);
    ids_case("cfg_ids_empty_name_child", &[dir(b"/cfg")], b"/cfg/x", &[v(b"")]);
    ids_case(
        "cfg_ids_empty_name_double",
        &[dir(b"/cfg")],
        b"/cfg//x",
        &[v(b"")],
    );
    ids_case(
        "cfg_ids_trailing_slash_dir",
        &[dir(b"/cfg/")],
        b"/cfg/opencode/x",
        &names,
    );
    ids_case(
        "cfg_ids_name_with_slash",
        &[dir(b"/cfg")],
        b"/cfg/a/b/c",
        &[v(b"a/b")],
    );
    ids_case(
        "cfg_ids_name_absolute",
        &[dir(b"/cfg")],
        b"/cfg//abs",
        &[v(b"/abs")],
    );
    ids_case(
        "cfg_ids_name_absolute_miss",
        &[dir(b"/cfg")],
        b"/cfg/abs",
        &[v(b"/abs")],
    );
    ids_case("cfg_ids_root_slash_dir", &[dir(b"/")], b"/opencode/x", &names);
    ids_case(
        "cfg_ids_case_sensitive",
        &cfg_entries,
        b"/cfg/OpenCode/x",
        &names,
    );
    ids_case(
        "cfg_ids_dotdot",
        &cfg_entries,
        b"/cfg/opencode/../secret",
        &names,
    );
    // --- observe_sources + flush ---
    let slog: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let src_entries: Rc<RefCell<Vec<co::Entry>>> =
        Rc::new(RefCell::new(vec![dir(b"/cfg")]));
    let src_entries_calls = Rc::new(Cell::new(0i64));
    let load_calls = Rc::new(Cell::new(0i64));
    let src_reloads = Rc::new(Cell::new(0i64));
    let change_cb: Rc<RefCell<Option<Rc<dyn Fn(&[u8]) + Drop + 'static>>>> =
        Rc::new(RefCell::new(None));
    let updated_cb: Rc<RefCell<Option<co::RefreshFn>>> =
        Rc::new(RefCell::new(None));
    let reenter = Rc::new(Cell::new(false));
    let sources = {
        let entries: co::EntriesFn = {
            let src_entries = src_entries.clone();
            let src_entries_calls = src_entries_calls.clone();
            Rc::new(move || {
                src_entries_calls.set(src_entries_calls.get() + 1);
                src_entries.borrow().clone()
            })
        };
        let load = {
            let slog = slog.clone();
            let load_calls = load_calls.clone();
            Rc::new(move || {
                load_calls.set(load_calls.get() + 1);
                note(&slog, format!("load{}", load_calls.get()).as_bytes());
                vec![v(format!("doc{}", load_calls.get()).as_bytes())]
            })
        };
        let reload = {
            let slog = slog.clone();
            let src_reloads = src_reloads.clone();
            let reenter = reenter.clone();
            let updated_cb = updated_cb.clone();
            Rc::new(move || {
                src_reloads.set(src_reloads.get() + 1);
                note(&slog, format!("reload{}", src_reloads.get()).as_bytes());
                if reenter.get() {
                    reenter.set(false);
                    let cb = updated_cb.borrow().clone().unwrap();
                    cb();
                }
            })
        };
        let mut subscribe_updated = {
            let slog = slog.clone();
            let updated_cb = updated_cb.clone();
            move |cb: co::RefreshFn| {
                note(&slog, b"sub_updated");
                *updated_cb.borrow_mut() = Some(cb);
            }
        };
        let mut subscribe_changes = {
            let slog = slog.clone();
            let change_cb = change_cb.clone();
            move |cb: Rc<dyn Fn(&[u8]) + Drop + 'static>| {
                note(&slog, b"sub_changes");
                *change_cb.borrow_mut() = Some(cb);
            }
        };
        co::observe_sources(
            entries,
            vec![v(b"opencode"), v(b".opencode")],
            load,
            reload,
            &mut subscribe_updated,
            &mut subscribe_changes,
        )
    };
    pl("cfg_sources_log_initial", &slog.borrow());
    pl(
        "cfg_sources_loaded_initial",
        &sources.loaded_documents.borrow(),
    );
    pb("cfg_sources_pending_initial", sources.pending());
    pi("cfg_sources_entries_calls_initial", src_entries_calls.get());
    co::flush_sources(&sources);
    pi("cfg_sources_flush_no_pending_loads", load_calls.get());
    let change = change_cb.borrow().clone().unwrap();
    let updated = updated_cb.borrow().clone().unwrap();
    change(b"/elsewhere/opencode/x");
    pb("cfg_sources_pending_nonmatch", sources.pending());
    co::flush_sources(&sources);
    pi("cfg_sources_flush_nonmatch_loads", load_calls.get());
    change(b"/cfg/opencode/a.json");
    change(b"/cfg/.opencode/b");
    updated();
    pb("cfg_sources_pending_match", sources.pending());
    pi("cfg_sources_entries_calls_events", src_entries_calls.get());
    co::flush_sources(&sources);
    pi("cfg_sources_flush_merged_loads", load_calls.get());
    pi("cfg_sources_flush_merged_reloads", src_reloads.get());
    pl(
        "cfg_sources_loaded_after_flush",
        &sources.loaded_documents.borrow(),
    );
    pb("cfg_sources_pending_after_flush", sources.pending());
    co::flush_sources(&sources);
    pi("cfg_sources_flush_again_loads", load_calls.get());
    updated();
    pb("cfg_sources_pending_updated_only", sources.pending());
    co::flush_sources(&sources);
    pi("cfg_sources_updated_only_reloads", src_reloads.get());
    *src_entries.borrow_mut() = vec![dir(b"/other")];
    change(b"/cfg/opencode/a");
    pb("cfg_sources_entries_reread_old", sources.pending());
    change(b"/other/opencode/a");
    pb("cfg_sources_entries_reread_new", sources.pending());
    co::flush_sources(&sources);
    pi("cfg_sources_reread_reloads", src_reloads.get());
    reenter.set(true);
    updated();
    co::flush_sources(&sources);
    pb("cfg_sources_reentrant_pending", sources.pending());
    pi("cfg_sources_reentrant_reloads1", src_reloads.get());
    co::flush_sources(&sources);
    pi("cfg_sources_reentrant_reloads2", src_reloads.get());
    pl("cfg_sources_log_final", &slog.borrow());
    // synchronous notify during subscribe
    let slog2: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let load2 = Rc::new(Cell::new(0i64));
    let reload2 = Rc::new(Cell::new(0i64));
    let sources2 = {
        let load = {
            let slog2 = slog2.clone();
            let load2 = load2.clone();
            Rc::new(move || {
                load2.set(load2.get() + 1);
                note(&slog2, format!("load{}", load2.get()).as_bytes());
                vec![v(format!("d{}", load2.get()).as_bytes())]
            })
        };
        let reload2 = reload2.clone();
        let mut subscribe_updated = {
            let slog2 = slog2.clone();
            move |cb: co::RefreshFn| {
                note(&slog2, b"sub_updated");
                cb();
            }
        };
        let mut subscribe_changes = {
            let slog2 = slog2.clone();
            move |cb: Rc<dyn Fn(&[u8]) + Drop + 'static>| {
                note(&slog2, b"sub_changes");
                cb(b"/cfg/opencode/x");
            }
        };
        co::observe_sources(
            Rc::new(|| vec![dir(b"/cfg")]),
            vec![v(b"opencode")],
            load,
            Rc::new(move || reload2.set(reload2.get() + 1)),
            &mut subscribe_updated,
            &mut subscribe_changes,
        )
    };
    pl("cfg_sources_sync_log", &slog2.borrow());
    pb("cfg_sources_sync_pending", sources2.pending());
    pl("cfg_sources_sync_loaded", &sources2.loaded_documents.borrow());
    co::flush_sources(&sources2);
    pi("cfg_sources_sync_flush_loads", load2.get());
    pi("cfg_sources_sync_flush_reloads", reload2.get());
    // --- apply_shell ---
    let upd = Rc::new(Cell::new(0i64));
    let mut svc = {
        let upd = upd.clone();
        crate::shell_select::create(
            None,
            None,
            Box::new(move || upd.set(upd.get() + 1)),
        )
    };
    let shell_loaded = loaded_of(vec![
        doc(Some(b"/bin/old"), None, vec![]),
        dir(b"/d"),
        doc(None, None, vec![]),
        integ(Some(b"/bin/integ"), None, vec![]),
    ]);
    co::apply_shell(&mut svc, &shell_loaded);
    po("cfg_shell_latest", &svc.shell);
    pi("cfg_shell_upd1", upd.get());
    shell_loaded.set_entries(vec![doc(Some(b"/bin/b"), None, vec![])]);
    crate::shell_select::reload(&mut svc);
    po("cfg_shell_replay_new", &svc.shell);
    pi("cfg_shell_upd2", upd.get());
    shell_loaded.set_entries(vec![doc(None, None, vec![])]);
    crate::shell_select::reload(&mut svc);
    po("cfg_shell_none_clears", &svc.shell);
    pi("cfg_shell_upd3", upd.get());
    crate::shell_select::reload(&mut svc);
    pi("cfg_shell_upd_no_change", upd.get());
    crate::shell_select::transform(
        &mut svc,
        Box::new(|cell: &mut Option<Vec<u8>>| {
            *cell = Some(v(b"/bin/manual"));
        }),
    );
    po("cfg_shell_manual_after", &svc.shell);
    shell_loaded.set_entries(vec![doc(Some(b"/bin/c"), None, vec![])]);
    crate::shell_select::reload(&mut svc);
    po("cfg_shell_manual_still_last", &svc.shell);
    let mut svc2 = crate::shell_select::create(None, None, Box::new(|| {}));
    crate::shell_select::transform(
        &mut svc2,
        Box::new(|cell: &mut Option<Vec<u8>>| {
            *cell = Some(v(b"/bin/manual"));
        }),
    );
    let shell_loaded2 = loaded_of(vec![doc(Some(b"/bin/cfg"), None, vec![])]);
    co::apply_shell(&mut svc2, &shell_loaded2);
    po("cfg_shell_apply_after_manual", &svc2.shell);
    shell_loaded2.set_entries(vec![doc(None, None, vec![])]);
    crate::shell_select::reload(&mut svc2);
    po("cfg_shell_manual_survives_none", &svc2.shell);
    co::apply_shell(&mut svc2, &shell_loaded2);
    po("cfg_shell_apply_twice_none", &svc2.shell);
    // --- apply_tool_output ---
    fn tool_case(label: &str, entries: Vec<co::Entry>) {
        let mut output = crate::tool_output::create(b"/data");
        co::apply_tool_output(&mut output, &loaded_of(entries));
        pi(&format!("{}.lines", label), output.limits.max_lines);
        pi(&format!("{}.bytes", label), output.limits.max_bytes);
    }
    fn tool_extra(value: Json) -> Vec<(Vec<u8>, Json)> {
        vec![ex(b"tool_output", value)]
    }
    tool_case("cfg_tool_none", vec![doc(None, None, vec![])]);
    tool_case(
        "cfg_tool_lines_only",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![(b"max_lines" as &[u8], ji(10))])),
        )],
    );
    tool_case(
        "cfg_tool_both",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![
                (b"max_lines" as &[u8], ji(10)),
                (b"max_bytes" as &[u8], ji(20)),
            ])),
        )],
    );
    tool_case(
        "cfg_tool_string_type",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![
                (b"max_lines" as &[u8], js(b"10")),
                (b"max_bytes" as &[u8], ji(20)),
            ])),
        )],
    );
    tool_case(
        "cfg_tool_float_frac",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![(b"max_lines" as &[u8], jn(b"1.5"))])),
        )],
    );
    tool_case(
        "cfg_tool_float_int",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![(b"max_lines" as &[u8], jn(b"2.0"))])),
        )],
    );
    tool_case(
        "cfg_tool_bool_null",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![
                (b"max_lines" as &[u8], jb(true)),
                (b"max_bytes" as &[u8], Json::Null),
            ])),
        )],
    );
    tool_case(
        "cfg_tool_negative_zero",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![
                (b"max_lines" as &[u8], ji(-5)),
                (b"max_bytes" as &[u8], ji(0)),
            ])),
        )],
    );
    tool_case(
        "cfg_tool_huge",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![(
                b"max_lines" as &[u8],
                jn(b"100000000000000000000"),
            )])),
        )],
    );
    tool_case(
        "cfg_tool_nonobject_string",
        vec![doc(None, None, tool_extra(js(b"x")))],
    );
    tool_case(
        "cfg_tool_nonobject_array",
        vec![doc(None, None, tool_extra(jarr(vec![ji(1)])))],
    );
    tool_case(
        "cfg_tool_latest_whole_object",
        vec![
            doc(
                None,
                None,
                tool_extra(jobj(vec![
                    (b"max_lines" as &[u8], ji(5)),
                    (b"max_bytes" as &[u8], ji(6)),
                ])),
            ),
            doc(
                None,
                None,
                tool_extra(jobj(vec![(b"max_lines" as &[u8], ji(7))])),
            ),
        ],
    );
    tool_case(
        "cfg_tool_dup_extra_first",
        vec![doc(
            None,
            None,
            vec![
                ex(
                    b"tool_output",
                    jobj(vec![(b"max_lines" as &[u8], ji(5))]),
                ),
                ex(
                    b"tool_output",
                    jobj(vec![(b"max_lines" as &[u8], ji(9))]),
                ),
            ],
        )],
    );
    tool_case(
        "cfg_tool_dup_field_first",
        vec![doc(
            None,
            None,
            tool_extra(jobj(vec![
                (b"max_lines" as &[u8], ji(5)),
                (b"max_lines" as &[u8], ji(9)),
            ])),
        )],
    );
    tool_case(
        "cfg_tool_integration_latest",
        vec![
            doc(
                None,
                None,
                tool_extra(jobj(vec![(b"max_lines" as &[u8], ji(5))])),
            ),
            integ(
                None,
                None,
                tool_extra(jobj(vec![(b"max_lines" as &[u8], ji(8))])),
            ),
        ],
    );
    let mut output2 = crate::tool_output::create(b"/data");
    let tool_loaded = loaded_of(vec![doc(
        None,
        None,
        tool_extra(jobj(vec![(b"max_lines" as &[u8], ji(10))])),
    )]);
    crate::tool_output::transform(
        &mut output2,
        Box::new(|limits: &mut crate::tool_output::Limits| {
            crate::tool_output::configure(limits, None, Some(111));
        }),
    );
    co::apply_tool_output(&mut output2, &tool_loaded);
    pi("cfg_tool_manual_before.lines", output2.limits.max_lines);
    pi("cfg_tool_manual_before.bytes", output2.limits.max_bytes);
    tool_loaded.set_entries(vec![doc(
        None,
        None,
        tool_extra(jobj(vec![(b"max_bytes" as &[u8], ji(22))])),
    )]);
    crate::tool_output::reload(&mut output2);
    pi("cfg_tool_replay.lines", output2.limits.max_lines);
    pi("cfg_tool_replay.bytes", output2.limits.max_bytes);
    let mut output3 = crate::tool_output::create(b"/data");
    co::apply_tool_output(
        &mut output3,
        &loaded_of(vec![doc(
            None,
            None,
            tool_extra(jobj(vec![
                (b"max_lines" as &[u8], ji(10)),
                (b"max_bytes" as &[u8], ji(20)),
            ])),
        )]),
    );
    crate::tool_output::transform(
        &mut output3,
        Box::new(|limits: &mut crate::tool_output::Limits| {
            crate::tool_output::configure(limits, None, Some(111));
        }),
    );
    pi("cfg_tool_manual_after.lines", output3.limits.max_lines);
    pi("cfg_tool_manual_after.bytes", output3.limits.max_bytes);
    // --- apply_snapshot (host double) ---
    type SnapEditor = Box<dyn Fn(&mut bool) + Drop + 'static>;
    fn make_snap() -> (
        co::SnapshotHost,
        Rc<Cell<bool>>,
        Rc<dyn Fn() + Drop + 'static>,
    ) {
        let enabled = Rc::new(Cell::new(true));
        let transforms: Rc<RefCell<Vec<SnapEditor>>> =
            Rc::new(RefCell::new(Vec::new()));
        let replay = {
            let enabled = enabled.clone();
            let transforms = transforms.clone();
            Rc::new(move || {
                let mut cell = true;
                for editor in transforms.borrow().iter() {
                    editor(&mut cell);
                }
                enabled.set(cell);
            })
        };
        let host = {
            let transforms = transforms.clone();
            let replay = replay.clone();
            co::SnapshotHost {
                transform: Box::new(move |editor: SnapEditor| {
                    transforms.borrow_mut().push(editor);
                    replay();
                }),
            }
        };
        (host, enabled, replay)
    }
    fn snap_case(label: &str, local: bool, vcs: bool, entries: Vec<co::Entry>) {
        let (mut host, enabled, _replay) = make_snap();
        co::apply_snapshot(&mut host, &loaded_of(entries));
        pb(label, local && vcs && enabled.get());
    }
    snap_case(
        "cfg_snap_false",
        true,
        true,
        vec![doc(None, Some(false), vec![])],
    );
    snap_case(
        "cfg_snap_true",
        true,
        true,
        vec![doc(None, Some(true), vec![])],
    );
    snap_case("cfg_snap_none", true, true, vec![doc(None, None, vec![])]);
    snap_case(
        "cfg_snap_latest",
        true,
        true,
        vec![
            doc(None, Some(true), vec![]),
            doc(None, None, vec![]),
            integ(None, Some(false), vec![]),
        ],
    );
    snap_case(
        "cfg_snap_local_false",
        false,
        true,
        vec![doc(None, Some(true), vec![])],
    );
    snap_case(
        "cfg_snap_vcs_false",
        true,
        false,
        vec![doc(None, Some(true), vec![])],
    );
    let (mut snap2, snap2_enabled, snap2_replay) = make_snap();
    let snap_loaded = loaded_of(vec![doc(None, Some(false), vec![])]);
    co::apply_snapshot(&mut snap2, &snap_loaded);
    pb("cfg_snap_replay_false", snap2_enabled.get());
    snap_loaded.set_entries(vec![doc(None, None, vec![])]);
    snap2_replay();
    pb("cfg_snap_replay_none_back_true", snap2_enabled.get());
    snap_loaded.set_entries(vec![doc(None, Some(false), vec![])]);
    snap2_replay();
    pb("cfg_snap_replay_false_again", snap2_enabled.get());
    (snap2.transform)(Box::new(|cell: &mut bool| *cell = true));
    pb("cfg_snap_manual_after", snap2_enabled.get());
    let (mut snap3, snap3_enabled, _snap3_replay) = make_snap();
    (snap3.transform)(Box::new(|cell: &mut bool| *cell = false));
    co::apply_snapshot(&mut snap3, &loaded_of(vec![doc(None, None, vec![])]));
    pb("cfg_snap_manual_before_none", snap3_enabled.get());
    // --- websearch state ---
    fn show_sel(label: &str, selection: &Option<co::Selection>) {
        match selection {
            None => p(label, b"none"),
            Some(co::Selection::Disabled) => p(label, b"disabled"),
            Some(co::Selection::Random) => p(label, b"random"),
            Some(co::Selection::Provider(id)) => {
                let mut s = v(b"provider:");
                s.extend_from_slice(id);
                p(label, &s);
            }
        }
    }
    fn pair_text(pair: &(Vec<u8>, Vec<u8>)) -> Vec<u8> {
        let mut s = pair.0.clone();
        s.push(b'=');
        s.extend_from_slice(&pair.1);
        s
    }
    fn show_default(label: &str, ws: &co::Websearch) {
        match co::websearch_default(ws) {
            Ok(None) => p(label, b"ok-none"),
            Ok(Some(pair)) => {
                let mut s = v(b"ok:");
                s.extend_from_slice(&pair_text(&pair));
                p(label, &s);
            }
            Err(e) => {
                let mut s = v(b"err:");
                s.extend_from_slice(&e);
                p(label, &s);
            }
        }
    }
    fn show_ws(label: &str, ws: &co::Websearch) {
        show_sel(
            &format!("{}.selection", label),
            &co::websearch_selection(ws),
        );
        show_default(&format!("{}.default", label), ws);
        pb(
            &format!("{}.available", label),
            co::websearch_available(ws),
        );
        let providers: Vec<Vec<u8>> = co::websearch_providers(ws)
            .iter()
            .map(|pair| pair_text(pair))
            .collect();
        pl(&format!("{}.providers", label), &providers);
    }
    let mut ws0 = co::websearch_create(None);
    show_ws("cfg_ws_empty", &ws0);
    co::websearch_add(&mut ws0, b"exa", b"Exa");
    co::websearch_add(&mut ws0, b"brave", b"Brave");
    co::websearch_add(&mut ws0, b"exa", b"Exa Duplicate");
    show_ws("cfg_ws_added", &ws0);
    let insertion: Vec<Vec<u8>> =
        ws0.providers.iter().map(|pair| pair_text(pair)).collect();
    pl("cfg_ws_insertion_order", &insertion);
    let mut ws_sort = co::websearch_create(None);
    co::websearch_add(&mut ws_sort, b"b", b"Same");
    co::websearch_add(&mut ws_sort, b"a", b"Same");
    co::websearch_add(&mut ws_sort, b"c", b"apple");
    co::websearch_add(&mut ws_sort, b"d", b"Banana");
    co::websearch_add(&mut ws_sort, b"e", b"");
    let sorted: Vec<Vec<u8>> = co::websearch_providers(&ws_sort)
        .iter()
        .map(|pair| pair_text(pair))
        .collect();
    pl("cfg_ws_sort_stable_case", &sorted);
    // stored fallback variants
    let stored_calls = Rc::new(Cell::new(0i64));
    let stored_value: Rc<RefCell<Option<co::Selection>>> =
        Rc::new(RefCell::new(None));
    let mut ws_stored = {
        let stored_calls = stored_calls.clone();
        let stored_value = stored_value.clone();
        co::websearch_create(Some(Rc::new(move || {
            stored_calls.set(stored_calls.get() + 1);
            stored_value.borrow().clone()
        })))
    };
    co::websearch_add(&mut ws_stored, b"exa", b"Exa");
    co::websearch_add(&mut ws_stored, b"brave", b"Brave");
    show_ws("cfg_ws_stored_none", &ws_stored);
    pi("cfg_ws_stored_calls_none", stored_calls.get());
    *stored_value.borrow_mut() = Some(co::Selection::Provider(v(b"brave")));
    show_ws("cfg_ws_stored_provider", &ws_stored);
    *stored_value.borrow_mut() = Some(co::Selection::Provider(v(b"ghost")));
    show_ws("cfg_ws_stored_ghost", &ws_stored);
    *stored_value.borrow_mut() = Some(co::Selection::Disabled);
    show_ws("cfg_ws_stored_disabled", &ws_stored);
    *stored_value.borrow_mut() = Some(co::Selection::Random);
    show_ws("cfg_ws_stored_random", &ws_stored);
    pi("cfg_ws_stored_calls_total", stored_calls.get());
    // transform-set selection vs stored
    let mut ws_sel = co::websearch_create(Some(Rc::new(|| {
        Some(co::Selection::Provider(v(b"exa")))
    })));
    co::websearch_add(&mut ws_sel, b"exa", b"Exa");
    co::websearch_add(&mut ws_sel, b"brave", b"Brave");
    co::websearch_transform(
        &mut ws_sel,
        Rc::new(|editor: &mut co::Websearch| {
            editor.selection = Some(co::Selection::Provider(v(b"brave")));
        }),
    );
    show_ws("cfg_ws_transform_provider", &ws_sel);
    let mut ws_ghost = co::websearch_create(Some(Rc::new(|| {
        Some(co::Selection::Provider(v(b"exa")))
    })));
    co::websearch_add(&mut ws_ghost, b"exa", b"Exa");
    co::websearch_transform(
        &mut ws_ghost,
        Rc::new(|editor: &mut co::Websearch| {
            editor.selection = Some(co::Selection::Provider(v(b"ghost")));
        }),
    );
    show_ws("cfg_ws_transform_ghost_falls_back", &ws_ghost);
    co::websearch_add(&mut ws_ghost, b"ghost", b"Ghost");
    show_sel(
        "cfg_ws_ghost_added_later",
        &co::websearch_selection(&ws_ghost),
    );
    let mut ws_dis =
        co::websearch_create(Some(Rc::new(|| Some(co::Selection::Random))));
    co::websearch_add(&mut ws_dis, b"exa", b"Exa");
    co::websearch_transform(
        &mut ws_dis,
        Rc::new(|editor: &mut co::Websearch| {
            editor.selection = Some(co::Selection::Disabled);
        }),
    );
    show_ws("cfg_ws_transform_disabled", &ws_dis);
    let mut ws_rand = co::websearch_create(None);
    co::websearch_transform(
        &mut ws_rand,
        Rc::new(|editor: &mut co::Websearch| {
            editor.selection = Some(co::Selection::Random);
        }),
    );
    show_ws("cfg_ws_random_no_providers", &ws_rand);
    co::websearch_add(&mut ws_rand, b"zeta", b"Zeta");
    co::websearch_add(&mut ws_rand, b"alpha", b"Alpha");
    show_ws("cfg_ws_random_first_insertion", &ws_rand);
    // reload: selection reset, transforms replay in order,
    // providers restored
    let order: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let mut ws_reload = co::websearch_create(None);
    co::websearch_add(&mut ws_reload, b"exa", b"Exa");
    {
        let order = order.clone();
        co::websearch_transform(
            &mut ws_reload,
            Rc::new(move |editor: &mut co::Websearch| {
                note(&order, b"first");
                co::websearch_add(editor, b"new", b"New");
                editor.selection = Some(co::Selection::Provider(v(b"new")));
            }),
        );
    }
    {
        let order = order.clone();
        co::websearch_transform(
            &mut ws_reload,
            Rc::new(move |editor: &mut co::Websearch| {
                let mut s = v(b"second:");
                for (i, (id, _)) in editor.providers.iter().enumerate() {
                    if i > 0 {
                        s.push(b',');
                    }
                    s.extend_from_slice(id);
                }
                order.borrow_mut().push(s);
            }),
        );
    }
    pl("cfg_ws_reload_order", &order.borrow());
    let restored: Vec<Vec<u8>> = ws_reload
        .providers
        .iter()
        .map(|(id, _)| id.clone())
        .collect();
    pl("cfg_ws_reload_providers_restored", &restored);
    show_sel(
        "cfg_ws_reload_selection_ghost",
        &co::websearch_selection(&ws_reload),
    );
    co::websearch_reload(&mut ws_reload);
    pl("cfg_ws_reload_order_again", &order.borrow());
    // transform appending during reload (nested transform)
    let nlog: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let appended = Rc::new(Cell::new(false));
    let mut ws_nested = co::websearch_create(None);
    co::websearch_add(&mut ws_nested, b"exa", b"Exa");
    {
        let nlog = nlog.clone();
        co::websearch_transform(
            &mut ws_nested,
            Rc::new(move |editor: &mut co::Websearch| {
                note(&nlog, b"e1");
                if !appended.get() {
                    appended.set(true);
                    let nlog_inner = nlog.clone();
                    co::websearch_transform(
                        editor,
                        Rc::new(move |editor2: &mut co::Websearch| {
                            note(&nlog_inner, b"e2");
                            editor2.selection = Some(co::Selection::Random);
                        }),
                    );
                }
            }),
        );
    }
    pl("cfg_ws_nested_log", &nlog.borrow());
    show_sel(
        "cfg_ws_nested_selection",
        &co::websearch_selection(&ws_nested),
    );
    co::websearch_reload(&mut ws_nested);
    pl("cfg_ws_nested_log_reload", &nlog.borrow());
    // apply_websearch
    fn ws_case(
        label: &str,
        stored: Option<Rc<dyn Fn() -> Option<co::Selection> + Drop + 'static>>,
        entries: Vec<co::Entry>,
    ) {
        let mut ws = co::websearch_create(stored);
        co::websearch_add(&mut ws, b"exa", b"Exa");
        co::websearch_add(&mut ws, b"brave", b"Brave");
        co::apply_websearch(&mut ws, &loaded_of(entries));
        show_ws(label, &ws);
    }
    fn ws_extra(value: Json) -> Vec<(Vec<u8>, Json)> {
        vec![ex(b"websearch", value)]
    }
    ws_case("cfg_ws_apply_absent", None, vec![doc(None, None, vec![])]);
    ws_case(
        "cfg_ws_apply_false",
        None,
        vec![doc(None, None, ws_extra(jb(false)))],
    );
    ws_case(
        "cfg_ws_apply_true",
        None,
        vec![doc(None, None, ws_extra(jb(true)))],
    );
    ws_case(
        "cfg_ws_apply_random",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], js(b"random"))])),
        )],
    );
    ws_case(
        "cfg_ws_apply_provider",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
        )],
    );
    ws_case(
        "cfg_ws_apply_provider_case",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], js(b"Random"))])),
        )],
    );
    ws_case(
        "cfg_ws_apply_provider_ghost",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], js(b"ghost"))])),
        )],
    );
    ws_case(
        "cfg_ws_apply_provider_type",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], ji(123))])),
        )],
    );
    ws_case(
        "cfg_ws_apply_empty_obj",
        None,
        vec![doc(None, None, ws_extra(jobj(vec![])))],
    );
    ws_case(
        "cfg_ws_apply_string",
        None,
        vec![doc(None, None, ws_extra(js(b"random")))],
    );
    ws_case(
        "cfg_ws_apply_null",
        None,
        vec![doc(None, None, ws_extra(Json::Null))],
    );
    ws_case(
        "cfg_ws_apply_provider_empty",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], js(b""))])),
        )],
    );
    ws_case(
        "cfg_ws_apply_dup_provider_first",
        None,
        vec![doc(
            None,
            None,
            ws_extra(jobj(vec![
                (b"provider" as &[u8], js(b"exa")),
                (b"provider" as &[u8], js(b"random")),
            ])),
        )],
    );
    ws_case(
        "cfg_ws_apply_latest_wins",
        None,
        vec![
            doc(None, None, ws_extra(jb(false))),
            doc(
                None,
                None,
                ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
            ),
        ],
    );
    ws_case(
        "cfg_ws_apply_latest_absent_key",
        None,
        vec![
            doc(
                None,
                None,
                ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
            ),
            doc(None, None, vec![]),
        ],
    );
    ws_case(
        "cfg_ws_apply_latest_empty_obj_stored",
        Some(Rc::new(|| {
            Some(co::Selection::Provider(v(b"brave")))
        })),
        vec![
            doc(
                None,
                None,
                ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
            ),
            doc(None, None, ws_extra(jobj(vec![]))),
        ],
    );
    ws_case(
        "cfg_ws_apply_integration_latest",
        None,
        vec![
            doc(
                None,
                None,
                ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
            ),
            integ(None, None, ws_extra(jb(false))),
        ],
    );
    // apply replay on reload + manual transform ordering
    let mut ws_replay = co::websearch_create(None);
    co::websearch_add(&mut ws_replay, b"exa", b"Exa");
    let ws_loaded = loaded_of(vec![doc(
        None,
        None,
        ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
    )]);
    co::apply_websearch(&mut ws_replay, &ws_loaded);
    show_sel(
        "cfg_ws_replay_before",
        &co::websearch_selection(&ws_replay),
    );
    ws_loaded.set_entries(vec![doc(None, None, ws_extra(jb(false)))]);
    show_sel(
        "cfg_ws_replay_stale_until_reload",
        &co::websearch_selection(&ws_replay),
    );
    co::websearch_reload(&mut ws_replay);
    show_sel(
        "cfg_ws_replay_after",
        &co::websearch_selection(&ws_replay),
    );
    let mut ws_manual = co::websearch_create(None);
    co::websearch_add(&mut ws_manual, b"exa", b"Exa");
    co::websearch_transform(
        &mut ws_manual,
        Rc::new(|editor: &mut co::Websearch| {
            editor.selection = Some(co::Selection::Random);
        }),
    );
    co::apply_websearch(
        &mut ws_manual,
        &loaded_of(vec![doc(None, None, ws_extra(jobj(vec![])))]),
    );
    show_sel(
        "cfg_ws_manual_before_empty_apply",
        &co::websearch_selection(&ws_manual),
    );
    co::apply_websearch(
        &mut ws_manual,
        &loaded_of(vec![doc(None, None, ws_extra(jb(false)))]),
    );
    show_sel(
        "cfg_ws_manual_before_false_apply",
        &co::websearch_selection(&ws_manual),
    );
    let mut ws_manual2 = co::websearch_create(None);
    co::websearch_add(&mut ws_manual2, b"exa", b"Exa");
    co::apply_websearch(
        &mut ws_manual2,
        &loaded_of(vec![doc(
            None,
            None,
            ws_extra(jobj(vec![(b"provider" as &[u8], js(b"exa"))])),
        )]),
    );
    co::websearch_transform(
        &mut ws_manual2,
        Rc::new(|editor: &mut co::Websearch| {
            editor.selection = Some(co::Selection::Random);
        }),
    );
    show_sel(
        "cfg_ws_manual_after_apply",
        &co::websearch_selection(&ws_manual2),
    );
    // --- apply_image ---
    fn image_case(
        label: &str,
        preset: Option<co::ImageLimits>,
        entries: Vec<co::Entry>,
    ) {
        let mut limits = match preset {
            Some(limits) => limits,
            None => co::ImageLimits::new(),
        };
        co::apply_image(&mut limits, &loaded_of(entries));
        pob(&format!("{}.auto_resize", label), limits.auto_resize);
        poi(&format!("{}.max_width", label), limits.max_width);
        poi(&format!("{}.max_height", label), limits.max_height);
        poi(
            &format!("{}.max_base64_bytes", label),
            limits.max_base64_bytes,
        );
    }
    fn media_image(fields: Vec<(&[u8], Json)>) -> Vec<(Vec<u8>, Json)> {
        vec![ex(
            b"media",
            jobj(vec![(b"image" as &[u8], jobj(fields))]),
        )]
    }
    image_case("cfg_image_none", None, vec![doc(None, None, vec![])]);
    image_case(
        "cfg_image_all",
        None,
        vec![doc(
            None,
            None,
            media_image(vec![
                (b"auto_resize" as &[u8], jb(true)),
                (b"max_width" as &[u8], ji(800)),
                (b"max_height" as &[u8], ji(600)),
                (b"max_base64_bytes" as &[u8], ji(12345)),
            ]),
        )],
    );
    image_case(
        "cfg_image_field_merge",
        None,
        vec![
            doc(
                None,
                None,
                media_image(vec![
                    (b"max_width" as &[u8], ji(100)),
                    (b"max_height" as &[u8], ji(50)),
                ]),
            ),
            doc(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(200))]),
            ),
        ],
    );
    image_case(
        "cfg_image_type_error_clears",
        None,
        vec![
            doc(
                None,
                None,
                media_image(vec![
                    (b"max_width" as &[u8], ji(100)),
                    (b"auto_resize" as &[u8], jb(true)),
                ]),
            ),
            doc(
                None,
                None,
                media_image(vec![
                    (b"max_width" as &[u8], js(b"x")),
                    (b"auto_resize" as &[u8], js(b"yes")),
                ]),
            ),
        ],
    );
    image_case(
        "cfg_image_float",
        None,
        vec![doc(
            None,
            None,
            media_image(vec![
                (b"max_width" as &[u8], jn(b"1.5")),
                (b"max_height" as &[u8], jn(b"2.0")),
            ]),
        )],
    );
    image_case(
        "cfg_image_no_image_key",
        None,
        vec![doc(
            None,
            None,
            vec![ex(b"media", jobj(vec![(b"video" as &[u8], ji(1))]))],
        )],
    );
    image_case(
        "cfg_image_nonobject",
        None,
        vec![doc(
            None,
            None,
            vec![ex(b"media", jobj(vec![(b"image" as &[u8], js(b"x"))]))],
        )],
    );
    image_case(
        "cfg_image_media_nonobject",
        None,
        vec![doc(None, None, vec![ex(b"media", js(b"x"))])],
    );
    image_case(
        "cfg_image_integ_dropped",
        None,
        vec![
            integ(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(100))]),
            ),
            doc(
                None,
                None,
                media_image(vec![(b"max_height" as &[u8], ji(50))]),
            ),
        ],
    );
    image_case(
        "cfg_image_doc_then_integ",
        None,
        vec![
            doc(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(100))]),
            ),
            integ(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(200))]),
            ),
        ],
    );
    image_case(
        "cfg_image_two_integ",
        None,
        vec![
            integ(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(100))]),
            ),
            integ(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(200))]),
            ),
        ],
    );
    image_case(
        "cfg_image_preset_absent_kept",
        Some(co::ImageLimits {
            auto_resize: Some(false),
            max_width: Some(1),
            max_height: Some(2),
            max_base64_bytes: Some(3),
        }),
        vec![doc(
            None,
            None,
            media_image(vec![(b"max_height" as &[u8], ji(9))]),
        )],
    );
    image_case(
        "cfg_image_dup_media_first",
        None,
        vec![doc(
            None,
            None,
            vec![
                ex(
                    b"media",
                    jobj(vec![(
                        b"image" as &[u8],
                        jobj(vec![(b"max_width" as &[u8], ji(5))]),
                    )]),
                ),
                ex(
                    b"media",
                    jobj(vec![(
                        b"image" as &[u8],
                        jobj(vec![(b"max_width" as &[u8], ji(9))]),
                    )]),
                ),
            ],
        )],
    );
    image_case(
        "cfg_image_directory_skipped",
        None,
        vec![
            dir(b"/d"),
            doc(
                None,
                None,
                media_image(vec![(b"max_width" as &[u8], ji(7))]),
            ),
        ],
    );
    // apply_image is immediate, not an editor
    let mut img_limits = co::ImageLimits::new();
    let img_loaded = loaded_of(vec![doc(
        None,
        None,
        media_image(vec![(b"max_width" as &[u8], ji(10))]),
    )]);
    co::apply_image(&mut img_limits, &img_loaded);
    poi("cfg_image_immediate", img_limits.max_width);
    img_loaded.set_entries(vec![doc(
        None,
        None,
        media_image(vec![(b"max_width" as &[u8], ji(20))]),
    )]);
    poi("cfg_image_no_replay", img_limits.max_width);
    co::apply_image(&mut img_limits, &img_loaded);
    poi("cfg_image_reapply", img_limits.max_width);
    // --- apply_compaction ---
    fn compaction_case(
        label: &str,
        preset: Option<co::CompactionSettings>,
        entries: Vec<co::Entry>,
    ) {
        let mut settings = match preset {
            Some(settings) => settings,
            None => co::CompactionSettings::new(),
        };
        co::apply_compaction(&mut settings, &loaded_of(entries));
        pob(&format!("{}.auto", label), settings.auto);
        pob(&format!("{}.background", label), settings.background);
        poi(&format!("{}.buffer", label), settings.buffer);
        poi(&format!("{}.keep", label), settings.keep);
    }
    fn comp(fields: Vec<(&[u8], Json)>) -> Vec<(Vec<u8>, Json)> {
        vec![ex(b"compaction", jobj(fields))]
    }
    compaction_case("cfg_comp_none", None, vec![doc(None, None, vec![])]);
    compaction_case(
        "cfg_comp_all",
        None,
        vec![doc(
            None,
            None,
            comp(vec![
                (b"auto" as &[u8], jb(true)),
                (b"background" as &[u8], jb(false)),
                (b"buffer" as &[u8], ji(100)),
                (
                    b"keep" as &[u8],
                    jobj(vec![(b"tokens" as &[u8], ji(5000))]),
                ),
            ]),
        )],
    );
    compaction_case(
        "cfg_comp_field_merge",
        None,
        vec![
            doc(
                None,
                None,
                comp(vec![
                    (b"auto" as &[u8], jb(true)),
                    (b"buffer" as &[u8], ji(1)),
                ]),
            ),
            doc(None, None, comp(vec![(b"buffer" as &[u8], ji(2))])),
        ],
    );
    compaction_case(
        "cfg_comp_type_error_clears",
        None,
        vec![
            doc(
                None,
                None,
                comp(vec![
                    (b"auto" as &[u8], jb(true)),
                    (b"buffer" as &[u8], ji(1)),
                    (
                        b"keep" as &[u8],
                        jobj(vec![(b"tokens" as &[u8], ji(5))]),
                    ),
                ]),
            ),
            doc(
                None,
                None,
                comp(vec![
                    (b"auto" as &[u8], ji(1)),
                    (b"buffer" as &[u8], js(b"x")),
                    (
                        b"keep" as &[u8],
                        jobj(vec![(b"tokens" as &[u8], js(b"x"))]),
                    ),
                ]),
            ),
        ],
    );
    compaction_case(
        "cfg_comp_keep_no_tokens",
        None,
        vec![
            doc(
                None,
                None,
                comp(vec![(
                    b"keep" as &[u8],
                    jobj(vec![(b"tokens" as &[u8], ji(5))]),
                )]),
            ),
            doc(
                None,
                None,
                comp(vec![(
                    b"keep" as &[u8],
                    jobj(vec![(b"other" as &[u8], ji(1))]),
                )]),
            ),
        ],
    );
    compaction_case(
        "cfg_comp_keep_nonobject",
        None,
        vec![
            doc(
                None,
                None,
                comp(vec![(
                    b"keep" as &[u8],
                    jobj(vec![(b"tokens" as &[u8], ji(5))]),
                )]),
            ),
            doc(None, None, comp(vec![(b"keep" as &[u8], ji(5))])),
        ],
    );
    compaction_case(
        "cfg_comp_nonobject",
        None,
        vec![doc(None, None, vec![ex(b"compaction", js(b"x"))])],
    );
    compaction_case(
        "cfg_comp_integ_dropped",
        None,
        vec![
            integ(None, None, comp(vec![(b"buffer" as &[u8], ji(100))])),
            doc(None, None, comp(vec![(b"auto" as &[u8], jb(true))])),
        ],
    );
    compaction_case(
        "cfg_comp_doc_then_integ",
        None,
        vec![
            doc(None, None, comp(vec![(b"buffer" as &[u8], ji(100))])),
            integ(None, None, comp(vec![(b"buffer" as &[u8], ji(200))])),
        ],
    );
    compaction_case(
        "cfg_comp_preset_kept",
        Some(co::CompactionSettings {
            auto: Some(true),
            background: Some(true),
            buffer: Some(1),
            keep: Some(2),
        }),
        vec![doc(
            None,
            None,
            comp(vec![(b"background" as &[u8], jb(false))]),
        )],
    );
    // --- apply_location_watcher ---
    fn watcher_case(label: &str, entries: Vec<co::Entry>) {
        let calls: Rc<RefCell<Vec<Vec<Vec<u8>>>>> =
            Rc::new(RefCell::new(Vec::new()));
        {
            let calls = calls.clone();
            let mut ignore = move |patterns: &[Vec<u8>]| {
                calls.borrow_mut().push(patterns.to_vec());
            };
            co::apply_location_watcher(&mut ignore, &loaded_of(entries));
        }
        pi(&format!("{}.calls", label), calls.borrow().len() as i64);
        for (i, patterns) in calls.borrow().iter().enumerate() {
            pl(&format!("{}.call{}", label, i), patterns);
        }
    }
    fn watcher(value: Json) -> Vec<(Vec<u8>, Json)> {
        vec![ex(b"watcher", value)]
    }
    watcher_case("cfg_watch_none", vec![doc(None, None, vec![])]);
    watcher_case(
        "cfg_watch_basic",
        vec![doc(
            None,
            None,
            watcher(jobj(vec![(
                b"ignore" as &[u8],
                jarr(vec![js(b"*.log"), js(b"dist")]),
            )])),
        )],
    );
    watcher_case(
        "cfg_watch_filter_nonstring",
        vec![doc(
            None,
            None,
            watcher(jobj(vec![(
                b"ignore" as &[u8],
                jarr(vec![
                    js(b"a"),
                    ji(1),
                    Json::Null,
                    jb(true),
                    js(b"b"),
                    jarr(vec![js(b"c")]),
                    jobj(vec![]),
                ]),
            )])),
        )],
    );
    watcher_case(
        "cfg_watch_empty_array",
        vec![doc(
            None,
            None,
            watcher(jobj(vec![(b"ignore" as &[u8], jarr(vec![]))])),
        )],
    );
    watcher_case(
        "cfg_watch_ignore_nonarray",
        vec![doc(
            None,
            None,
            watcher(jobj(vec![(b"ignore" as &[u8], js(b"*.log"))])),
        )],
    );
    watcher_case(
        "cfg_watch_no_ignore",
        vec![doc(
            None,
            None,
            watcher(jobj(vec![(b"other" as &[u8], ji(1))])),
        )],
    );
    watcher_case(
        "cfg_watch_nonobject",
        vec![doc(None, None, watcher(js(b"x")))],
    );
    watcher_case(
        "cfg_watch_multi_entry_order",
        vec![
            integ(
                None,
                None,
                watcher(jobj(vec![(
                    b"ignore" as &[u8],
                    jarr(vec![js(b"i1")]),
                )])),
            ),
            doc(
                None,
                None,
                watcher(jobj(vec![(
                    b"ignore" as &[u8],
                    jarr(vec![js(b"d1")]),
                )])),
            ),
            integ(
                None,
                None,
                watcher(jobj(vec![(
                    b"ignore" as &[u8],
                    jarr(vec![js(b"i2")]),
                )])),
            ),
            dir(b"/d"),
            doc(None, None, vec![]),
        ],
    );
    // --- apply_worktree ---
    fn worktree_case(
        label: &str,
        home: &[u8],
        project: &[u8],
        entries: Vec<co::Entry>,
    ) {
        let calls: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
        {
            let calls = calls.clone();
            let mut configure = move |resolved: &[u8]| {
                calls.borrow_mut().push(v(resolved));
            };
            co::apply_worktree(home, project, &mut configure, &loaded_of(entries));
        }
        pl(label, &calls.borrow());
    }
    fn wt(value: Json) -> Vec<(Vec<u8>, Json)> {
        vec![ex(b"worktree", value)]
    }
    fn wt_dir(s: &[u8]) -> Vec<(Vec<u8>, Json)> {
        wt(jobj(vec![(b"directory" as &[u8], js(s))]))
    }
    fn wt_one(label: &str, directory: &[u8]) {
        worktree_case(
            label,
            b"/home/u",
            b"/proj",
            vec![doc(None, None, wt_dir(directory))],
        );
    }
    wt_one("cfg_wt_tilde", b"~/x");
    wt_one("cfg_wt_tilde_deep", b"~/a/b");
    wt_one("cfg_wt_tilde_slash_only", b"~/");
    wt_one("cfg_wt_tilde_alone", b"~");
    wt_one("cfg_wt_tilde_name", b"~x/y");
    wt_one("cfg_wt_tilde_double_slash", b"~//x");
    wt_one("cfg_wt_relative", b"rel/path");
    wt_one("cfg_wt_relative_dot", b"./a");
    wt_one("cfg_wt_relative_dotdot", b"../a");
    wt_one("cfg_wt_empty", b"");
    wt_one("cfg_wt_absolute", b"/abs/path");
    wt_one("cfg_wt_double_slash_abs", b"//abs");
    wt_one("cfg_wt_root", b"/");
    worktree_case(
        "cfg_wt_home_empty",
        b"",
        b"/proj",
        vec![doc(None, None, wt_dir(b"~/x"))],
    );
    worktree_case(
        "cfg_wt_home_trailing",
        b"/h/",
        b"/proj",
        vec![doc(None, None, wt_dir(b"~/x"))],
    );
    worktree_case(
        "cfg_wt_home_root",
        b"/",
        b"/proj",
        vec![doc(None, None, wt_dir(b"~/x"))],
    );
    worktree_case(
        "cfg_wt_project_empty",
        b"/home/u",
        b"",
        vec![doc(None, None, wt_dir(b"a"))],
    );
    worktree_case(
        "cfg_wt_project_trailing",
        b"/home/u",
        b"/p/",
        vec![doc(None, None, wt_dir(b"a"))],
    );
    worktree_case(
        "cfg_wt_none",
        b"/home/u",
        b"/proj",
        vec![doc(None, None, vec![])],
    );
    worktree_case(
        "cfg_wt_directory_type",
        b"/home/u",
        b"/proj",
        vec![doc(
            None,
            None,
            wt(jobj(vec![(b"directory" as &[u8], ji(1))])),
        )],
    );
    worktree_case(
        "cfg_wt_nonobject",
        b"/home/u",
        b"/proj",
        vec![doc(None, None, wt(js(b"x")))],
    );
    worktree_case(
        "cfg_wt_multi_entry_order",
        b"/home/u",
        b"/proj",
        vec![
            integ(None, None, wt_dir(b"~/i1")),
            doc(None, None, wt_dir(b"d1")),
            integ(None, None, wt_dir(b"/i2")),
            dir(b"/d"),
            doc(None, None, vec![]),
        ],
    );
}

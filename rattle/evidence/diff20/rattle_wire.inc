// config_wire: scenario fragment, assumes hex/p/po/pj and
// crate::{config_observers,config_wire,filename_util,
// global_paths,json,shell_select,snapshot,tool_output}.
// Mirrors oracle_wire.inc; fake FS mirrors the fixture.
pub fn run_wire() {
    use crate::config_observers as co;
    use crate::config_wire as cw;
    use crate::json::Json;
    use std::cell::RefCell;
    use std::rc::Rc;

    fn cfg(
        shell: Option<&[u8]>,
        snapshots: Option<bool>,
        extra: Vec<(Vec<u8>, Json)>,
    ) -> co::Config {
        co::Config {
            shell: shell.map(|s| Vec::from(s)),
            snapshots,
            extra,
        }
    }
    fn jobj(fields: Vec<(&[u8], Json)>) -> Json {
        Json::Object(
            fields
                .into_iter()
                .map(|(k, v)| (Vec::from(k), v))
                .collect(),
        )
    }
    fn jstr(s: &[u8]) -> Json {
        Json::String(Vec::from(s))
    }
    fn jnum(n: i64) -> Json {
        Json::Number(Vec::from(format!("{}", n).as_bytes()))
    }
    fn obool(v: Option<bool>) -> String {
        match v {
            None => String::from("-"),
            Some(b) => format!("{}", b),
        }
    }
    fn oint(v: Option<i64>) -> String {
        match v {
            None => String::from("-"),
            Some(n) => format!("{}", n),
        }
    }
    fn show(label: &str, t: &cw::T) {
        let snap = t.snapshot.borrow();
        let watcher = t
            .watcher_ignore
            .borrow()
            .iter()
            .map(|s| String::from_utf8_lossy(s).into_owned())
            .collect::<Vec<String>>()
            .join(",");
        let text = format!(
            "shell={} snap_enabled={} snap_flag={} limits={}/{} ws_sel={} image={}/{}/{}/{} comp={}/{}/{}/{} watcher=[{}] worktree={} entries={} current={} loaded={} subs={} home={} dir={}",
            t.shell
                .shell
                .as_ref()
                .map(|s| String::from_utf8_lossy(s).into_owned())
                .unwrap_or_else(|| String::from("-")),
            crate::snapshot::enabled(&snap),
            snap.enabled_flag,
            t.tool_output.limits.max_lines,
            t.tool_output.limits.max_bytes,
            match co::websearch_selection(&t.websearch) {
                None => String::from("-"),
                Some(co::Selection::Disabled) => String::from("disabled"),
                Some(co::Selection::Random) => String::from("random"),
                Some(co::Selection::Provider(id)) => format!(
                    "provider:{}",
                    String::from_utf8_lossy(&id)
                ),
            },
            obool(t.image_limits.auto_resize),
            oint(t.image_limits.max_width),
            oint(t.image_limits.max_height),
            oint(t.image_limits.max_base64_bytes),
            obool(t.compaction.auto),
            obool(t.compaction.background),
            oint(t.compaction.buffer),
            oint(t.compaction.keep),
            watcher,
            t.worktree_directory
                .borrow()
                .as_ref()
                .map(|s| String::from_utf8_lossy(s).into_owned())
                .unwrap_or_else(|| String::from("-")),
            t.entries.len(),
            t.current.borrow().len(),
            t.loaded.entries().len(),
            t.subscribers.borrow().len(),
            String::from_utf8_lossy(&t.home),
            String::from_utf8_lossy(&t.directory),
        );
        p(label, text.as_bytes());
    }

    let fix: &[u8] = b"/tmp/xhj_rattle20_fix";
    let paths = crate::global_paths::Paths {
        home: Vec::from(&b"/tmp/xhj_rattle20_fix/home"[..]),
        data: Vec::from(&b"/tmp/xhj_rattle20_fix/data"[..]),
        cache: Vec::new(),
        config: Vec::new(),
        state: Vec::new(),
        tmp: Vec::new(),
        bin: Vec::new(),
        log: Vec::new(),
        repos: Vec::new(),
        db: Vec::new(),
    };
    // Fake FS: only proj/.git exists; tool-output listing
    // with mtimes relative to a fixed now.
    let files: Rc<RefCell<Vec<(Vec<u8>, f64)>>> = Rc::new(RefCell::new(vec![
        (Vec::from(&b"tool_0123456789ab_old"[..]), 1_000_000_000.0 - 8.0 * 86400.0),
        (Vec::from(&b"tool_0123456789ab_new"[..]), 1_000_000_000.0 - 86400.0),
        (Vec::from(&b"other.txt"[..]), 1_000_000_000.0 - 8.0 * 86400.0),
        (Vec::from(&b"tool_short"[..]), 1_000_000_000.0 - 8.0 * 86400.0),
    ]));
    let make_host = |files: &Rc<RefCell<Vec<(Vec<u8>, f64)>>>| {
        let readdir_files = files.clone();
        let stat_files = files.clone();
        let remove_files = files.clone();
        cw::Host {
            exists: Box::new(|path: &[u8]| {
                path == b"/tmp/xhj_rattle20_fix/proj/.git"
            }),
            tool_output: crate::tool_output::Host {
                exists: Box::new(|_| false),
                mkdir: Box::new(|_| Ok(())),
                write_file: Box::new(|_, _| Ok(())),
                readdir: Box::new(move |_| {
                    Ok(readdir_files
                        .borrow()
                        .iter()
                        .map(|(name, _)| name.clone())
                        .collect())
                }),
                stat_mtime: Box::new(move |path: &[u8]| {
                    let name = path
                        .rsplit(|b| *b == b'/')
                        .next()
                        .unwrap_or(path);
                    for (entry, mtime) in stat_files.borrow().iter() {
                        if entry.as_slice() == name {
                            return Ok(*mtime);
                        }
                    }
                    Err(crate::tool_output::HostError::Unix(Vec::new()))
                }),
                remove: Box::new(move |path: &[u8]| {
                    let name = Vec::from(
                        path.rsplit(|b| *b == b'/').next().unwrap_or(path),
                    );
                    remove_files
                        .borrow_mut()
                        .retain(|(entry, _)| *entry != name);
                    Ok(())
                }),
                wake: Box::new(|| Ok(())),
                now: Box::new(|| 1_000_000_000.0),
                timestamp: Box::new(|| 0),
                random: Box::new(|| 0),
            },
        }
    };
    let _ = fix;

    let e1 = vec![
        cw::Entry::Document(cfg(
            Some(b"/bin/first"),
            Some(false),
            vec![
                (Vec::from(&b"tool_output"[..]), jobj(vec![
                    (b"max_lines", jnum(11)),
                    (b"max_bytes", jnum(22)),
                ])),
                (Vec::from(&b"websearch"[..]), jobj(vec![
                    (b"provider", jstr(b"prov1")),
                ])),
                (Vec::from(&b"media"[..]), jobj(vec![
                    (b"image", jobj(vec![
                        (b"auto_resize", Json::Bool(true)),
                        (b"max_width", jnum(100)),
                    ])),
                ])),
                (Vec::from(&b"compaction"[..]), jobj(vec![
                    (b"auto", Json::Bool(true)),
                    (b"buffer", jnum(5)),
                    (b"keep", jobj(vec![(b"tokens", jnum(9))])),
                ])),
                (Vec::from(&b"watcher"[..]), jobj(vec![
                    (b"ignore", Json::Array(vec![
                        jstr(b"a"),
                        jnum(3),
                        jstr(b"b"),
                    ])),
                ])),
                (Vec::from(&b"worktree"[..]), jobj(vec![
                    (b"directory", jstr(b"~/wt1")),
                ])),
            ],
        )),
        cw::Entry::Integration(cfg(
            None,
            None,
            vec![(Vec::from(&b"media"[..]), jobj(vec![
                (b"image", jobj(vec![
                    (b"max_width", jnum(200)),
                    (b"max_height", jnum(300)),
                ])),
            ]))],
        )),
        cw::Entry::Directory(Vec::from(
            &b"/tmp/xhj_rattle20_fix/cfgdir"[..],
        )),
        cw::Entry::Wellknown(cfg(
            Some(b"/bin/last"),
            None,
            vec![
                (Vec::from(&b"media"[..]), jobj(vec![
                    (b"image", jobj(vec![(b"max_height", jnum(400))])),
                ])),
                (Vec::from(&b"watcher"[..]), jobj(vec![
                    (b"ignore", Json::Array(vec![jstr(b"c")])),
                ])),
                (Vec::from(&b"worktree"[..]), jobj(vec![
                    (b"directory", jstr(b"rel/wt")),
                ])),
            ],
        )),
    ];
    let kinds = cw::observer_entries(&e1)
        .iter()
        .map(|entry| match entry {
            co::Entry::Document(_) => String::from("doc"),
            co::Entry::IntegrationDocument(_) => String::from("intdoc"),
            co::Entry::Directory(path) => {
                format!("dir:{}", String::from_utf8_lossy(path))
            }
        })
        .collect::<Vec<String>>()
        .join(",");
    p("wire_observer_kinds", kinds.as_bytes());

    let mut host = make_host(&files);
    let mut t = cw::create(
        &mut host,
        &paths,
        b"/tmp/xhj_rattle20_fix/proj/sub",
        b"pid1",
        e1,
    );
    show("wire_create_git", &t);
    {
        let snap = t.snapshot.borrow();
        let text = format!(
            "dir={} proj={} data={} pid={} vcs={} local={}",
            String::from_utf8_lossy(&snap.directory),
            String::from_utf8_lossy(&snap.project_directory),
            String::from_utf8_lossy(&snap.data),
            String::from_utf8_lossy(&snap.project_id),
            snap.vcs_git,
            snap.local,
        );
        p("wire_snap_fields", text.as_bytes());
    }
    p("wire_tool_dir", &t.tool_output.directory);
    co::websearch_add(&mut t.websearch, b"prov1", b"Provider One");
    show("wire_after_add_provider", &t);

    let e2 = vec![cw::Entry::Document(cfg(
        None,
        None,
        vec![
            (Vec::from(&b"media"[..]), jobj(vec![
                (b"image", jobj(vec![(b"max_height", jnum(999))])),
            ])),
            (Vec::from(&b"compaction"[..]), jobj(vec![
                (b"background", Json::Bool(true)),
            ])),
        ],
    ))];
    let fired: Rc<RefCell<Vec<&'static str>>> =
        Rc::new(RefCell::new(Vec::new()));
    let fired1 = fired.clone();
    t.subscribers.borrow_mut().insert(
        0,
        Rc::new(move || fired1.borrow_mut().insert(0, "extra1")),
    );
    let fired2 = fired.clone();
    t.subscribers.borrow_mut().insert(
        0,
        Rc::new(move || fired2.borrow_mut().insert(0, "extra2")),
    );
    cw::reload(&mut t, e2);
    show("wire_reload_sparse", &t);
    let providers = co::websearch_providers(&t.websearch)
        .iter()
        .map(|(a, b)| {
            format!(
                "{}={}",
                String::from_utf8_lossy(a),
                String::from_utf8_lossy(b)
            )
        })
        .collect::<Vec<String>>()
        .join(",");
    let text = format!(
        "fired=[{}] providers={}",
        fired.borrow().join(","),
        providers
    );
    p("wire_fired_providers", text.as_bytes());

    let e3 = vec![
        cw::Entry::Document(cfg(
            None,
            Some(true),
            vec![
                (Vec::from(&b"websearch"[..]), Json::Bool(false)),
                (Vec::from(&b"watcher"[..]), jobj(vec![
                    (b"ignore", Json::Array(Vec::new())),
                ])),
                (Vec::from(&b"worktree"[..]), jobj(vec![
                    (b"directory", jstr(b"")),
                ])),
            ],
        )),
        cw::Entry::Document(cfg(
            None,
            None,
            vec![(Vec::from(&b"worktree"[..]), jobj(vec![
                (b"directory", jstr(b"/abs/wt")),
            ]))],
        )),
    ];
    cw::reload(&mut t, e3);
    show("wire_reload_e3", &t);

    *t.current.borrow_mut() = vec![cw::Entry::Document(cfg(
        Some(b"/bin/sneaky"),
        None,
        Vec::new(),
    ))];
    let head = t.subscribers.borrow().last().cloned();
    if let Some(refresh) = head {
        refresh();
    }
    show("wire_after_refresh", &t);

    let mut host2 = make_host(&files);
    let t2 = cw::create(
        &mut host2,
        &paths,
        b"/tmp/xhj_rattle20_fix/plain",
        b"pid2",
        Vec::new(),
    );
    show("wire_create_plain_empty", &t2);

    let mut exists = |path: &[u8]| {
        path == b"/tmp/xhj_rattle20_fix/proj/.git"
    };
    let text = format!(
        "root={} proj={} plain={}",
        cw::is_git_directory(&mut exists, b"/"),
        cw::is_git_directory(
            &mut exists,
            b"/tmp/xhj_rattle20_fix/proj/sub"
        ),
        cw::is_git_directory(&mut exists, b"/tmp/xhj_rattle20_fix/plain"),
    );
    p("wire_is_git", text.as_bytes());

    let mut remaining: Vec<String> = files
        .borrow()
        .iter()
        .map(|(name, _)| String::from_utf8_lossy(name).into_owned())
        .collect();
    remaining.sort();
    p("wire_remaining", remaining.join(",").as_bytes());
}

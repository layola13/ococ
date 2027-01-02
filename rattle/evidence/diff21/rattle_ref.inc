fn ref_local(
    path: &[u8],
    description: Option<&[u8]>,
    hidden: Option<bool>,
) -> reference::Source {
    reference::Source::Local {
        path: Vec::from(path),
        description: description.map(Vec::from),
        hidden,
    }
}

fn ref_git(
    repository: &[u8],
    branch: Option<&[u8]>,
    description: Option<&[u8]>,
    hidden: Option<bool>,
) -> reference::Source {
    reference::Source::Git {
        repository: Vec::from(repository),
        branch: branch.map(Vec::from),
        description: description.map(Vec::from),
        hidden,
    }
}

fn ref_show_infos(label: &str, infos: &[reference::Info]) {
    for info in infos {
        println!(
            "{} info {} {} desc={} hidden={} src={}",
            label,
            hex(&info.name),
            hex(&info.path),
            match &info.description {
                None => "-".to_string(),
                Some(s) => hex(s),
            },
            match info.hidden {
                None => "-".to_string(),
                Some(b) => b.to_string(),
            },
            hex(&json::to_string(&reference::source_to_json(&info.source)))
        );
    }
    p(
        &format!("{} infos-json", label),
        &json::to_string(&reference::infos_to_json(infos)),
    );
}

fn ref_run() {
    p("updated-event", reference::UPDATED_EVENT);
    let sources: Vec<(Vec<u8>, reference::Source)> = vec![
        (Vec::from(&b"loc"[..]), ref_local(b"/tmp/x", Some(b"d"), Some(true))),
        (Vec::from(&b"loc2"[..]), ref_local(b"rel", None, None)),
        (Vec::from(&b"gh"[..]), ref_git(b"owner/repo", None, Some(b"g"), None)),
        (
            Vec::from(&b"ghb"[..]),
            ref_git(b"owner/repo", Some(b"feature/x"), None, Some(false)),
        ),
        (
            Vec::from(&b"badbranch"[..]),
            ref_git(b"owner/repo", Some(b"-x"), None, None),
        ),
        (
            Vec::from(&b"emptybranch"[..]),
            ref_git(b"owner/repo", Some(b""), None, None),
        ),
        (
            Vec::from(&b"file"[..]),
            ref_git(b"file:///tmp/repo", None, None, None),
        ),
        (
            Vec::from(&b"junk"[..]),
            ref_git(b"not a repo", None, None, None),
        ),
        (
            Vec::from(&b"host"[..]),
            ref_git(b"example.com/a/b", Some(b"main"), None, None),
        ),
        (Vec::from(&b"dup"[..]), ref_local(b"/first", None, None)),
        (Vec::from(&b"dup"[..]), ref_local(b"/second", None, None)),
    ];
    let mut getenv = |_: &[u8]| -> Option<Vec<u8>> { Some(Vec::new()) };
    ref_show_infos(
        "list",
        &reference::list_of(&mut getenv, b"/repos", &sources),
    );
    ref_show_infos(
        "list-empty",
        &reference::list_of(&mut getenv, b"/repos", &[]),
    );
    for (i, source) in [
        ref_local(b"/p", None, None),
        ref_local(b"/p", Some(b""), Some(false)),
        ref_git(b"o/r", None, None, None),
        ref_git(b"o/r", Some(b"b"), Some(b"d"), Some(true)),
    ]
    .iter()
    .enumerate()
    {
        p(
            &format!("src-json{}", i),
            &json::to_string(&reference::source_to_json(source)),
        );
    }
    p(
        "infos-empty",
        &json::to_string(&reference::infos_to_json(&[])),
    );
    // service scenario
    let events: Rc<RefCell<Vec<String>>> = Rc::new(RefCell::new(Vec::new()));
    let ensure_fail = Rc::new(Cell::new(false));
    let timer: Rc<RefCell<Option<Rc<dyn Fn() + Drop>>>> =
        Rc::new(RefCell::new(None));
    let service = {
        let ensure_events = events.clone();
        let ensure_fail_flag = ensure_fail.clone();
        let publish_events = events.clone();
        let schedule_events = events.clone();
        let schedule_timer = timer.clone();
        reference::make_service(
            b"/repos",
            Rc::new(|_: &[u8]| Some(Vec::new())),
            Rc::new(move |input: &reference::EnsureInput| {
                ensure_events.borrow_mut().push(format!(
                    "ensure {} branch={} refresh={} remote={}",
                    hex(&input.reference.label),
                    match &input.branch {
                        None => "-".to_string(),
                        Some(b) => hex(b),
                    },
                    hex(&input.refresh),
                    hex(&input.reference.remote)
                ));
                if ensure_fail_flag.get() {
                    Err(Vec::from(&b"ensure boom"[..]))
                } else {
                    Ok(())
                }
            }),
            Rc::new(move || {
                publish_events.borrow_mut().push("publish".to_string());
            }),
            Rc::new(move |ms: i64, callback: Rc<dyn Fn() + Drop>| {
                schedule_events
                    .borrow_mut()
                    .push(format!("schedule {}", ms));
                *schedule_timer.borrow_mut() = Some(callback);
                let cancel_events = schedule_events.clone();
                let cancel_timer = schedule_timer.clone();
                let cancel: Rc<dyn Fn() + Drop> = Rc::new(move || {
                    cancel_events.borrow_mut().push("cancel".to_string());
                    *cancel_timer.borrow_mut() = None;
                });
                cancel
            }),
        )
    };
    let dump = |label: &str| {
        for event in events.borrow().iter() {
            println!("{} ev {}", label, event);
        }
        events.borrow_mut().clear();
        ref_show_infos(label, &reference::list(&service).unwrap());
    };
    dump("svc-init");
    reference::transform(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.add(b"loc", ref_local(b"/tmp/x", None, None));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-local");
    reference::transform(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.add(b"gh", ref_git(b"owner/repo", None, None, None));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-git");
    reference::transform(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.add(
                b"gh",
                ref_git(b"owner/repo", Some(b"dev"), None, None),
            );
            editor.add(b"bad", ref_git(b"junk", None, None, None));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-git-branch");
    reference::reload(&service).unwrap();
    dump("svc-reload-noop");
    reference::transform(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.add(b"loc", ref_local(b"/tmp/x", Some(b"new"), None));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-desc-only");
    ensure_fail.set(true);
    reference::transform(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.add(b"gh2", ref_git(b"other/repo", None, None, None));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-ensure-fail");
    ensure_fail.set(false);
    let timer_callback = timer.borrow_mut().take();
    match timer_callback {
        Some(callback) => callback(),
        None => events.borrow_mut().push("no-timer".to_string()),
    }
    dump("svc-timer");
    reference::transform(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.remove(b"gh");
            editor.remove(b"gh2");
            editor.remove(b"bad");
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-remove-git");
    let mut dispose = reference::transform_scoped(
        &service,
        Rc::new(|editor: &reference::Editor| {
            editor.add(b"scoped", ref_git(b"scoped/repo", None, None, None));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-scoped");
    dispose().unwrap();
    dump("svc-disposed");
    let editor_events = events.clone();
    reference::transform(
        &service,
        Rc::new(move |editor: &reference::Editor| {
            editor_events.borrow_mut().push(format!(
                "editor-list {}",
                editor
                    .list()
                    .iter()
                    .map(|(k, _)| hex(k))
                    .collect::<Vec<_>>()
                    .join(",")
            ));
            editor_events.borrow_mut().push(format!(
                "editor-get-loc {} editor-get-nope {}",
                editor.get(b"loc").is_some(),
                editor.get(b"nope").is_some()
            ));
            Ok(())
        }),
    )
    .unwrap();
    dump("svc-editor");
}

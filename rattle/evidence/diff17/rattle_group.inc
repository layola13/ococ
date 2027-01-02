// Differential fragment, slice 17: plugin_transform_state
// group machinery. Assumes helpers hex(&[u8]) -> String and
// p(&str, &[u8]) from the driver, and crate module
// plugin_transform_state. Mirror: oracle_group.inc
// grp_run(). Manual disable causes are built in the
// Printexc Failure("...") form the oracle report prints.

type GrpState = crate::plugin_transform_state::State<
    std::rc::Rc<std::cell::Cell<i64>>,
>;
type GrpDispose =
    Box<dyn FnMut() -> Result<(), crate::plugin_transform_state::Error> + Drop>;
type GrpUpdate = std::rc::Rc<
    dyn Fn(
            &crate::plugin_transform_state::EditorValue,
        ) -> Result<(), crate::plugin_transform_state::Error>
        + Drop
        + 'static,
>;

fn grp_cell(
    editor: &crate::plugin_transform_state::EditorValue,
) -> std::rc::Rc<std::cell::Cell<i64>> {
    editor
        .downcast_ref::<std::rc::Rc<std::cell::Cell<i64>>>()
        .unwrap()
        .clone()
}

fn grp_mk(name: &[u8]) -> GrpState {
    let listener_name = name.to_vec();
    crate::plugin_transform_state::create(
        name,
        std::rc::Rc::new(|| std::rc::Rc::new(std::cell::Cell::new(0i64))),
        std::rc::Rc::new(
            |r: &std::rc::Rc<std::cell::Cell<i64>>|
             -> crate::plugin_transform_state::EditorValue {
                std::rc::Rc::new(r.clone())
            },
        ),
        Some(std::rc::Rc::new(
            move |r: &std::rc::Rc<std::cell::Cell<i64>>| {
                println!("grp-notify {} {}", hex(&listener_name), r.get());
                Ok(())
            },
        )),
    )
}

fn grp_mk_raise(
    name: &[u8],
    raise_flag: std::rc::Rc<std::cell::Cell<bool>>,
) -> GrpState {
    let listener_name = name.to_vec();
    crate::plugin_transform_state::create(
        name,
        std::rc::Rc::new(|| std::rc::Rc::new(std::cell::Cell::new(0i64))),
        std::rc::Rc::new(
            |r: &std::rc::Rc<std::cell::Cell<i64>>|
             -> crate::plugin_transform_state::EditorValue {
                std::rc::Rc::new(r.clone())
            },
        ),
        Some(std::rc::Rc::new(
            move |r: &std::rc::Rc<std::cell::Cell<i64>>| {
                println!("grp-notify {} {}", hex(&listener_name), r.get());
                if raise_flag.get() {
                    Err(b"listener-boom".to_vec())
                } else {
                    Ok(())
                }
            },
        )),
    )
}

fn grp_mk_quiet(name: Option<&[u8]>) -> GrpState {
    crate::plugin_transform_state::create(
        name.unwrap_or(b"anonymous"),
        std::rc::Rc::new(|| std::rc::Rc::new(std::cell::Cell::new(0i64))),
        std::rc::Rc::new(
            |r: &std::rc::Rc<std::cell::Cell<i64>>|
             -> crate::plugin_transform_state::EditorValue {
                std::rc::Rc::new(r.clone())
            },
        ),
        None,
    )
}

fn grp_show(label: &str, st: &GrpState) {
    match crate::plugin_transform_state::get(st) {
        Ok(value) => println!(
            "{} val={} rev={}",
            label,
            value.get(),
            crate::plugin_transform_state::revision(st)
        ),
        Err(message) => println!(
            "{} err={} rev={}",
            label,
            hex(&message),
            crate::plugin_transform_state::revision(st)
        ),
    }
}

fn grp_try(
    label: &str,
    result: Result<(), crate::plugin_transform_state::Error>,
) {
    match result {
        Ok(()) => println!("{} ok", label),
        Err(message) => println!("{} err={}", label, hex(&message)),
    }
}

fn grp_ignore(
    _label: &str,
    _result: Result<(), crate::plugin_transform_state::Error>,
) {
}

fn grp_report(tag: &'static str) -> crate::plugin_transform_state::GroupReport {
    std::rc::Rc::new(move |failure, thunk| {
        println!(
            "grp-report {} state={} cause={}",
            tag,
            hex(&failure.state),
            hex(&failure.cause)
        );
        thunk()
    })
}

fn grp_group(tag: &'static str) -> crate::plugin_transform_state::Group {
    crate::plugin_transform_state::group(grp_report(tag))
}

fn grp_disable_manual(
    group: &crate::plugin_transform_state::Group,
    state: &[u8],
    payload: &[u8],
) {
    let mut cause = b"Failure(\"".to_vec();
    cause.extend_from_slice(payload);
    cause.extend_from_slice(b"\")");
    grp_ignore(
        "grp-disable-manual",
        crate::plugin_transform_state::disable(
            group,
            crate::plugin_transform_state::Failure {
                state: state.to_vec(),
                cause,
            },
        ),
    );
}

fn grp_must(
    result: Result<GrpDispose, crate::plugin_transform_state::Error>,
) -> GrpDispose {
    match result {
        Ok(dispose) => dispose,
        Err(message) => {
            println!("grp-add-err {}", hex(&message));
            Box::new(|| Ok(()))
        }
    }
}

fn grp_add(st: &GrpState, delta: i64) -> GrpDispose {
    grp_must(crate::plugin_transform_state::transform(
        st,
        std::rc::Rc::new(move |editor| {
            let cell = grp_cell(editor);
            cell.set(cell.get() + delta);
            Ok(())
        }),
    ))
}

fn grp_add_fail(
    st: &GrpState,
    delta: i64,
    flag: std::rc::Rc<std::cell::Cell<bool>>,
    message: &'static [u8],
) -> GrpDispose {
    grp_must(crate::plugin_transform_state::transform(
        st,
        std::rc::Rc::new(move |editor| {
            let cell = grp_cell(editor);
            cell.set(cell.get() + delta);
            if flag.get() {
                Err(message.to_vec())
            } else {
                Ok(())
            }
        }),
    ))
}

fn grp_with(
    group: &crate::plugin_transform_state::Group,
    st: &GrpState,
    update: GrpUpdate,
) -> GrpDispose {
    let st = st.clone();
    match crate::plugin_transform_state::with_group(group, move || {
        Ok(grp_must(crate::plugin_transform_state::transform(
            &st, update,
        )))
    }) {
        Ok(dispose) => dispose,
        Err(message) => {
            println!("grp-with-err {}", hex(&message));
            Box::new(|| Ok(()))
        }
    }
}

fn grp_with_add(
    group: &crate::plugin_transform_state::Group,
    st: &GrpState,
    delta: i64,
) -> GrpDispose {
    let st = st.clone();
    match crate::plugin_transform_state::with_group(group, move || {
        Ok(grp_add(&st, delta))
    }) {
        Ok(dispose) => dispose,
        Err(message) => {
            println!("grp-with-err {}", hex(&message));
            Box::new(|| Ok(()))
        }
    }
}

fn grp_with_add_fail(
    group: &crate::plugin_transform_state::Group,
    st: &GrpState,
    delta: i64,
    flag: std::rc::Rc<std::cell::Cell<bool>>,
    message: &'static [u8],
) -> GrpDispose {
    let st = st.clone();
    match crate::plugin_transform_state::with_group(group, move || {
        Ok(grp_add_fail(&st, delta, flag, message))
    }) {
        Ok(dispose) => dispose,
        Err(message) => {
            println!("grp-with-err {}", hex(&message));
            Box::new(|| Ok(()))
        }
    }
}

pub fn run_group() {
    // 1. grouped failure at registration; failed-group
    // registration/dispose no-op; reload; ungrouped after
    let a = grp_mk(b"A");
    let gref: std::rc::Rc<
        std::cell::RefCell<Option<crate::plugin_transform_state::Group>>,
    > = std::rc::Rc::new(std::cell::RefCell::new(None));
    let g1 = {
        let gref = gref.clone();
        let a = a.clone();
        crate::plugin_transform_state::group(std::rc::Rc::new(
            move |failure, thunk| {
                println!(
                    "grp-report 1 state={} cause={} failed={} rev={}",
                    hex(&failure.state),
                    hex(&failure.cause),
                    match &*gref.borrow() {
                        Some(g) => {
                            crate::plugin_transform_state::group_failed(g)
                        }
                        None => false,
                    },
                    crate::plugin_transform_state::revision(&a)
                );
                thunk()?;
                println!("grp-report 1 after-thunk");
                Ok(())
            },
        ))
    };
    *gref.borrow_mut() = Some(g1.clone());
    grp_add(&a, 1);
    let mut dispose1 = grp_with(
        &g1,
        &a,
        std::rc::Rc::new(|editor| {
            let cell = grp_cell(editor);
            cell.set(cell.get() + 10);
            Err(b"boom".to_vec())
        }),
    );
    grp_show("grp1a", &a);
    println!(
        "grp1a failed={}",
        crate::plugin_transform_state::group_failed(&g1)
    );
    grp_ignore("grp1b dispose-call", dispose1());
    grp_show("grp1b dispose", &a);
    let mut dispose1b = grp_with_add(&g1, &a, 100);
    grp_show("grp1c failed-reg", &a);
    grp_ignore("grp1d dispose-call", dispose1b());
    grp_show("grp1d failed-dispose", &a);
    grp_ignore(
        "grp1e reload-call",
        crate::plugin_transform_state::reload(&a),
    );
    grp_show("grp1e reload", &a);
    grp_add(&a, 2);
    grp_show("grp1f ungrouped-after", &a);
    let g1b = grp_group("1g");
    grp_with_add(&g1b, &a, 4);
    grp_show("grp1g new-group", &a);

    // 2. report saves thunk without calling; thunk later, twice
    let b = grp_mk(b"B");
    let saved: std::rc::Rc<
        std::cell::RefCell<Option<crate::plugin_transform_state::NotifyThunk>>,
    > = std::rc::Rc::new(std::cell::RefCell::new(None));
    let g2 = {
        let saved = saved.clone();
        crate::plugin_transform_state::group(std::rc::Rc::new(
            move |failure, thunk| {
                println!(
                    "grp-report 2 state={} cause={}",
                    hex(&failure.state),
                    hex(&failure.cause)
                );
                *saved.borrow_mut() = Some(thunk);
                Ok(())
            },
        ))
    };
    {
        let b = b.clone();
        let _ = crate::plugin_transform_state::with_group(&g2, move || {
            grp_add(&b, 5);
            grp_must(crate::plugin_transform_state::transform(
                &b,
                std::rc::Rc::new(|_editor| Err(b"b-boom".to_vec())),
            ));
            Ok(())
        });
    }
    grp_show("grp2a", &b);
    grp_ignore("grp2b thunk-call", saved.borrow().clone().unwrap()());
    grp_show("grp2b saved-thunk", &b);
    grp_ignore("grp2c thunk-call", saved.borrow().clone().unwrap()());
    grp_show("grp2c thunk-twice", &b);

    // 3. cross-state regs X Y X Y(fail)
    let x = grp_mk(b"X");
    let y = grp_mk(b"Y");
    let fail3 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g3 = grp_group("3");
    {
        let x = x.clone();
        let y = y.clone();
        let fail3 = fail3.clone();
        let _ = crate::plugin_transform_state::with_group(&g3, move || {
            grp_add(&x, 1);
            grp_add(&y, 10);
            grp_add(&x, 2);
            grp_add_fail(&y, 20, fail3, b"y-boom");
            Ok(())
        });
    }
    fail3.set(true);
    grp_ignore(
        "grp3 reload-call",
        crate::plugin_transform_state::reload(&y),
    );
    grp_show("grp3 x", &x);
    grp_show("grp3 y", &y);
    println!(
        "grp3 failed={}",
        crate::plugin_transform_state::group_failed(&g3)
    );

    // 4. dispose grouped before disable: stale registration
    let c = grp_mk(b"C");
    let d = grp_mk(b"D");
    let fail4 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g4 = grp_group("4");
    let mut dispose_c = grp_with_add(&g4, &c, 1);
    grp_with_add_fail(&g4, &d, 10, fail4.clone(), b"d-boom");
    grp_ignore("grp4a dispose-call", dispose_c());
    grp_show("grp4a disposed", &c);
    fail4.set(true);
    grp_ignore(
        "grp4b reload-call",
        crate::plugin_transform_state::reload(&d),
    );
    grp_show("grp4b c", &c);
    grp_show("grp4b d", &d);
    let c2 = grp_mk(b"C2");
    let g4b = grp_group("4c");
    let mut dispose_c2 = grp_with_add(&g4b, &c2, 1);
    grp_ignore("grp4c dispose-call", dispose_c2());
    grp_show("grp4c disposed", &c2);
    grp_disable_manual(&g4b, b"manual4c", b"c4c");
    grp_show("grp4d disable-stale", &c2);

    // 5. nested with_group restore; raising body; disables
    let e = grp_mk(b"E");
    let g5a = grp_group("5a");
    let g5b = grp_group("5b");
    {
        let e = e.clone();
        let g5b = g5b.clone();
        let _ = crate::plugin_transform_state::with_group(&g5a, move || {
            grp_add(&e, 1);
            let e_inner = e.clone();
            let _ =
                crate::plugin_transform_state::with_group(&g5b, move || {
                    grp_add(&e_inner, 10);
                    Ok(())
                });
            grp_add(&e, 100);
            Ok(())
        });
    }
    grp_show("grp5a", &e);
    grp_disable_manual(&g5b, b"manual5b", b"m5b");
    grp_show("grp5b disable-inner", &e);
    println!(
        "grp5b failed-a={} failed-b={}",
        crate::plugin_transform_state::group_failed(&g5a),
        crate::plugin_transform_state::group_failed(&g5b)
    );
    grp_disable_manual(&g5a, b"manual5a", b"m5a");
    grp_show("grp5c disable-outer", &e);
    let g5c = grp_group("5d");
    grp_try(
        "grp5d body-raise",
        crate::plugin_transform_state::with_group(&g5c, || {
            Err::<(), _>(b"body-boom".to_vec())
        }),
    );
    grp_add(&e, 7);
    grp_disable_manual(&g5c, b"manual5d", b"m5d");
    grp_show("grp5e ungrouped-after-raise", &e);
    println!(
        "grp5f with-group-value={}",
        crate::plugin_transform_state::with_group(&g5c, || Ok(42i64))
            .unwrap_or(-1)
    );
    let e2 = grp_mk(b"E2");
    let g5d = grp_group("5g-out");
    let g5e = grp_group("5g-in");
    {
        let e2 = e2.clone();
        let g5e = g5e.clone();
        let _ = crate::plugin_transform_state::with_group(&g5d, move || {
            grp_try(
                "grp5g inner-raise",
                crate::plugin_transform_state::with_group(&g5e, || {
                    Err::<(), _>(b"inner-body".to_vec())
                }),
            );
            grp_add(&e2, 5);
            Ok(())
        });
    }
    grp_show("grp5g", &e2);
    grp_disable_manual(&g5e, b"manual5g-in", b"m5gin");
    grp_show("grp5h disable-inner", &e2);
    grp_disable_manual(&g5d, b"manual5g-out", b"m5gout");
    grp_show("grp5i disable-outer", &e2);

    // 6. report raises
    let f = grp_mk(b"F");
    let fail6 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g6 = crate::plugin_transform_state::group(std::rc::Rc::new(
        move |failure, _thunk| {
            println!(
                "grp-report 6 state={} cause={}",
                hex(&failure.state),
                hex(&failure.cause)
            );
            Err(b"report-boom".to_vec())
        },
    ));
    grp_add(&f, 1);
    grp_with_add_fail(&g6, &f, 10, fail6.clone(), b"f-boom");
    fail6.set(true);
    grp_try(
        "grp6 reload",
        crate::plugin_transform_state::reload(&f),
    );
    grp_show("grp6 get", &f);
    println!(
        "grp6 failed={}",
        crate::plugin_transform_state::group_failed(&g6)
    );

    // 7. listener raises in thunk; report catches; thunk-then-raise
    let raise7 = std::rc::Rc::new(std::cell::Cell::new(false));
    let hx = grp_mk_raise(b"HX", raise7.clone());
    let hy = grp_mk(b"HY");
    let fail7 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g7 = grp_group("7");
    {
        let hx = hx.clone();
        let hy = hy.clone();
        let fail7 = fail7.clone();
        let _ = crate::plugin_transform_state::with_group(&g7, move || {
            grp_add(&hy, 10);
            grp_add_fail(&hx, 1, fail7, b"hx-boom");
            Ok(())
        });
    }
    fail7.set(true);
    raise7.set(true);
    grp_try(
        "grp7 reload",
        crate::plugin_transform_state::reload(&hx),
    );
    raise7.set(false);
    grp_show("grp7 hx", &hx);
    grp_show("grp7 hy", &hy);
    let raise7b = std::rc::Rc::new(std::cell::Cell::new(false));
    let cx = grp_mk_raise(b"CX", raise7b.clone());
    let fail7b = std::rc::Rc::new(std::cell::Cell::new(false));
    let g7b = crate::plugin_transform_state::group(std::rc::Rc::new(
        move |failure, thunk| {
            println!(
                "grp-report 7b state={} cause={}",
                hex(&failure.state),
                hex(&failure.cause)
            );
            grp_try("grp7b thunk", thunk());
            println!("grp-report 7b done");
            Ok(())
        },
    ));
    grp_with_add_fail(&g7b, &cx, 1, fail7b.clone(), b"cx-boom");
    fail7b.set(true);
    raise7b.set(true);
    grp_try(
        "grp7b reload",
        crate::plugin_transform_state::reload(&cx),
    );
    raise7b.set(false);
    grp_show("grp7b get", &cx);
    let d7 = grp_mk(b"D7");
    let fail7c = std::rc::Rc::new(std::cell::Cell::new(false));
    let g7c = crate::plugin_transform_state::group(std::rc::Rc::new(
        move |failure, thunk| {
            println!(
                "grp-report 7c state={} cause={}",
                hex(&failure.state),
                hex(&failure.cause)
            );
            thunk()?;
            Err(b"report-after-thunk".to_vec())
        },
    ));
    grp_with_add_fail(&g7c, &d7, 1, fail7c.clone(), b"d7-boom");
    fail7c.set(true);
    grp_try(
        "grp7c reload",
        crate::plugin_transform_state::reload(&d7),
    );
    grp_show("grp7c get", &d7);

    // 8. ungrouped before/after grouped failure
    let h = grp_mk(b"H");
    let runs = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let g8 = grp_group("8");
    {
        let runs = runs.clone();
        grp_must(crate::plugin_transform_state::transform(
            &h,
            std::rc::Rc::new(move |editor| {
                runs.set(runs.get() + 1);
                let cell = grp_cell(editor);
                cell.set(cell.get() + 1);
                Ok(())
            }),
        ));
    }
    grp_with(
        &g8,
        &h,
        std::rc::Rc::new(|editor| {
            let cell = grp_cell(editor);
            cell.set(cell.get() + 10);
            Err(b"h-boom".to_vec())
        }),
    );
    grp_show("grp8a", &h);
    println!("grp8a runs={}", runs.get());
    let h2 = grp_mk(b"H2");
    let fail8 = std::rc::Rc::new(std::cell::Cell::new(false));
    let runs8: std::rc::Rc<std::cell::RefCell<Vec<&'static str>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let g8b = grp_group("8b");
    {
        let runs8 = runs8.clone();
        let fail8 = fail8.clone();
        grp_with(
            &g8b,
            &h2,
            std::rc::Rc::new(move |editor| {
                runs8.borrow_mut().push("grouped");
                let cell = grp_cell(editor);
                cell.set(cell.get() + 10);
                if fail8.get() {
                    Err(b"h2-boom".to_vec())
                } else {
                    Ok(())
                }
            }),
        );
    }
    {
        let runs8 = runs8.clone();
        grp_must(crate::plugin_transform_state::transform(
            &h2,
            std::rc::Rc::new(move |editor| {
                runs8.borrow_mut().push("after");
                let cell = grp_cell(editor);
                cell.set(cell.get() + 100);
                Ok(())
            }),
        ));
    }
    runs8.borrow_mut().clear();
    fail8.set(true);
    grp_ignore(
        "grp8b reload-call",
        crate::plugin_transform_state::reload(&h2),
    );
    grp_show("grp8b", &h2);
    println!("grp8b runs={}", runs8.borrow().join(";"));
    let m8 = grp_mk(b"M8");
    let fail8c = std::rc::Rc::new(std::cell::Cell::new(false));
    let g8c = crate::plugin_transform_state::group(std::rc::Rc::new(
        move |failure, _thunk| {
            println!(
                "grp-report 8c state={} cause={}",
                hex(&failure.state),
                hex(&failure.cause)
            );
            Ok(())
        },
    ));
    grp_with_add_fail(&g8c, &m8, 10, fail8c.clone(), b"m8-boom");
    grp_add(&m8, 100);
    fail8c.set(true);
    grp_ignore(
        "grp8c reload-call",
        crate::plugin_transform_state::reload(&m8),
    );
    grp_show("grp8c", &m8);

    // 9. manual disable twice / empty group
    let reports9 = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let g9 = {
        let reports9 = reports9.clone();
        crate::plugin_transform_state::group(std::rc::Rc::new(
            move |failure, thunk| {
                reports9.set(reports9.get() + 1);
                grp_report("9").as_ref()(&failure, thunk)
            },
        ))
    };
    grp_disable_manual(&g9, b"s9", b"c9");
    grp_disable_manual(&g9, b"s9b", b"c9b");
    println!(
        "grp9 reports={} failed={}",
        reports9.get(),
        crate::plugin_transform_state::group_failed(&g9)
    );
    let i9 = grp_mk(b"I9");
    grp_with_add(&g9, &i9, 5);
    grp_show("grp9 failed-reg", &i9);

    // 10. report registers into same group + gets before thunk
    let j = grp_mk(b"J");
    let gjref: std::rc::Rc<
        std::cell::RefCell<Option<crate::plugin_transform_state::Group>>,
    > = std::rc::Rc::new(std::cell::RefCell::new(None));
    let gj = {
        let gjref = gjref.clone();
        let j = j.clone();
        crate::plugin_transform_state::group(std::rc::Rc::new(
            move |failure, thunk| {
                println!(
                    "grp-report 10 state={} cause={}",
                    hex(&failure.state),
                    hex(&failure.cause)
                );
                if let Some(g) = &*gjref.borrow() {
                    grp_with_add(g, &j, 50);
                }
                grp_show("grp10 report-get", &j);
                thunk()
            },
        ))
    };
    *gjref.borrow_mut() = Some(gj.clone());
    grp_with(
        &gj,
        &j,
        std::rc::Rc::new(|_editor| Err(b"j-boom".to_vec())),
    );
    grp_show("grp10", &j);

    // 11. batch failure; manual disable inside batch
    let k = grp_mk(b"K");
    let fail11 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g11 = grp_group("11");
    grp_with_add_fail(&g11, &k, 3, fail11.clone(), b"k-boom");
    fail11.set(true);
    {
        let k = k.clone();
        grp_ignore(
            "grp11 batch-call",
            crate::plugin_transform_state::batch(move || {
                grp_ignore(
                    "grp11 reload-call",
                    crate::plugin_transform_state::reload(&k),
                );
                grp_show("grp11 in-batch", &k);
                Ok(())
            }),
        );
    }
    grp_show("grp11", &k);
    let l11 = grp_mk(b"L11");
    let g11b = grp_group("11b");
    {
        let l11 = l11.clone();
        let _ = crate::plugin_transform_state::with_group(&g11b, move || {
            grp_add(&l11, 1);
            grp_add(&l11, 2);
            Ok(())
        });
    }
    {
        let l11 = l11.clone();
        let g11b = g11b.clone();
        grp_ignore(
            "grp11b batch-call",
            crate::plugin_transform_state::batch(move || {
                grp_disable_manual(&g11b, b"manual11b", b"c11b");
                println!(
                    "grp11b in-batch rev={}",
                    crate::plugin_transform_state::revision(&l11)
                );
                Ok(())
            }),
        );
    }
    grp_show("grp11b", &l11);

    // 12. shutdown-closed state
    let l = grp_mk(b"L");
    let g12 = grp_group("12");
    grp_with_add(&g12, &l, 4);
    {
        let l = l.clone();
        grp_ignore(
            "grp12 shutdown-call",
            crate::plugin_transform_state::shutdown(move || {
                crate::plugin_transform_state::reload(&l)
            }),
        );
    }
    grp_show("grp12 closed", &l);
    grp_disable_manual(&g12, b"manual12", b"c12");
    grp_show("grp12 disable", &l);
    grp_with_add(&g12, &l, 9);
    grp_show("grp12 failed-reg", &l);

    // 13. cause quoting
    let m = grp_mk(b"M");
    let g13 = grp_group("13");
    grp_with(
        &g13,
        &m,
        std::rc::Rc::new(|_editor| {
            Err(b"a\"b\\c\nd\te\x01\xff\x80".to_vec())
        }),
    );
    grp_show("grp13", &m);
    p("grp13 p-helper", b"quoted");

    // 14. self-dispose then raise grouped
    let n = grp_mk(b"N");
    let o = grp_mk(b"O");
    let fail14 = std::rc::Rc::new(std::cell::Cell::new(false));
    let dispose_self: std::rc::Rc<std::cell::RefCell<Option<GrpDispose>>> =
        std::rc::Rc::new(std::cell::RefCell::new(None));
    let g14 = grp_group("14");
    grp_with_add(&g14, &o, 10);
    {
        let dispose_slot = dispose_self.clone();
        let fail14 = fail14.clone();
        let dispose = grp_with(
            &g14,
            &n,
            std::rc::Rc::new(move |editor| {
                let cell = grp_cell(editor);
                cell.set(cell.get() + 1);
                if fail14.get() {
                    if let Some(dispose) =
                        dispose_slot.borrow_mut().as_mut()
                    {
                        let _ = dispose();
                    }
                    Err(b"n-boom".to_vec())
                } else {
                    Ok(())
                }
            }),
        );
        *dispose_self.borrow_mut() = Some(dispose);
    }
    fail14.set(true);
    grp_ignore(
        "grp14 reload-call",
        crate::plugin_transform_state::reload(&n),
    );
    grp_show("grp14 n", &n);
    grp_show("grp14 o", &o);

    // 15. anonymous / no listener
    let anon = grp_mk_quiet(None);
    let g15 = grp_group("15");
    grp_with(
        &g15,
        &anon,
        std::rc::Rc::new(|_editor| Err(b"anon-boom".to_vec())),
    );
    println!(
        "grp15 rev={} failed={}",
        crate::plugin_transform_state::revision(&anon),
        crate::plugin_transform_state::group_failed(&g15)
    );
    grp_show("grp15 get", &anon);
    let k15 = grp_mk_quiet(Some(b"K15"));
    let g15b = grp_group("15b");
    grp_add(&k15, 3);
    grp_with(
        &g15b,
        &k15,
        std::rc::Rc::new(|_editor| Err(b"k15-boom".to_vec())),
    );
    println!(
        "grp15b rev={} failed={}",
        crate::plugin_transform_state::revision(&k15),
        crate::plugin_transform_state::group_failed(&g15b)
    );
    grp_show("grp15b get", &k15);

    // 16. registration during apply inherits current group
    let p16 = grp_mk(b"P16");
    let once = std::rc::Rc::new(std::cell::Cell::new(false));
    let g16 = grp_group("16");
    {
        let p16 = p16.clone();
        let once = once.clone();
        let _ = crate::plugin_transform_state::with_group(&g16, move || {
            let p16_inner = p16.clone();
            grp_must(crate::plugin_transform_state::transform(
                &p16,
                std::rc::Rc::new(move |editor| {
                    let cell = grp_cell(editor);
                    cell.set(cell.get() + 1);
                    if !once.get() {
                        once.set(true);
                        grp_add(&p16_inner, 100);
                    }
                    Ok(())
                }),
            ));
            Ok(())
        });
    }
    grp_show("grp16", &p16);
    grp_disable_manual(&g16, b"manual16", b"c16");
    grp_show("grp16 disable", &p16);

    // 17. three owners regs A B C A: notify order
    let ea = grp_mk(b"EA");
    let eb = grp_mk(b"EB");
    let ec = grp_mk(b"EC");
    let g17 = grp_group("17");
    {
        let ea = ea.clone();
        let eb = eb.clone();
        let ec = ec.clone();
        let _ = crate::plugin_transform_state::with_group(&g17, move || {
            grp_add(&ea, 1);
            grp_add(&eb, 10);
            grp_add(&ec, 100);
            grp_add(&ea, 2);
            Ok(())
        });
    }
    grp_disable_manual(&g17, b"manual17", b"c17");
    grp_show("grp17 ea", &ea);
    grp_show("grp17 eb", &eb);
    grp_show("grp17 ec", &ec);

    // 18. two groups, same state
    let f18 = grp_mk(b"F18");
    let fail18 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g18a = grp_group("18a");
    let g18b = grp_group("18b");
    grp_with_add_fail(&g18a, &f18, 1, fail18.clone(), b"f18-boom");
    grp_with_add(&g18b, &f18, 10);
    fail18.set(true);
    grp_ignore(
        "grp18 reload-call",
        crate::plugin_transform_state::reload(&f18),
    );
    grp_show("grp18", &f18);
    println!(
        "grp18 failed-a={} failed-b={}",
        crate::plugin_transform_state::group_failed(&g18a),
        crate::plugin_transform_state::group_failed(&g18b)
    );
    grp_disable_manual(&g18b, b"manual18b", b"c18b");
    grp_show("grp18 disable-b", &f18);

    // 19. dispose ungrouped triggers grouped failure
    let h19 = grp_mk(b"H19");
    let fail19 = std::rc::Rc::new(std::cell::Cell::new(false));
    let g19 = grp_group("19");
    let mut dispose19 = grp_add(&h19, 100);
    grp_with_add_fail(&g19, &h19, 1, fail19.clone(), b"h19-boom");
    fail19.set(true);
    grp_ignore("grp19 dispose-call", dispose19());
    grp_show("grp19", &h19);

    // 20. manual disable inside transform during apply
    let i20 = grp_mk(b"I20");
    let g20 = grp_group("20");
    let once20 = std::rc::Rc::new(std::cell::Cell::new(false));
    {
        let g20_inner = g20.clone();
        let once20 = once20.clone();
        grp_with(
            &g20,
            &i20,
            std::rc::Rc::new(move |editor| {
                let cell = grp_cell(editor);
                cell.set(cell.get() + 1);
                if !once20.get() {
                    once20.set(true);
                    grp_disable_manual(&g20_inner, b"inside20", b"c20");
                }
                Ok(())
            }),
        );
    }
    grp_show("grp20", &i20);
    println!(
        "grp20 failed={}",
        crate::plugin_transform_state::group_failed(&g20)
    );
}

// Differential scenario: background_jobs (slice 23).
// Mirror of background_jobs_oracle.inc, line for line.
// Assumes main23 declares pub mod background_jobs (and
// pub mod json, which background_jobs itself needs) and
// provides p/pi/pb/hex. One registry for the whole
// scenario so the auto-id counter persists across
// bj_reset exactly as the oracle global does; the clock
// is a fake Cell the hint scenario advances where the
// oracle sleeps. Watch is driven with watch_step where
// the oracle thread polls.
fn bj_join(bj_parts: &[Vec<u8>]) -> Vec<u8> {
    if bj_parts.is_empty() {
        return Vec::from(b"[]" as &[u8]);
    }
    let mut bj_out = Vec::new();
    for (bj_i, bj_part) in bj_parts.iter().enumerate() {
        if bj_i > 0 {
            bj_out.push(b',');
        }
        bj_out.extend_from_slice(bj_part);
    }
    bj_out
}
fn bj_ids(bj_jobs: &[crate::background_jobs::Job]) -> Vec<u8> {
    let bj_parts: Vec<Vec<u8>> = bj_jobs
        .iter()
        .map(|bj_j| crate::background_jobs::job_id(bj_j))
        .collect();
    bj_join(&bj_parts)
}
fn bj_pairs(bj_ps: &[(Vec<u8>, Vec<u8>)]) -> Vec<u8> {
    let bj_parts: Vec<Vec<u8>> = bj_ps
        .iter()
        .map(|(bj_t, bj_ti)| {
            let mut bj_part = bj_t.clone();
            bj_part.push(b':');
            bj_part.extend_from_slice(bj_ti);
            bj_part
        })
        .collect();
    bj_join(&bj_parts)
}
fn bj_outcome(
    bj_o: crate::background_jobs::CancelOutcome,
) -> &'static [u8] {
    match bj_o {
        crate::background_jobs::CancelOutcome::CancelledNow => {
            b"cancelled_now"
        }
        crate::background_jobs::CancelOutcome::AlreadyFinished => {
            b"already_finished"
        }
        crate::background_jobs::CancelOutcome::Missing => b"missing",
    }
}
fn bj_reset(bj_reg: &crate::background_jobs::Registry) {
    crate::background_jobs::clear(bj_reg);
    crate::background_jobs::set_updated_hook(bj_reg, None);
    crate::background_jobs::set_notify_hook(bj_reg, None);
}
fn bj_params(
    bj_session: &[u8],
    bj_kind: crate::background_jobs::Kind,
    bj_id: Option<&[u8]>,
) -> crate::background_jobs::RegisterParams {
    let mut bj_p = crate::background_jobs::register_params(bj_session, bj_kind);
    bj_p.id = bj_id.map(|bj_s| Vec::from(bj_s));
    bj_p
}
fn bj_drive(
    bj_w: &crate::background_jobs::Watch,
) -> crate::background_jobs::WatchStep {
    let mut bj_step = crate::background_jobs::watch_step(bj_w);
    let mut bj_n = 0;
    while bj_step == crate::background_jobs::WatchStep::Waiting && bj_n < 20 {
        bj_step = crate::background_jobs::watch_step(bj_w);
        bj_n += 1;
    }
    bj_step
}
fn bj_log_hook(
    bj_log: &std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>>,
) -> crate::background_jobs::Hook {
    let bj_log = bj_log.clone();
    std::rc::Rc::new(move |bj_j: &crate::background_jobs::Job| {
        bj_log
            .borrow_mut()
            .push(crate::background_jobs::job_id(bj_j));
        Ok(())
    })
}

fn bj_probe() {
    let bj_now = std::rc::Rc::new(std::cell::Cell::new(1000.0f64));
    let bj_clock_now = bj_now.clone();
    let bj_reg = crate::background_jobs::make(std::rc::Rc::new(move || {
        bj_clock_now.get()
    }));

    p("bj.kind.shell", crate::background_jobs::kind_to_string(crate::background_jobs::Kind::Shell));
    p("bj.kind.image", crate::background_jobs::kind_to_string(crate::background_jobs::Kind::Image));
    p("bj.kind.video", crate::background_jobs::kind_to_string(crate::background_jobs::Kind::Video));
    p("bj.status.running", crate::background_jobs::status_to_string(crate::background_jobs::Status::Running));
    p("bj.status.completed", crate::background_jobs::status_to_string(crate::background_jobs::Status::Completed));
    p("bj.status.error", crate::background_jobs::status_to_string(crate::background_jobs::Status::ErrorStatus));
    p("bj.status.cancelled", crate::background_jobs::status_to_string(crate::background_jobs::Status::Cancelled));

    // register: auto ids, shared counter, explicit no bump
    bj_reset(&bj_reg);
    let bj_a = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, None));
    let bj_b = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Image, None));
    let bj_c = crate::background_jobs::register(&bj_reg, bj_params(b"s2", crate::background_jobs::Kind::Video, Some(b"mine")));
    let bj_d = crate::background_jobs::register(&bj_reg, bj_params(b"s2", crate::background_jobs::Kind::Shell, None));
    p("bj.reg.auto1", &crate::background_jobs::job_id(&bj_a));
    p("bj.reg.auto2", &crate::background_jobs::job_id(&bj_b));
    p("bj.reg.explicit", &crate::background_jobs::job_id(&bj_c));
    p("bj.reg.auto3", &crate::background_jobs::job_id(&bj_d));
    pi("bj.reg.counter", crate::background_jobs::counter(&bj_reg));
    p("bj.reg.status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_a)));
    let mut bj_body_bracket = Vec::from(b"[" as &[u8]);
    bj_body_bracket.extend_from_slice(&crate::background_jobs::job_body(&bj_a));
    bj_body_bracket.push(b']');
    p("bj.reg.body", &bj_body_bracket);
    pb("bj.reg.quiet", crate::background_jobs::job_quiet_cancelled(&bj_a));
    pb("bj.reg.claimed", crate::background_jobs::job_claimed(&bj_a));
    pb("bj.reg.completed-none", crate::background_jobs::job_completed_at(&bj_a).is_none());
    pb("bj.reg.started-pos", crate::background_jobs::job_started_at(&bj_a) > 0.0);
    pb("bj.reg.command-none", crate::background_jobs::job_command(&bj_a).is_none());
    pb("bj.reg.metadata-empty", crate::background_jobs::job_notice_metadata(&bj_a).borrow().is_empty());
    p("bj.reg.list-s1", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    p("bj.reg.list-s2", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s2")));
    p("bj.reg.list-empty", &bj_ids(&crate::background_jobs::list(&bj_reg, b"nope")));
    pb("bj.reg.find-none", crate::background_jobs::find(&bj_reg, b"s1", b"nope").is_none());
    pb("bj.reg.find-wrong-session", crate::background_jobs::find(&bj_reg, b"s2", &crate::background_jobs::job_id(&bj_a)).is_none());

    // explicit fields + shared notice_metadata
    bj_reset(&bj_reg);
    let bj_meta: crate::background_jobs::NoticeMetadata =
        std::rc::Rc::new(std::cell::RefCell::new(vec![(
            Vec::from(b"truncated" as &[u8]),
            crate::json::Json::Bool(true),
        )]));
    let mut bj_ep = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"e1"));
    bj_ep.command = Some(Vec::from(b"ls -la" as &[u8]));
    bj_ep.path = Some(Vec::from(b"/tmp/x" as &[u8]));
    bj_ep.model = Some(Vec::from(b"m1" as &[u8]));
    bj_ep.notice_metadata = Some(bj_meta.clone());
    let bj_e = crate::background_jobs::register(&bj_reg, bj_ep);
    let mut bj_fp = bj_params(b"s1", crate::background_jobs::Kind::Image, Some(b"f1"));
    bj_fp.notice_metadata = Some(bj_meta.clone());
    let bj_f = crate::background_jobs::register(&bj_reg, bj_fp);
    p("bj.fields.command", &crate::background_jobs::job_command(&bj_e).unwrap_or_else(|| Vec::from(b"-" as &[u8])));
    p("bj.fields.path", &crate::background_jobs::job_path(&bj_e).unwrap_or_else(|| Vec::from(b"-" as &[u8])));
    p("bj.fields.model", &crate::background_jobs::job_model(&bj_e).unwrap_or_else(|| Vec::from(b"-" as &[u8])));
    pb("bj.fields.meta-shared", std::rc::Rc::ptr_eq(
        &crate::background_jobs::job_notice_metadata(&bj_e),
        &crate::background_jobs::job_notice_metadata(&bj_f),
    ));
    bj_meta.borrow_mut().insert(0, (
        Vec::from(b"exit" as &[u8]),
        crate::json::Json::Number(Vec::from(b"3" as &[u8])),
    ));
    pi("bj.fields.meta-len", crate::background_jobs::job_notice_metadata(&bj_e).borrow().len() as i64);
    let bj_g = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Video, Some(b"g1")));
    pb("bj.fields.meta-fresh", !std::rc::Rc::ptr_eq(
        &crate::background_jobs::job_notice_metadata(&bj_g), &bj_meta));

    // duplicate id replaces across sessions; auto collides
    bj_reset(&bj_reg);
    let bj_upd: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let _bj_x1 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"dup")));
    let _bj_y = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"other")));
    let bj_x2 = crate::background_jobs::register(&bj_reg, bj_params(b"s2", crate::background_jobs::Kind::Image, Some(b"dup")));
    p("bj.dup.list-s1", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    p("bj.dup.list-s2", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s2")));
    p("bj.dup.all", &bj_ids(&crate::background_jobs::all_jobs(&bj_reg)));
    pb("bj.dup.find-is-new", match crate::background_jobs::find(&bj_reg, b"s2", b"dup") {
        Some(bj_j) => crate::background_jobs::same_job(&bj_j, &bj_x2),
        None => false,
    });
    bj_reset(&bj_reg);
    let bj_coll = Vec::from(format!("job_shell_{}", crate::background_jobs::counter(&bj_reg) + 1).as_bytes());
    let _bj_pre = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Video, Some(&bj_coll)));
    let bj_auto = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, None));
    p("bj.dup.collide-id", &crate::background_jobs::job_id(&bj_auto));
    p("bj.dup.collide-list", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    pb("bj.dup.collide-kind", crate::background_jobs::job_kind(&bj_auto) == crate::background_jobs::Kind::Shell);

    // refresh: poll settles / raises / returns Running
    bj_reset(&bj_reg);
    let bj_polls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_polls_c = bj_polls.clone();
    let mut bj_r1p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"r1"));
    bj_r1p.poll = Some(std::rc::Rc::new(move || {
        bj_polls_c.set(bj_polls_c.get() + 1);
        if bj_polls_c.get() < 3 {
            Ok(None)
        } else {
            Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"done" as &[u8]))))
        }
    }));
    let bj_r1 = crate::background_jobs::register(&bj_reg, bj_r1p);
    crate::background_jobs::refresh(&bj_reg, &bj_r1);
    p("bj.refresh.1-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_r1)));
    crate::background_jobs::refresh(&bj_reg, &bj_r1);
    pi("bj.refresh.polls2", bj_polls.get());
    crate::background_jobs::refresh(&bj_reg, &bj_r1);
    p("bj.refresh.3-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_r1)));
    p("bj.refresh.3-body", &crate::background_jobs::job_body(&bj_r1));
    pb("bj.refresh.completed-some", crate::background_jobs::job_completed_at(&bj_r1).is_some());
    pb("bj.refresh.completed-ge-started", match crate::background_jobs::job_completed_at(&bj_r1) {
        Some(bj_t) => bj_t >= crate::background_jobs::job_started_at(&bj_r1),
        None => false,
    });
    crate::background_jobs::refresh(&bj_reg, &bj_r1);
    pi("bj.refresh.no-repoll", bj_polls.get());
    let mut bj_boomp = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"boom"));
    bj_boomp.poll = Some(std::rc::Rc::new(|| Err(Vec::from(b"poll-boom" as &[u8]))));
    let bj_boom = crate::background_jobs::register(&bj_reg, bj_boomp);
    crate::background_jobs::refresh(&bj_reg, &bj_boom);
    p("bj.refresh.exc-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_boom)));
    pb("bj.refresh.exc-completed-none", crate::background_jobs::job_completed_at(&bj_boom).is_none());
    let bj_run_polls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_run_polls_c = bj_run_polls.clone();
    let mut bj_rpp = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"rp"));
    bj_rpp.poll = Some(std::rc::Rc::new(move || {
        bj_run_polls_c.set(bj_run_polls_c.get() + 1);
        Ok(Some((
            crate::background_jobs::Status::Running,
            Vec::from(format!("partial{}", bj_run_polls_c.get()).as_bytes()),
        )))
    }));
    let bj_rp = crate::background_jobs::register(&bj_reg, bj_rpp);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    crate::background_jobs::refresh(&bj_reg, &bj_rp);
    p("bj.refresh.running-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_rp)));
    p("bj.refresh.running-body", &crate::background_jobs::job_body(&bj_rp));
    pb("bj.refresh.running-completed", crate::background_jobs::job_completed_at(&bj_rp).is_some());
    p("bj.refresh.running-notified", &bj_join(&bj_upd.borrow()));
    crate::background_jobs::refresh(&bj_reg, &bj_rp);
    p("bj.refresh.running-body2", &crate::background_jobs::job_body(&bj_rp));
    pi("bj.refresh.running-polls", bj_run_polls.get());
    bj_reset(&bj_reg);
    let bj_order: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let bj_mk = |bj_id: &'static [u8]| {
        let bj_order = bj_order.clone();
        let mut bj_p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(bj_id));
        bj_p.poll = Some(std::rc::Rc::new(move || {
            bj_order.borrow_mut().push(Vec::from(bj_id));
            Ok(None)
        }));
        crate::background_jobs::register(&bj_reg, bj_p)
    };
    let _bj_o1 = bj_mk(b"o1");
    let _bj_o2 = bj_mk(b"o2");
    let _bj_o3 = bj_mk(b"o3");
    p("bj.refresh.list-order", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    p("bj.refresh.poll-order", &bj_join(&bj_order.borrow()));
    bj_order.borrow_mut().clear();
    let _bj_found = crate::background_jobs::find(&bj_reg, b"s1", b"o1");
    p("bj.refresh.find-poll-order", &bj_join(&bj_order.borrow()));
    bj_order.borrow_mut().clear();
    let _bj_missing = crate::background_jobs::find(&bj_reg, b"s1", b"missing");
    pi("bj.refresh.find-missing-polls", bj_order.borrow().len() as i64);

    // settle state machine
    bj_reset(&bj_reg);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let bj_s1 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"s1")));
    crate::background_jobs::settle(&bj_reg, &bj_s1, crate::background_jobs::Status::ErrorStatus, b"bad");
    p("bj.settle.status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_s1)));
    p("bj.settle.body", &crate::background_jobs::job_body(&bj_s1));
    crate::background_jobs::settle(&bj_reg, &bj_s1, crate::background_jobs::Status::Completed, b"later");
    p("bj.settle.again-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_s1)));
    p("bj.settle.again-body", &crate::background_jobs::job_body(&bj_s1));
    p("bj.settle.notified", &bj_join(&bj_upd.borrow()));
    let bj_s2 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"s2")));
    crate::background_jobs::settle(&bj_reg, &bj_s2, crate::background_jobs::Status::Running, b"wip");
    p("bj.settle.running-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_s2)));
    p("bj.settle.running-body", &crate::background_jobs::job_body(&bj_s2));
    pb("bj.settle.running-completed", crate::background_jobs::job_completed_at(&bj_s2).is_some());
    crate::background_jobs::settle(&bj_reg, &bj_s2, crate::background_jobs::Status::Completed, b"fin");
    p("bj.settle.running-then-done", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_s2)));
    let bj_s3 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"s3")));
    crate::background_jobs::settle(&bj_reg, &bj_s3, crate::background_jobs::Status::Cancelled, b"cx");
    pb("bj.settle.cancelled-not-quiet", !crate::background_jobs::job_quiet_cancelled(&bj_s3));
    p("bj.settle.claimable", &bj_ids(&crate::background_jobs::claimable(&bj_reg, b"s1")));

    // cancel outcomes
    bj_reset(&bj_reg);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let bj_cancels = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_cancels_c = bj_cancels.clone();
    let mut bj_c1p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"c1"));
    bj_c1p.cancel = Some(std::rc::Rc::new(move || {
        bj_cancels_c.set(bj_cancels_c.get() + 1);
        Ok(())
    }));
    let bj_c1 = crate::background_jobs::register(&bj_reg, bj_c1p);
    crate::background_jobs::settle(&bj_reg, &bj_c1, crate::background_jobs::Status::Running, b"keepme");
    bj_upd.borrow_mut().clear();
    p("bj.cancel.outcome", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c1")));
    pi("bj.cancel.callbacks", bj_cancels.get());
    p("bj.cancel.status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_c1)));
    pb("bj.cancel.quiet", crate::background_jobs::job_quiet_cancelled(&bj_c1));
    p("bj.cancel.body-kept", &crate::background_jobs::job_body(&bj_c1));
    pb("bj.cancel.completed", crate::background_jobs::job_completed_at(&bj_c1).is_some());
    p("bj.cancel.notified", &bj_join(&bj_upd.borrow()));
    p("bj.cancel.again", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c1")));
    pi("bj.cancel.callbacks-again", bj_cancels.get());
    p("bj.cancel.unknown", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"nope")));
    let bj_cancels_c = bj_cancels.clone();
    let mut bj_c2p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"c2"));
    bj_c2p.cancel = Some(std::rc::Rc::new(move || {
        bj_cancels_c.set(bj_cancels_c.get() + 1);
        Ok(())
    }));
    let bj_c2 = crate::background_jobs::register(&bj_reg, bj_c2p);
    crate::background_jobs::settle(&bj_reg, &bj_c2, crate::background_jobs::Status::Completed, b"done");
    p("bj.cancel.finished", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c2")));
    pb("bj.cancel.finished-not-quiet", !crate::background_jobs::job_quiet_cancelled(&bj_c2));
    pi("bj.cancel.finished-callbacks", bj_cancels.get());
    let bj_cancels_c = bj_cancels.clone();
    let mut bj_c3p = bj_params(b"s2", crate::background_jobs::Kind::Shell, Some(b"c3"));
    bj_c3p.cancel = Some(std::rc::Rc::new(move || {
        bj_cancels_c.set(bj_cancels_c.get() + 1);
        Ok(())
    }));
    let bj_c3 = crate::background_jobs::register(&bj_reg, bj_c3p);
    p("bj.cancel.wrong-session", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c3")));
    p("bj.cancel.wrong-session-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_c3)));
    let mut bj_c4p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"c4"));
    bj_c4p.cancel = Some(std::rc::Rc::new(|| Err(Vec::from(b"cancel-boom" as &[u8]))));
    let bj_c4 = crate::background_jobs::register(&bj_reg, bj_c4p);
    p("bj.cancel.raising", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c4")));
    p("bj.cancel.raising-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_c4)));
    pb("bj.cancel.raising-quiet", crate::background_jobs::job_quiet_cancelled(&bj_c4));
    let bj_c5cancels = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_c5cancels_c = bj_c5cancels.clone();
    let mut bj_c5p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"c5"));
    bj_c5p.cancel = Some(std::rc::Rc::new(move || {
        bj_c5cancels_c.set(bj_c5cancels_c.get() + 1);
        Ok(())
    }));
    bj_c5p.poll = Some(std::rc::Rc::new(|| {
        Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"polled" as &[u8]))))
    }));
    let bj_c5 = crate::background_jobs::register(&bj_reg, bj_c5p);
    p("bj.cancel.poll-settles-first", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c5")));
    pi("bj.cancel.poll-settles-callbacks", bj_c5cancels.get());
    p("bj.cancel.poll-settles-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_c5)));
    pb("bj.cancel.poll-settles-not-quiet", !crate::background_jobs::job_quiet_cancelled(&bj_c5));
    bj_reset(&bj_reg);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let bj_c6ref: std::rc::Rc<std::cell::RefCell<Option<crate::background_jobs::Job>>> =
        std::rc::Rc::new(std::cell::RefCell::new(None));
    let bj_c6ref_c = bj_c6ref.clone();
    let bj_reg_c = bj_reg.clone();
    let mut bj_c6p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"c6"));
    bj_c6p.cancel = Some(std::rc::Rc::new(move || {
        if let Some(bj_j) = bj_c6ref_c.borrow().as_ref() {
            crate::background_jobs::settle(&bj_reg_c, bj_j, crate::background_jobs::Status::Completed, b"inner");
        }
        Ok(())
    }));
    let bj_c6 = crate::background_jobs::register(&bj_reg, bj_c6p);
    *bj_c6ref.borrow_mut() = Some(bj_c6.clone());
    bj_upd.borrow_mut().clear();
    p("bj.cancel.reenter-outcome", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"c6")));
    p("bj.cancel.reenter-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_c6)));
    pb("bj.cancel.reenter-quiet", crate::background_jobs::job_quiet_cancelled(&bj_c6));
    p("bj.cancel.reenter-body", &crate::background_jobs::job_body(&bj_c6));
    p("bj.cancel.reenter-notified", &bj_join(&bj_upd.borrow()));

    // claimable / claim
    bj_reset(&bj_reg);
    let bj_k1 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"k1")));
    let _bj_k2 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"k2")));
    let bj_k3 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"k3")));
    let _bj_k4 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"k4")));
    crate::background_jobs::settle(&bj_reg, &bj_k1, crate::background_jobs::Status::Completed, b"1");
    let _ = crate::background_jobs::cancel(&bj_reg, b"s1", b"k2");
    crate::background_jobs::settle(&bj_reg, &bj_k3, crate::background_jobs::Status::ErrorStatus, b"3");
    p("bj.claimable.list", &bj_ids(&crate::background_jobs::claimable(&bj_reg, b"s1")));
    crate::background_jobs::claim(&bj_k1);
    p("bj.claimable.after-claim", &bj_ids(&crate::background_jobs::claimable(&bj_reg, b"s1")));
    crate::background_jobs::claim(&bj_k1);
    pb("bj.claim.idempotent", crate::background_jobs::job_claimed(&bj_k1));
    let bj_k5 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"k5")));
    crate::background_jobs::claim(&bj_k5);
    crate::background_jobs::settle(&bj_reg, &bj_k5, crate::background_jobs::Status::Completed, b"5");
    p("bj.claimable.claimed-running", &bj_ids(&crate::background_jobs::claimable(&bj_reg, b"s1")));

    // updated hook raising swallowed; unset; re-enter
    bj_reset(&bj_reg);
    crate::background_jobs::set_updated_hook(&bj_reg, Some(std::rc::Rc::new(
        |_bj_j: &crate::background_jobs::Job| Err(Vec::from(b"hook-boom" as &[u8])),
    )));
    let bj_h1 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"h1")));
    p("bj.hook.register-survives", &crate::background_jobs::job_id(&bj_h1));
    crate::background_jobs::settle(&bj_reg, &bj_h1, crate::background_jobs::Status::Completed, b"x");
    p("bj.hook.settle-survives", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_h1)));
    let mut bj_h2p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"h2"));
    bj_h2p.poll = Some(std::rc::Rc::new(|| {
        Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"p" as &[u8]))))
    }));
    let bj_h2 = crate::background_jobs::register(&bj_reg, bj_h2p);
    crate::background_jobs::refresh(&bj_reg, &bj_h2);
    p("bj.hook.refresh-survives", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_h2)));
    let _bj_h3 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"h3")));
    p("bj.hook.cancel-survives", bj_outcome(crate::background_jobs::cancel(&bj_reg, b"s1", b"h3")));
    let _bj_h4 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"h4")));
    crate::background_jobs::settle_by_id(&bj_reg, b"h4", crate::background_jobs::Status::Completed, b"y");
    p("bj.hook.settle-by-id-survives", match crate::background_jobs::find(&bj_reg, b"s1", b"h4") {
        Some(bj_j) => crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_j)),
        None => b"gone",
    });
    bj_reset(&bj_reg);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let _bj_u1 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"u1")));
    crate::background_jobs::set_updated_hook(&bj_reg, None);
    let _bj_u2 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"u2")));
    p("bj.hook.unset", &bj_join(&bj_upd.borrow()));
    bj_reset(&bj_reg);
    let bj_depth = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_depth_c = bj_depth.clone();
    let bj_reg_c = bj_reg.clone();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(std::rc::Rc::new(
        move |bj_j: &crate::background_jobs::Job| {
            if crate::background_jobs::job_id(bj_j).as_slice() == b"outer"
                && bj_depth_c.get() == 0
            {
                bj_depth_c.set(bj_depth_c.get() + 1);
                let _ = crate::background_jobs::register(
                    &bj_reg_c,
                    bj_params(b"s1", crate::background_jobs::Kind::Image, Some(b"inner")),
                );
            }
            Ok(())
        },
    )));
    let _bj_outer = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"outer")));
    p("bj.hook.reenter-list", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    bj_reset(&bj_reg);
    let bj_seen: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let bj_seen_c = bj_seen.clone();
    let bj_reg_c = bj_reg.clone();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(std::rc::Rc::new(
        move |bj_j: &crate::background_jobs::Job| {
            let mut bj_entry = crate::background_jobs::job_id(bj_j);
            bj_entry.push(b'=');
            bj_entry.extend_from_slice(crate::background_jobs::status_to_string(
                crate::background_jobs::job_status(bj_j),
            ));
            if crate::background_jobs::job_quiet_cancelled(bj_j) {
                bj_entry.extend_from_slice(b"/quiet");
            }
            let bj_listed = crate::background_jobs::list(
                &bj_reg_c,
                &crate::background_jobs::job_session_id(bj_j),
            )
            .iter()
            .any(|bj_x| crate::background_jobs::same_job(bj_x, bj_j));
            bj_entry.extend_from_slice(if bj_listed { b"/listed" } else { b"/unlisted" });
            bj_seen_c.borrow_mut().push(bj_entry);
            Ok(())
        },
    )));
    let bj_hv = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"hv")));
    crate::background_jobs::settle(&bj_reg, &bj_hv, crate::background_jobs::Status::Completed, b"x");
    let _bj_hv2 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"hv2")));
    let _ = crate::background_jobs::cancel(&bj_reg, b"s1", b"hv2");
    p("bj.hook.observes", &bj_join(&bj_seen.borrow()));

    // poll re-entering
    bj_reset(&bj_reg);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let bj_p1ref: std::rc::Rc<std::cell::RefCell<Option<crate::background_jobs::Job>>> =
        std::rc::Rc::new(std::cell::RefCell::new(None));
    let bj_p1ref_c = bj_p1ref.clone();
    let bj_reg_c = bj_reg.clone();
    let mut bj_p1p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"p1"));
    bj_p1p.poll = Some(std::rc::Rc::new(move || {
        if let Some(bj_j) = bj_p1ref_c.borrow().as_ref() {
            crate::background_jobs::settle(&bj_reg_c, bj_j, crate::background_jobs::Status::Completed, b"self");
        }
        Ok(Some((crate::background_jobs::Status::ErrorStatus, Vec::from(b"poll-result" as &[u8]))))
    }));
    let bj_p1 = crate::background_jobs::register(&bj_reg, bj_p1p);
    *bj_p1ref.borrow_mut() = Some(bj_p1.clone());
    bj_upd.borrow_mut().clear();
    crate::background_jobs::refresh(&bj_reg, &bj_p1);
    p("bj.poll.reenter-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_p1)));
    p("bj.poll.reenter-body", &crate::background_jobs::job_body(&bj_p1));
    p("bj.poll.reenter-notified", &bj_join(&bj_upd.borrow()));
    bj_reset(&bj_reg);
    let bj_reg_c = bj_reg.clone();
    let mut bj_p2p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"p2"));
    bj_p2p.poll = Some(std::rc::Rc::new(move || {
        let _ = crate::background_jobs::register(
            &bj_reg_c,
            bj_params(b"s1", crate::background_jobs::Kind::Image, Some(b"p2")),
        );
        Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"old" as &[u8]))))
    }));
    let bj_p2 = crate::background_jobs::register(&bj_reg, bj_p2p);
    crate::background_jobs::refresh(&bj_reg, &bj_p2);
    p("bj.poll.replace-old-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_p2)));
    p("bj.poll.replace-list", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    pb("bj.poll.replace-listed-running", match crate::background_jobs::find(&bj_reg, b"s1", b"p2") {
        Some(bj_j) => crate::background_jobs::job_status(&bj_j)
            == crate::background_jobs::Status::Running
            && !crate::background_jobs::same_job(&bj_j, &bj_p2),
        None => false,
    });
    bj_reset(&bj_reg);
    let bj_cleared = std::rc::Rc::new(std::cell::Cell::new(false));
    let bj_mkc = |bj_id: &'static [u8]| {
        let bj_cleared = bj_cleared.clone();
        let bj_reg_c = bj_reg.clone();
        let mut bj_p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(bj_id));
        bj_p.poll = Some(std::rc::Rc::new(move || {
            if !bj_cleared.get() {
                bj_cleared.set(true);
                crate::background_jobs::clear(&bj_reg_c);
            }
            Ok(Some((crate::background_jobs::Status::Completed, Vec::from(bj_id))))
        }));
        crate::background_jobs::register(&bj_reg, bj_p)
    };
    let _bj_q1 = bj_mkc(b"q1");
    let _bj_q2 = bj_mkc(b"q2");
    let bj_qlisted = crate::background_jobs::list(&bj_reg, b"s1");
    p("bj.poll.clear-list-result", &bj_ids(&bj_qlisted));
    let bj_qstatuses: Vec<Vec<u8>> = bj_qlisted
        .iter()
        .map(|bj_j| Vec::from(crate::background_jobs::status_to_string(
            crate::background_jobs::job_status(bj_j),
        )))
        .collect();
    p("bj.poll.clear-list-statuses", &bj_join(&bj_qstatuses));
    p("bj.poll.clear-registry", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));

    // clear keeps counter / blocking / hooks
    bj_reset(&bj_reg);
    let bj_flag0 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"blk0", b"shell", b"t0");
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let bj_before = crate::background_jobs::counter(&bj_reg);
    let _bj_pre2 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, None));
    let bj_old = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"old")));
    crate::background_jobs::clear(&bj_reg);
    p("bj.clear.list", &bj_ids(&crate::background_jobs::list(&bj_reg, b"s1")));
    pi("bj.clear.counter-kept", crate::background_jobs::counter(&bj_reg) - bj_before);
    let bj_post = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, None));
    p("bj.clear.auto-continues", &crate::background_jobs::job_id(&bj_post));
    crate::background_jobs::settle(&bj_reg, &bj_old, crate::background_jobs::Status::Completed, b"ghost");
    p("bj.clear.old-settles", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_old)));
    p("bj.clear.hook-still-fires", &bj_join(&bj_upd.borrow()));
    p("bj.clear.blocking-survives", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s1")));
    pb("bj.clear.blocking-flag", bj_flag0.get());
    crate::background_jobs::unregister_blocking(&bj_reg, b"blk0");

    // settle_by_id
    bj_reset(&bj_reg);
    bj_upd.borrow_mut().clear();
    crate::background_jobs::set_updated_hook(&bj_reg, Some(bj_log_hook(&bj_upd)));
    let bj_d1 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"d1")));
    let bj_d2 = crate::background_jobs::register(&bj_reg, bj_params(b"s2", crate::background_jobs::Kind::Shell, Some(b"d2")));
    crate::background_jobs::settle_by_id(&bj_reg, b"d2", crate::background_jobs::Status::ErrorStatus, b"e2");
    p("bj.byid.cross-session", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_d2)));
    crate::background_jobs::settle_by_id(&bj_reg, b"d2", crate::background_jobs::Status::Completed, b"again");
    p("bj.byid.settled-noop", &crate::background_jobs::job_body(&bj_d2));
    crate::background_jobs::settle_by_id(&bj_reg, b"nope", crate::background_jobs::Status::Completed, b"x");
    p("bj.byid.unknown-noop", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_d1)));
    p("bj.byid.notified", &bj_join(&bj_upd.borrow()));
    let bj_dpolls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_dpolls_c = bj_dpolls.clone();
    let mut bj_d3p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"d3"));
    bj_d3p.poll = Some(std::rc::Rc::new(move || {
        bj_dpolls_c.set(bj_dpolls_c.get() + 1);
        Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"p" as &[u8]))))
    }));
    let _bj_d3 = crate::background_jobs::register(&bj_reg, bj_d3p);
    crate::background_jobs::settle_by_id(&bj_reg, b"d3", crate::background_jobs::Status::Cancelled, b"cx");
    pi("bj.byid.no-poll", bj_dpolls.get());

    // all_running / all_jobs
    bj_reset(&bj_reg);
    let bj_aorder: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let bj_mka = |bj_sess: &'static [u8],
                  bj_id: &'static [u8],
                  bj_res: Option<(crate::background_jobs::Status, &'static [u8])>| {
        let bj_aorder = bj_aorder.clone();
        let mut bj_p = bj_params(bj_sess, crate::background_jobs::Kind::Shell, Some(bj_id));
        bj_p.poll = Some(std::rc::Rc::new(move || {
            bj_aorder.borrow_mut().push(Vec::from(bj_id));
            Ok(bj_res.map(|(bj_s, bj_body)| (bj_s, Vec::from(bj_body))))
        }));
        crate::background_jobs::register(&bj_reg, bj_p)
    };
    let _bj_a1 = bj_mka(b"s1", b"a1", None);
    let _bj_a2 = bj_mka(b"s2", b"a2", Some((crate::background_jobs::Status::Completed, b"done")));
    let _bj_a3 = bj_mka(b"s1", b"a3", None);
    let _bj_a4 = bj_mka(b"s2", b"a4", Some((crate::background_jobs::Status::Running, b"wip")));
    p("bj.all.running", &bj_ids(&crate::background_jobs::all_running(&bj_reg)));
    p("bj.all.poll-order", &bj_join(&bj_aorder.borrow()));
    bj_aorder.borrow_mut().clear();
    p("bj.all.jobs", &bj_ids(&crate::background_jobs::all_jobs(&bj_reg)));
    p("bj.all.jobs-poll-order", &bj_join(&bj_aorder.borrow()));

    // cancel_session
    bj_reset(&bj_reg);
    let bj_ccancels: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let bj_mkcs = |bj_sess: &'static [u8], bj_id: &'static [u8]| {
        let bj_ccancels = bj_ccancels.clone();
        let mut bj_p = bj_params(bj_sess, crate::background_jobs::Kind::Shell, Some(bj_id));
        bj_p.cancel = Some(std::rc::Rc::new(move || {
            bj_ccancels.borrow_mut().push(Vec::from(bj_id));
            Ok(())
        }));
        crate::background_jobs::register(&bj_reg, bj_p)
    };
    let bj_v1 = bj_mkcs(b"s1", b"v1");
    let bj_v2 = bj_mkcs(b"s1", b"v2");
    let bj_v3 = bj_mkcs(b"s2", b"v3");
    crate::background_jobs::settle(&bj_reg, &bj_v2, crate::background_jobs::Status::Completed, b"done");
    crate::background_jobs::cancel_session(&bj_reg, b"s1");
    p("bj.csession.cancel-order", &bj_join(&bj_ccancels.borrow()));
    pb("bj.csession.v1-quiet", crate::background_jobs::job_quiet_cancelled(&bj_v1));
    pb("bj.csession.v2-not-quiet", !crate::background_jobs::job_quiet_cancelled(&bj_v2));
    p("bj.csession.v3-untouched", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_v3)));
    crate::background_jobs::cancel_session(&bj_reg, b"nope");
    p("bj.csession.unknown-noop", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_v3)));
    bj_reset(&bj_reg);
    let bj_reg_c = bj_reg.clone();
    let mut bj_w1p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w1"));
    bj_w1p.cancel = Some(std::rc::Rc::new(move || {
        let _ = crate::background_jobs::register(
            &bj_reg_c,
            bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w2")),
        );
        Ok(())
    }));
    let bj_w1 = crate::background_jobs::register(&bj_reg, bj_w1p);
    crate::background_jobs::cancel_session(&bj_reg, b"s1");
    pb("bj.csession.w1-quiet", crate::background_jobs::job_quiet_cancelled(&bj_w1));
    p("bj.csession.new-job-running", match crate::background_jobs::find(&bj_reg, b"s1", b"w2") {
        Some(bj_j) => crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_j)),
        None => b"gone",
    });

    // cancel_any
    bj_reset(&bj_reg);
    let bj_n1polls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_n1polls_c = bj_n1polls.clone();
    let mut bj_n1p = bj_params(b"s2", crate::background_jobs::Kind::Shell, Some(b"n1"));
    bj_n1p.poll = Some(std::rc::Rc::new(move || {
        bj_n1polls_c.set(bj_n1polls_c.get() + 1);
        Ok(None)
    }));
    let bj_n1 = crate::background_jobs::register(&bj_reg, bj_n1p);
    p("bj.cany.outcome", bj_outcome(crate::background_jobs::cancel_any(&bj_reg, b"n1")));
    pi("bj.cany.polls", bj_n1polls.get());
    pb("bj.cany.quiet", crate::background_jobs::job_quiet_cancelled(&bj_n1));
    p("bj.cany.unknown", bj_outcome(crate::background_jobs::cancel_any(&bj_reg, b"nope")));
    p("bj.cany.finished", bj_outcome(crate::background_jobs::cancel_any(&bj_reg, b"n1")));
    let bj_n2polls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_n2polls_c = bj_n2polls.clone();
    let mut bj_n2p = bj_params(b"s2", crate::background_jobs::Kind::Shell, Some(b"n2"));
    bj_n2p.poll = Some(std::rc::Rc::new(move || {
        bj_n2polls_c.set(bj_n2polls_c.get() + 1);
        if bj_n2polls_c.get() < 2 {
            Ok(None)
        } else {
            Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"late" as &[u8]))))
        }
    }));
    let bj_n2 = crate::background_jobs::register(&bj_reg, bj_n2p);
    p("bj.cany.second-poll-outcome", bj_outcome(crate::background_jobs::cancel_any(&bj_reg, b"n2")));
    pi("bj.cany.second-poll-count", bj_n2polls.get());
    p("bj.cany.second-poll-status", crate::background_jobs::status_to_string(crate::background_jobs::job_status(&bj_n2)));
    pb("bj.cany.second-poll-not-quiet", !crate::background_jobs::job_quiet_cancelled(&bj_n2));

    // watch: poll settles on 3rd refresh
    bj_reset(&bj_reg);
    let bj_notified: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>> =
        std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_wpolls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_wpolls_c = bj_wpolls.clone();
    let mut bj_wjobp = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"wj"));
    bj_wjobp.poll = Some(std::rc::Rc::new(move || {
        bj_wpolls_c.set(bj_wpolls_c.get() + 1);
        if bj_wpolls_c.get() < 3 {
            Ok(None)
        } else {
            Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"done" as &[u8]))))
        }
    }));
    let bj_wjob = crate::background_jobs::register(&bj_reg, bj_wjobp);
    let bj_watch = crate::background_jobs::watch(&bj_reg, &bj_wjob);
    pb("bj.watch.notified", bj_drive(&bj_watch) == crate::background_jobs::WatchStep::Notified);
    p("bj.watch.notified-ids", &bj_join(&bj_notified.borrow()));
    pb("bj.watch.claimed", crate::background_jobs::job_claimed(&bj_wjob));
    pi("bj.watch.polls", bj_wpolls.get());
    p("bj.watch.claimable-after", &bj_ids(&crate::background_jobs::claimable(&bj_reg, b"s1")));
    let _ = crate::background_jobs::watch_step(&bj_watch);
    let _ = crate::background_jobs::watch_step(&bj_watch);
    pi("bj.watch.no-extra-polls", bj_wpolls.get());
    pi("bj.watch.notify-once", bj_notified.borrow().len() as i64);
    bj_reset(&bj_reg);
    bj_notified.borrow_mut().clear();
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_w2 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w2")));
    crate::background_jobs::settle(&bj_reg, &bj_w2, crate::background_jobs::Status::ErrorStatus, b"e");
    let bj_watch2 = crate::background_jobs::watch(&bj_reg, &bj_w2);
    pb("bj.watch.settled-notified", bj_drive(&bj_watch2) == crate::background_jobs::WatchStep::Notified);
    pb("bj.watch.settled-claimed", crate::background_jobs::job_claimed(&bj_w2));
    bj_reset(&bj_reg);
    bj_notified.borrow_mut().clear();
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_w3 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w3")));
    let _ = crate::background_jobs::cancel(&bj_reg, b"s1", b"w3");
    let bj_watch3 = crate::background_jobs::watch(&bj_reg, &bj_w3);
    pb("bj.watch.quiet-finished", bj_drive(&bj_watch3) == crate::background_jobs::WatchStep::Finished);
    pi("bj.watch.quiet-notify-count", bj_notified.borrow().len() as i64);
    pb("bj.watch.quiet-not-claimed", !crate::background_jobs::job_claimed(&bj_w3));
    bj_reset(&bj_reg);
    bj_notified.borrow_mut().clear();
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_w4 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w4")));
    crate::background_jobs::settle(&bj_reg, &bj_w4, crate::background_jobs::Status::Completed, b"x");
    crate::background_jobs::claim(&bj_w4);
    let bj_watch4 = crate::background_jobs::watch(&bj_reg, &bj_w4);
    pb("bj.watch.claimed-finished", bj_drive(&bj_watch4) == crate::background_jobs::WatchStep::Finished);
    pi("bj.watch.claimed-notify-count", bj_notified.borrow().len() as i64);
    bj_reset(&bj_reg);
    let bj_w5 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w5")));
    let bj_watch5 = crate::background_jobs::watch(&bj_reg, &bj_w5);
    let _ = crate::background_jobs::watch_step(&bj_watch5);
    crate::background_jobs::settle_by_id(&bj_reg, b"w5", crate::background_jobs::Status::Completed, b"x");
    pb("bj.watch.no-hook-claims", bj_drive(&bj_watch5) == crate::background_jobs::WatchStep::Notified
        && crate::background_jobs::job_claimed(&bj_w5));
    bj_reset(&bj_reg);
    crate::background_jobs::set_notify_hook(&bj_reg, Some(std::rc::Rc::new(
        |_bj_j: &crate::background_jobs::Job| Err(Vec::from(b"notify-boom" as &[u8])),
    )));
    let bj_w6 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w6")));
    let bj_watch6 = crate::background_jobs::watch(&bj_reg, &bj_w6);
    let _ = crate::background_jobs::watch_step(&bj_watch6);
    crate::background_jobs::settle(&bj_reg, &bj_w6, crate::background_jobs::Status::Completed, b"x");
    pb("bj.watch.raising-hook-claims", bj_drive(&bj_watch6) == crate::background_jobs::WatchStep::Notified
        && crate::background_jobs::job_claimed(&bj_w6));
    let _ = crate::background_jobs::watch_step(&bj_watch6);
    pb("bj.watch.raising-hook-still-claimed", crate::background_jobs::job_claimed(&bj_w6));
    bj_reset(&bj_reg);
    bj_notified.borrow_mut().clear();
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_w7 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w7")));
    let bj_watch7a = crate::background_jobs::watch(&bj_reg, &bj_w7);
    let bj_watch7b = crate::background_jobs::watch(&bj_reg, &bj_w7);
    let _ = crate::background_jobs::watch_step(&bj_watch7a);
    let _ = crate::background_jobs::watch_step(&bj_watch7b);
    crate::background_jobs::settle(&bj_reg, &bj_w7, crate::background_jobs::Status::Completed, b"x");
    let bj_step7a = bj_drive(&bj_watch7a);
    let bj_step7b = bj_drive(&bj_watch7b);
    pb("bj.watch.two-notified", bj_step7a == crate::background_jobs::WatchStep::Notified
        && bj_step7b == crate::background_jobs::WatchStep::Finished);
    let _ = crate::background_jobs::watch_step(&bj_watch7a);
    let _ = crate::background_jobs::watch_step(&bj_watch7b);
    pi("bj.watch.two-notify-count", bj_notified.borrow().len() as i64);
    bj_reset(&bj_reg);
    bj_notified.borrow_mut().clear();
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_w8 = crate::background_jobs::register(&bj_reg, bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w8")));
    let bj_watch8 = crate::background_jobs::watch(&bj_reg, &bj_w8);
    let _ = crate::background_jobs::watch_step(&bj_watch8);
    crate::background_jobs::clear(&bj_reg);
    crate::background_jobs::settle(&bj_reg, &bj_w8, crate::background_jobs::Status::Completed, b"x");
    pb("bj.watch.after-clear-notified", bj_drive(&bj_watch8) == crate::background_jobs::WatchStep::Notified);
    bj_reset(&bj_reg);
    bj_notified.borrow_mut().clear();
    crate::background_jobs::set_notify_hook(&bj_reg, Some(bj_log_hook(&bj_notified)));
    let bj_w9polls = std::rc::Rc::new(std::cell::Cell::new(0i64));
    let bj_w9polls_c = bj_w9polls.clone();
    let mut bj_w9p = bj_params(b"s1", crate::background_jobs::Kind::Shell, Some(b"w9"));
    bj_w9p.poll = Some(std::rc::Rc::new(move || {
        bj_w9polls_c.set(bj_w9polls_c.get() + 1);
        if bj_w9polls_c.get() < 2 {
            Err(Vec::from(b"wp" as &[u8]))
        } else {
            Ok(Some((crate::background_jobs::Status::Completed, Vec::from(b"ok" as &[u8]))))
        }
    }));
    let bj_w9 = crate::background_jobs::register(&bj_reg, bj_w9p);
    let bj_watch9 = crate::background_jobs::watch(&bj_reg, &bj_w9);
    pb("bj.watch.poll-raise-notified", bj_drive(&bj_watch9) == crate::background_jobs::WatchStep::Notified);
    pi("bj.watch.poll-raise-polls", bj_w9polls.get());

    // blocking
    bj_reset(&bj_reg);
    let bj_bflag1 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"b1", b"shell", b"build");
    let bj_bflag2 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"b2", b"codemode", b"");
    let bj_bflag3 = crate::background_jobs::register_blocking(&bj_reg, b"s2", b"b3", b"shell", b"other");
    pb("bj.blocking.flags-false", !bj_bflag1.get() && !bj_bflag2.get() && !bj_bflag3.get());
    p("bj.blocking.background-all", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s1")));
    pb("bj.blocking.flags-set", bj_bflag1.get() && bj_bflag2.get() && !bj_bflag3.get());
    p("bj.blocking.background-again", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s1")));
    p("bj.blocking.background-unknown", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"nope")));
    let bj_raw: Vec<Vec<u8>> = crate::background_jobs::blocking_entries(&bj_reg)
        .iter().map(|bj_b| bj_b.id.clone()).collect();
    p("bj.blocking.raw-order", &bj_join(&bj_raw));
    crate::background_jobs::unregister_blocking(&bj_reg, b"b3");
    p("bj.blocking.after-unregister", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s2")));
    pb("bj.blocking.unregistered-flag", !bj_bflag3.get());
    crate::background_jobs::unregister_blocking(&bj_reg, b"b1");
    crate::background_jobs::unregister_blocking(&bj_reg, b"b2");
    let bj_oflag = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"bx", b"shell", b"old");
    let _bj_bflag4 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"b4", b"shell", b"four");
    let bj_nflag = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"bx", b"image", b"new");
    p("bj.blocking.reregister-order", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s1")));
    pb("bj.blocking.old-flag-orphan", !bj_oflag.get());
    pb("bj.blocking.new-flag-set", bj_nflag.get());
    crate::background_jobs::unregister_blocking(&bj_reg, b"bx");
    crate::background_jobs::unregister_blocking(&bj_reg, b"b4");
    let bj_xflag1 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"shared", b"shell", b"one");
    let _bj_xflag2 = crate::background_jobs::register_blocking(&bj_reg, b"s2", b"shared", b"shell", b"two");
    p("bj.blocking.cross-session-s1", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s1")));
    p("bj.blocking.cross-session-s2", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s2")));
    pb("bj.blocking.cross-old-orphan", !bj_xflag1.get());
    crate::background_jobs::unregister_blocking(&bj_reg, b"shared");
    let _bj_rf1 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"rf1", b"shell", b"1");
    let _bj_rf2 = crate::background_jobs::register_blocking(&bj_reg, b"s2", b"rf2", b"shell", b"2");
    let _bj_rf3 = crate::background_jobs::register_blocking(&bj_reg, b"s1", b"rf3", b"shell", b"3");
    let bj_raw: Vec<Vec<u8>> = crate::background_jobs::blocking_entries(&bj_reg)
        .iter().map(|bj_b| bj_b.id.clone()).collect();
    p("bj.blocking.reshuffle-before", &bj_join(&bj_raw));
    p("bj.blocking.reshuffle-return", &bj_pairs(&crate::background_jobs::background_all(&bj_reg, b"s1")));
    let bj_raw: Vec<Vec<u8>> = crate::background_jobs::blocking_entries(&bj_reg)
        .iter().map(|bj_b| bj_b.id.clone()).collect();
    p("bj.blocking.reshuffle-after", &bj_join(&bj_raw));
    crate::background_jobs::unregister_blocking(&bj_reg, b"rf1");
    crate::background_jobs::unregister_blocking(&bj_reg, b"rf2");
    crate::background_jobs::unregister_blocking(&bj_reg, b"rf3");

    p("bj.synthetic.empty", &crate::background_jobs::background_synthetic_text(&[]));
    p("bj.synthetic.two", &crate::background_jobs::background_synthetic_text(&[
        (Vec::from(b"shell" as &[u8]), Vec::from(b"build" as &[u8])),
        (Vec::from(b"codemode" as &[u8]), Vec::from(b"b2" as &[u8])),
    ]));

    // blocking_hint: oracle sleeps, rattle advances fake clock
    bj_reset(&bj_reg);
    let bj_t0 = bj_now.get();
    let _bj_hflag1 = crate::background_jobs::register_blocking(&bj_reg, b"bjhint", b"hb1", b"shell", b"t");
    pb("bj.hint.young-none", crate::background_jobs::blocking_hint(&bj_reg, b"bjhint").is_none());
    bj_now.set(bj_t0 + 2.9);
    pb("bj.hint.under-3-none", crate::background_jobs::blocking_hint(&bj_reg, b"bjhint").is_none());
    bj_now.set(bj_t0 + 3.0);
    p("bj.hint.at-3", &crate::background_jobs::blocking_hint(&bj_reg, b"bjhint").unwrap_or_else(|| Vec::from(b"-" as &[u8])));
    let _bj_hflag2 = crate::background_jobs::register_blocking(&bj_reg, b"bjhint", b"hb2", b"shell", b"t");
    bj_now.set(bj_now.get() + 3.1);
    p("bj.hint.newest-first", &crate::background_jobs::blocking_hint(&bj_reg, b"bjhint").unwrap_or_else(|| Vec::from(b"-" as &[u8])));
    let _bj_hflag3 = crate::background_jobs::register_blocking(&bj_reg, b"bjhint", b"hb3", b"shell", b"t");
    p("bj.hint.young-newest-skipped", &crate::background_jobs::blocking_hint(&bj_reg, b"bjhint").unwrap_or_else(|| Vec::from(b"-" as &[u8])));
    let _ = crate::background_jobs::background_all(&bj_reg, b"bjhint");
    pb("bj.hint.flagged-none", crate::background_jobs::blocking_hint(&bj_reg, b"bjhint").is_none());
    pb("bj.hint.other-session-none", crate::background_jobs::blocking_hint(&bj_reg, b"s2").is_none());
    crate::background_jobs::unregister_blocking(&bj_reg, b"hb1");
    crate::background_jobs::unregister_blocking(&bj_reg, b"hb2");
    crate::background_jobs::unregister_blocking(&bj_reg, b"hb3");

    bj_reset(&bj_reg);
    p("bj.done", b"ok");
}

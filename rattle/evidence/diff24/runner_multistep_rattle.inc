// Differential scenario: runner_multistep (slice 24).
// Mirror of runner_multistep_oracle.inc, line for line.
// Assumes main declares pub mod runner_multistep (and
// pub mod json, which it needs) and provides p/pi/pb.
// The fake host mirrors the runner_dep_* substitute
// stubs: same call log strings, same scripted defaults,
// verbatim Permission.auto_reply/noninteractive_reply and
// Acp.stop_reason semantics in the injected closures.

use std::cell::RefCell;
use std::rc::Rc;

#[derive(Drop)]
struct RunnerSession {
    sid: Vec<u8>,
    history: Vec<crate::runner_multistep::MessageProj>,
    model: Option<crate::runner_multistep::ModelRef>,
}

#[derive(Drop)]
struct RunnerFakeInner {
    log: Vec<Vec<u8>>,
    next_id: i64,
    callbacks: Option<crate::runner_multistep::RunnerCallbacks>,
    sessions: Vec<RunnerSession>,
    observed_stats: Option<crate::runner_multistep::Stats>,
    observed_t: Option<crate::runner_multistep::Multistep>,
    raise_on_event: Option<Vec<u8>>,
    raise_auto: Option<Vec<u8>>,
    raise_noninteractive: Option<Vec<u8>>,
    raise_stop: Option<Vec<u8>>,
    estimate_raise: bool,
    plan_value: Option<crate::runner_multistep::CompactionPlan>,
    plan_raise: bool,
    admit_mode: i64,
    admit_error: Vec<u8>,
    drain_mode: i64,
    drain_error: Vec<u8>,
    drain_outcome: crate::runner_multistep::Outcome,
    interrupt_mode: i64,
    is_active_mode: i64,
    pending_mode: i64,
    create_suffix: Vec<u8>,
}

type RunnerFake = Rc<RefCell<RunnerFakeInner>>;

fn runner_str(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

fn runner_log(fake: &RunnerFake, entry: Vec<u8>) {
    fake.borrow_mut().log.push(entry);
}

fn runner_flush(fake: &RunnerFake, label: &str) {
    let entries: Vec<Vec<u8>> = fake.borrow_mut().log.drain(..).collect();
    for entry in &entries {
        p(&format!("{}.log", label), entry);
    }
}

fn runner_reply_name(reply: crate::runner_multistep::PermissionReply) -> &'static [u8] {
    match reply {
        crate::runner_multistep::PermissionReply::Once => b"once",
        crate::runner_multistep::PermissionReply::Always => b"always",
        crate::runner_multistep::PermissionReply::Reject => b"reject",
    }
}

fn runner_req(
    id: &[u8],
    required: bool,
) -> crate::runner_multistep::PermissionRequest {
    crate::runner_multistep::PermissionRequest {
        id: Vec::from(id),
        session_id: Vec::from(b"ses1" as &[u8]),
        action: Vec::from(b"bash" as &[u8]),
        resources: vec![Vec::from(b"ls" as &[u8])],
        save: None,
        source: None,
        message: None,
        required,
        metadata: Vec::new(),
        metadata_json: None,
        tool_name: None,
        tool_input: None,
        scope: None,
        files: None,
    }
}

fn runner_err1() -> crate::runner_multistep::MessageError {
    crate::runner_multistep::MessageError {
        type_: Vec::from(b"provider.rate-limit" as &[u8]),
        message: Vec::from(b"slow down" as &[u8]),
        status: Some(429),
        retry_after_ms: Some(500),
    }
}

fn runner_outcome_name(outcome: &crate::runner_multistep::Outcome) -> Vec<u8> {
    match outcome {
        crate::runner_multistep::Outcome::Succeeded => Vec::from(b"succeeded" as &[u8]),
        crate::runner_multistep::Outcome::Failed(e) => format!(
            "failed:{}:{}",
            runner_str(&e.type_),
            runner_str(&e.message)
        )
        .into_bytes(),
        crate::runner_multistep::Outcome::Interrupted => {
            Vec::from(b"interrupted" as &[u8])
        }
        crate::runner_multistep::Outcome::Declined => Vec::from(b"declined" as &[u8]),
        crate::runner_multistep::Outcome::Busy => Vec::from(b"busy" as &[u8]),
        crate::runner_multistep::Outcome::NoWork => Vec::from(b"no_work" as &[u8]),
    }
}

fn runner_result_name(
    result: &Result<crate::runner_multistep::Outcome, Vec<u8>>,
) -> Vec<u8> {
    match result {
        Ok(o) => {
            let mut out = Vec::from(b"ok:" as &[u8]);
            out.extend_from_slice(&runner_outcome_name(o));
            out
        }
        Err(m) => {
            let mut out = Vec::from(b"error:" as &[u8]);
            out.extend_from_slice(m);
            out
        }
    }
}

fn runner_event_name(event: &crate::runner_multistep::Event) -> Vec<u8> {
    use crate::runner_multistep::{Event, RunnerEvent};
    match event {
        Event::Runner(RunnerEvent::PromptAdmitted(i)) => {
            format!("runner prompt_admitted {}", runner_str(&i.id)).into_bytes()
        }
        Event::Runner(RunnerEvent::PromptPromoted(i)) => {
            format!("runner prompt_promoted {}", runner_str(&i.id)).into_bytes()
        }
        Event::Runner(RunnerEvent::StepStarted {
            session_id,
            step,
            attempt,
        }) => format!(
            "runner step_started {} step={} attempt={}",
            runner_str(session_id),
            step,
            attempt
        )
        .into_bytes(),
        Event::Runner(RunnerEvent::RetryScheduled {
            session_id,
            attempt,
            delay_ms,
            error,
        }) => format!(
            "runner retry {} attempt={} delay={} err={}",
            runner_str(session_id),
            attempt,
            delay_ms,
            runner_str(&error.type_)
        )
        .into_bytes(),
        Event::Runner(RunnerEvent::AssistantMessage {
            session_id,
            message,
        }) => format!(
            "runner assistant {} {}",
            runner_str(session_id),
            runner_str(&message.id)
        )
        .into_bytes(),
        Event::Runner(RunnerEvent::TitleGenerated { session_id, title }) => {
            format!(
                "runner title {} {}",
                runner_str(session_id),
                runner_str(title)
            )
            .into_bytes()
        }
        Event::Runner(RunnerEvent::Idle {
            session_id,
            outcome,
            error,
        }) => format!(
            "runner idle {} {} err={}",
            runner_str(session_id),
            runner_str(outcome),
            match error {
                None => "-".to_string(),
                Some(e) => runner_str(&e.type_),
            }
        )
        .into_bytes(),
        Event::PermissionAsked(r) => format!(
            "permission_asked {} required={}",
            runner_str(&r.id),
            r.required
        )
        .into_bytes(),
        Event::CompactionStarted { session_id, reason } => format!(
            "compaction_started {} reason={}",
            runner_str(session_id),
            runner_str(reason)
        )
        .into_bytes(),
        Event::CompactionCompleted {
            session_id,
            summary,
        } => format!(
            "compaction_completed {} summary={}",
            runner_str(session_id),
            runner_str(summary)
        )
        .into_bytes(),
        Event::CompactionSkipped { session_id } => {
            format!("compaction_skipped {}", runner_str(session_id)).into_bytes()
        }
    }
}

fn runner_stats_name(stats: &crate::runner_multistep::Stats) -> Vec<u8> {
    let s = stats.snapshot();
    format!(
        "steps={} retries={} titles={} compactions={} asks={}",
        s.steps, s.retries, s.titles, s.compactions, s.permission_asks
    )
    .into_bytes()
}

fn runner_observer(fake: &RunnerFake) -> crate::runner_multistep::EventFn {
    let fake = fake.clone();
    Rc::new(move |event: &crate::runner_multistep::Event| {
        let (observed_stats, observed_t, raise) = {
            let inner = fake.borrow();
            (
                inner.observed_stats.clone(),
                inner.observed_t.clone(),
                inner.raise_on_event.clone(),
            )
        };
        let stats = match &observed_stats {
            Some(s) => runner_str(&runner_stats_name(s)),
            None => "nostats".to_string(),
        };
        let last = match &observed_t {
            Some(t) => match crate::runner_multistep::last_compaction(t) {
                Some((sid, summary)) => {
                    format!("{}:{}", runner_str(&sid), runner_str(&summary))
                }
                None => "none".to_string(),
            },
            None => "not".to_string(),
        };
        runner_log(
            &fake,
            format!(
                "event {} [{} last={}]",
                runner_str(&runner_event_name(event)),
                stats,
                last
            )
            .into_bytes(),
        );
        match raise {
            Some(m) => Err(m),
            None => Ok(()),
        }
    })
}

fn runner_fake_new() -> RunnerFake {
    Rc::new(RefCell::new(RunnerFakeInner {
        log: Vec::new(),
        next_id: 0,
        callbacks: None,
        sessions: Vec::new(),
        observed_stats: None,
        observed_t: None,
        raise_on_event: None,
        raise_auto: None,
        raise_noninteractive: None,
        raise_stop: None,
        estimate_raise: false,
        plan_value: None,
        plan_raise: false,
        admit_mode: 0,
        admit_error: Vec::new(),
        drain_mode: 0,
        drain_error: Vec::new(),
        drain_outcome: crate::runner_multistep::Outcome::Succeeded,
        interrupt_mode: 0,
        is_active_mode: 0,
        pending_mode: 0,
        create_suffix: Vec::new(),
    }))
}

fn runner_reset(fake: &RunnerFake) {
    let mut inner = fake.borrow_mut();
    inner.log.clear();
    inner.observed_stats = None;
    inner.observed_t = None;
    inner.raise_on_event = None;
    inner.raise_auto = None;
    inner.raise_noninteractive = None;
    inner.raise_stop = None;
    inner.estimate_raise = false;
    inner.plan_value = None;
    inner.plan_raise = false;
    inner.admit_mode = 0;
    inner.drain_mode = 0;
    inner.drain_outcome = crate::runner_multistep::Outcome::Succeeded;
    inner.interrupt_mode = 0;
    inner.is_active_mode = 0;
    inner.pending_mode = 0;
}

fn runner_session1(model: Option<crate::runner_multistep::ModelRef>) -> RunnerSession {
    RunnerSession {
        sid: Vec::from(b"ses1" as &[u8]),
        history: vec![
            crate::runner_multistep::MessageProj {
                id: Vec::from(b"msg1" as &[u8]),
                kind: Vec::from(b"user" as &[u8]),
            },
            crate::runner_multistep::MessageProj {
                id: Vec::from(b"msg2" as &[u8]),
                kind: Vec::from(b"assistant" as &[u8]),
            },
        ],
        model,
    }
}

fn runner_default_model() -> Option<crate::runner_multistep::ModelRef> {
    Some(crate::runner_multistep::ModelRef {
        id: Vec::from(b"m1" as &[u8]),
        provider_id: Vec::from(b"prov" as &[u8]),
        variant: Some(Vec::from(b"v1" as &[u8])),
    })
}

// summarize_mode: 0 = Some "SUM", 1 = None, 2 = raise
fn runner_config(
    fake: &RunnerFake,
    summarize_mode: i64,
) -> crate::runner_multistep::CompactionConfig {
    let fake = fake.clone();
    crate::runner_multistep::CompactionConfig {
        settings: crate::runner_multistep::CompactionSettings {
            auto: true,
            buffer: Some(crate::runner_multistep::CompactionBuffer::Tokens(1000)),
            keep: 15000,
            background: true,
        },
        limit: crate::runner_multistep::CompactionLimit {
            context: 200000,
            input: 180000,
            output: 8000,
        },
        summarize: Rc::new(move |prompt: &[u8]| {
            runner_log(
                &fake,
                format!("summarize prompt={}", runner_str(prompt)).into_bytes(),
            );
            match summarize_mode {
                1 => Ok(None),
                2 => Err(Vec::from(b"sum-boom" as &[u8])),
                _ => Ok(Some(Vec::from(b"SUM" as &[u8]))),
            }
        }),
    }
}

fn runner_entries_name(
    entries: &[crate::runner_multistep::CompactionEntry],
) -> String {
    let parts: Vec<String> = entries
        .iter()
        .map(|entry| match entry {
            crate::runner_multistep::CompactionEntry::Message(m) => {
                format!("msg:{}", runner_str(&m.id))
            }
            crate::runner_multistep::CompactionEntry::Compaction(id) => {
                format!("cmp:{}", runner_str(id))
            }
        })
        .collect();
    parts.join(",")
}

fn runner_host(fake: &RunnerFake) -> crate::runner_multistep::Host {
    use crate::runner_multistep::*;
    let f_create = fake.clone();
    let f_admit = fake.clone();
    let f_drain = fake.clone();
    let f_interrupt = fake.clone();
    let f_is_active = fake.clone();
    let f_pending = fake.clone();
    let f_store = fake.clone();
    let f_history = fake.clone();
    let f_model = fake.clone();
    let f_estimate = fake.clone();
    let f_plan = fake.clone();
    let f_nonint = fake.clone();
    let f_auto = fake.clone();
    let f_acp = fake.clone();
    Host {
        create_runner: Rc::new(move |callbacks: RunnerCallbacks| {
            let (id, suffix) = {
                let mut inner = f_create.borrow_mut();
                inner.next_id += 1;
                inner.callbacks = Some(callbacks);
                (inner.next_id, inner.create_suffix.clone())
            };
            runner_log(
                &f_create,
                format!("runner_create id={} {}", id, runner_str(&suffix))
                    .into_bytes(),
            );
            Ok(RunnerHandle(id))
        }),
        admit: Rc::new(
            move |runner: RunnerHandle,
                  session_id: &[u8],
                  id: Option<&[u8]>,
                  delivery: Delivery,
                  text: &[u8]| {
                runner_log(
                    &f_admit,
                    format!(
                        "admit runner={} session={} id={} delivery={} text={}",
                        runner.0,
                        runner_str(session_id),
                        match id {
                            Some(v) => runner_str(v),
                            None => "-".to_string(),
                        },
                        match delivery {
                            Delivery::Steer => "steer",
                            Delivery::Queue => "queue",
                        },
                        runner_str(text)
                    )
                    .into_bytes(),
                );
                let (mode, error) = {
                    let inner = f_admit.borrow();
                    (inner.admit_mode, inner.admit_error.clone())
                };
                match mode {
                    1 => Ok(Err(error)),
                    2 => Err(error),
                    _ => Ok(Ok(InboxItem {
                        id: match id {
                            Some(v) => Vec::from(v),
                            None => Vec::from(b"msg_auto" as &[u8]),
                        },
                        session_id: Vec::from(session_id),
                        text: Vec::from(text),
                        delivery,
                        seq: 1,
                        time_created: 42,
                    })),
                }
            },
        ),
        drain: Rc::new(
            move |runner: RunnerHandle, session_id: &[u8], reach_queue: bool| {
                runner_log(
                    &f_drain,
                    format!(
                        "drain runner={} session={} reach_queue={}",
                        runner.0,
                        runner_str(session_id),
                        reach_queue
                    )
                    .into_bytes(),
                );
                let (mode, error, outcome) = {
                    let inner = f_drain.borrow();
                    (
                        inner.drain_mode,
                        inner.drain_error.clone(),
                        inner.drain_outcome.clone(),
                    )
                };
                match mode {
                    1 => Ok(Err(error)),
                    2 => Err(error),
                    _ => Ok(Ok(outcome)),
                }
            },
        ),
        interrupt: Rc::new(move |runner: RunnerHandle, session_id: &[u8]| {
            runner_log(
                &f_interrupt,
                format!(
                    "interrupt runner={} session={}",
                    runner.0,
                    runner_str(session_id)
                )
                .into_bytes(),
            );
            let mode = f_interrupt.borrow().interrupt_mode;
            Ok(mode == 1 && session_id == b"ses1")
        }),
        is_active: Rc::new(move |runner: RunnerHandle, session_id: &[u8]| {
            runner_log(
                &f_is_active,
                format!(
                    "is_active runner={} session={}",
                    runner.0,
                    runner_str(session_id)
                )
                .into_bytes(),
            );
            Ok(f_is_active.borrow().is_active_mode == 1)
        }),
        pending: Rc::new(move |runner: RunnerHandle, session_id: &[u8]| {
            runner_log(
                &f_pending,
                format!(
                    "pending runner={} session={}",
                    runner.0,
                    runner_str(session_id)
                )
                .into_bytes(),
            );
            if f_pending.borrow().pending_mode == 1 {
                Ok(vec![InboxItem {
                    id: Vec::from(b"p1" as &[u8]),
                    session_id: Vec::from(session_id),
                    text: Vec::from(b"queued" as &[u8]),
                    delivery: Delivery::Queue,
                    seq: 3,
                    time_created: 7,
                }])
            } else {
                Ok(Vec::new())
            }
        }),
        store_get: Rc::new(move |session_id: &[u8]| {
            let found = {
                let inner = f_store.borrow();
                inner
                    .sessions
                    .iter()
                    .position(|s| s.sid.as_slice() == session_id)
            };
            runner_log(
                &f_store,
                format!(
                    "store_get {} -> {}",
                    runner_str(session_id),
                    match found {
                        Some(_) => "some",
                        None => "none",
                    }
                )
                .into_bytes(),
            );
            Ok(found.map(|index| SessionHandle(index as i64)))
        }),
        session_history: Rc::new(move |handle: SessionHandle| {
            let (sid, history) = {
                let inner = f_history.borrow();
                let session = &inner.sessions[handle.0 as usize];
                (session.sid.clone(), session.history.clone())
            };
            runner_log(
                &f_history,
                format!("history {}", runner_str(&sid)).into_bytes(),
            );
            Ok(history)
        }),
        session_model: Rc::new(move |handle: SessionHandle| {
            Ok(f_model.borrow().sessions[handle.0 as usize].model.clone())
        }),
        estimate_prompt: Rc::new(
            move |model: &ModelRef, entries: &[CompactionEntry]| {
                runner_log(
                    &f_estimate,
                    format!(
                        "estimate_prompt model={}/{}/{} entries=[{}]",
                        runner_str(&model.id),
                        runner_str(&model.provider_id),
                        match &model.variant {
                            Some(v) => runner_str(v),
                            None => "-".to_string(),
                        },
                        runner_entries_name(entries)
                    )
                    .into_bytes(),
                );
                if f_estimate.borrow().estimate_raise {
                    Err(Vec::from(b"est-boom" as &[u8]))
                } else {
                    Ok(CompactionEstimate {
                        measured: entries.len() as i64,
                        estimated: 100,
                    })
                }
            },
        ),
        plan: Rc::new(
            move |settings: &CompactionSettings,
                  limit: &CompactionLimit,
                  model: &ModelRef,
                  reason: TriggerReason,
                  estimate: &CompactionEstimate,
                  entries: &[CompactionEntry]| {
                runner_log(
                    &f_plan,
                    format!(
                        "plan auto={} keep={} bg={} buffer={} limit={}/{}/{} \
                         model={}/{} reason={} estimate={}+{} entries=[{}]",
                        settings.auto,
                        settings.keep,
                        settings.background,
                        match settings.buffer {
                            None => "none".to_string(),
                            Some(CompactionBuffer::Percent(v)) => format!("pct{}", v),
                            Some(CompactionBuffer::Tokens(n)) => format!("tok{}", n),
                        },
                        limit.context,
                        limit.input,
                        limit.output,
                        runner_str(&model.id),
                        runner_str(&model.provider_id),
                        match reason {
                            TriggerReason::AutoTrigger => "auto_trigger",
                            TriggerReason::OverflowTrigger => "overflow_trigger",
                            TriggerReason::ManualTrigger => "manual_trigger",
                        },
                        estimate.measured,
                        estimate.estimated,
                        runner_entries_name(entries)
                    )
                    .into_bytes(),
                );
                let (raise, value) = {
                    let inner = f_plan.borrow();
                    (inner.plan_raise, inner.plan_value.clone())
                };
                if raise {
                    Err(Vec::from(b"plan-boom" as &[u8]))
                } else {
                    Ok(value.unwrap_or(CompactionPlan::Skipped))
                }
            },
        ),
        noninteractive_reply: Rc::new(
            move |auto: bool, request: &PermissionRequest| {
                runner_log(
                    &f_nonint,
                    format!(
                        "noninteractive_reply auto={} req={} required={}",
                        auto,
                        runner_str(&request.id),
                        request.required
                    )
                    .into_bytes(),
                );
                if let Some(m) = f_nonint.borrow().raise_noninteractive.clone() {
                    return Err(m);
                }
                if auto && !request.required {
                    Ok((PermissionReply::Once, None))
                } else {
                    Ok((
                        PermissionReply::Reject,
                        Some(Vec::from(
                            b"This non-interactive run cannot ask the user for \
                              permission, so the request was rejected. Continue \
                              without this action." as &[u8],
                        )),
                    ))
                }
            },
        ),
        auto_reply: Rc::new(
            move |mode: PermissionMode, request: &PermissionRequest| {
                runner_log(
                    &f_auto,
                    format!(
                        "auto_reply mode={} req={} required={}",
                        match mode {
                            PermissionMode::Prompt => "prompt",
                            PermissionMode::Autoaccept => "autoaccept",
                        },
                        runner_str(&request.id),
                        request.required
                    )
                    .into_bytes(),
                );
                if let Some(m) = f_auto.borrow().raise_auto.clone() {
                    return Err(m);
                }
                match mode {
                    PermissionMode::Autoaccept if !request.required => {
                        Ok(Some(PermissionReply::Once))
                    }
                    _ => Ok(None),
                }
            },
        ),
        acp_stop_reason: Rc::new(
            move |terminal: AcpTerminal,
                  finish: Option<&[u8]>,
                  error: Option<&[u8]>| {
                runner_log(
                    &f_acp,
                    format!(
                        "acp_stop_reason terminal={} finish={} error={}",
                        match terminal {
                            AcpTerminal::Succeeded => "succeeded",
                            AcpTerminal::Interrupted => "interrupted",
                            AcpTerminal::Failed => "failed",
                        },
                        match finish {
                            Some(v) => runner_str(v),
                            None => "-".to_string(),
                        },
                        match error {
                            Some(v) => runner_str(v),
                            None => "-".to_string(),
                        }
                    )
                    .into_bytes(),
                );
                if let Some(m) = f_acp.borrow().raise_stop.clone() {
                    return Err(m);
                }
                if terminal == AcpTerminal::Interrupted || error == Some(b"aborted") {
                    Ok(Vec::from(b"cancelled" as &[u8]))
                } else if finish == Some(b"length") {
                    Ok(Vec::from(b"max_tokens" as &[u8]))
                } else if finish == Some(b"content-filter")
                    || error == Some(b"provider.content-filter")
                {
                    Ok(Vec::from(b"refusal" as &[u8]))
                } else {
                    Ok(Vec::from(b"end_turn" as &[u8]))
                }
            },
        ),
    }
}

fn runner_make_t(
    fake: &RunnerFake,
    sessions: Vec<RunnerSession>,
    compaction: Option<crate::runner_multistep::CompactionConfig>,
    mode: crate::runner_multistep::Mode,
    surface: crate::runner_multistep::Surface,
) -> crate::runner_multistep::Multistep {
    {
        let mut inner = fake.borrow_mut();
        inner.sessions = sessions;
        inner.create_suffix = Vec::from(
            b"agents=[build,plan] cwd=/work provider=prov1 title=- \
              formatter=- tool_output=- tool_hooks=-" as &[u8],
        );
    }
    let t = crate::runner_multistep::create(
        runner_host(fake),
        surface,
        Some(runner_observer(fake)),
        compaction,
        mode,
    )
    .unwrap();
    {
        let mut inner = fake.borrow_mut();
        inner.observed_stats = Some(crate::runner_multistep::stats(&t));
        inner.observed_t = Some(t.clone());
    }
    t
}

fn runner_captured(
    fake: &RunnerFake,
) -> crate::runner_multistep::RunnerCallbacks {
    fake.borrow().callbacks.clone().unwrap()
}

fn runner_try(
    fake: &RunnerFake,
    label: &str,
    result: Result<Vec<u8>, Vec<u8>>,
) {
    match result {
        Ok(value) => p(label, &value),
        Err(m) => {
            let mut out = Vec::from(b"raised Failure " as &[u8]);
            out.extend_from_slice(&m);
            p(label, &out);
        }
    }
    runner_flush(fake, label);
}

fn runner_outcomes() -> Vec<crate::runner_multistep::Outcome> {
    use crate::runner_multistep::Outcome;
    vec![
        Outcome::Succeeded,
        Outcome::Failed(runner_err1()),
        Outcome::Interrupted,
        Outcome::Declined,
        Outcome::Busy,
        Outcome::NoWork,
    ]
}

fn runner_run() {
    use crate::runner_multistep::*;
    let fake = runner_fake_new();
    p("runner.surface.run", surface_to_string(Surface::Run));
    p("runner.surface.tui", surface_to_string(Surface::Tui));
    p("runner.surface.acp", surface_to_string(Surface::Acp));

    // ask_of_mode direct
    runner_reset(&fake);
    let runner_show_ask = |label: &str, ask: &AskFn, request: &PermissionRequest| {
        let result = ask(request).map(|(reply, feedback)| {
            format!(
                "{} feedback={}",
                runner_str(runner_reply_name(reply)),
                match &feedback {
                    Some(v) => runner_str(v),
                    None => "-".to_string(),
                }
            )
            .into_bytes()
        });
        runner_try(&fake, label, result);
    };
    let runner_ask_event = |fake: &RunnerFake| -> EventFn {
        let fake = fake.clone();
        Rc::new(move |event: &Event| {
            runner_log(
                &fake,
                format!("event {}", runner_str(&runner_event_name(event)))
                    .into_bytes(),
            );
            Ok(())
        })
    };
    let host = runner_host(&fake);
    runner_show_ask(
        "runner.ask.nonint.auto.notreq",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Noninteractive { auto: true },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r1", false),
    );
    runner_show_ask(
        "runner.ask.nonint.auto.req",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Noninteractive { auto: true },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r2", true),
    );
    runner_show_ask(
        "runner.ask.nonint.noauto.notreq",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Noninteractive { auto: false },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r3", false),
    );
    runner_show_ask(
        "runner.ask.nonint.noauto.req",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Noninteractive { auto: false },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r4", true),
    );
    let runner_interactive_ask = |fake: &RunnerFake| -> AskFn {
        let fake = fake.clone();
        Rc::new(move |request: &PermissionRequest| {
            runner_log(
                &fake,
                format!("interactive_ask {}", runner_str(&request.id))
                    .into_bytes(),
            );
            Ok((
                PermissionReply::Always,
                Some(Vec::from(b"fb" as &[u8])),
            ))
        })
    };
    runner_show_ask(
        "runner.ask.autoaccept.notreq",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Autoaccept {
                ask: runner_interactive_ask(&fake),
            },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r5", false),
    );
    runner_show_ask(
        "runner.ask.autoaccept.req",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Autoaccept {
                ask: runner_interactive_ask(&fake),
            },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r6", true),
    );
    runner_show_ask(
        "runner.ask.interactive.notreq",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Interactive(runner_interactive_ask(&fake)),
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r7", false),
    );
    runner_show_ask(
        "runner.ask.interactive.req",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Interactive(runner_interactive_ask(&fake)),
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r8", true),
    );
    fake.borrow_mut().raise_noninteractive =
        Some(Vec::from(b"nonint-boom" as &[u8]));
    runner_show_ask(
        "runner.ask.nonint.raise",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Noninteractive { auto: true },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r9", false),
    );
    fake.borrow_mut().raise_noninteractive = None;
    fake.borrow_mut().raise_auto = Some(Vec::from(b"auto-boom" as &[u8]));
    runner_show_ask(
        "runner.ask.autoaccept.raise",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Autoaccept {
                ask: runner_interactive_ask(&fake),
            },
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r10", false),
    );
    fake.borrow_mut().raise_auto = None;
    runner_show_ask(
        "runner.ask.interactive.raise",
        &ask_of_mode(
            runner_ask_event(&fake),
            Mode::Interactive(Rc::new(|_request: &PermissionRequest| {
                Err(Vec::from(b"ask-boom" as &[u8]))
            })),
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r11", false),
    );
    let fake_event = fake.clone();
    runner_show_ask(
        "runner.ask.event.raise",
        &ask_of_mode(
            Rc::new(move |event: &Event| {
                runner_log(
                    &fake_event,
                    format!("event {}", runner_str(&runner_event_name(event)))
                        .into_bytes(),
                );
                Err(Vec::from(b"event-boom" as &[u8]))
            }),
            Mode::Interactive(runner_interactive_ask(&fake)),
            host.noninteractive_reply.clone(),
            host.auto_reply.clone(),
        ),
        &runner_req(b"r12", false),
    );

    // create + emit counting
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        None,
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    runner_flush(&fake, "runner.create");
    let callbacks = runner_captured(&fake);
    let item = InboxItem {
        id: Vec::from(b"in1" as &[u8]),
        session_id: Vec::from(b"ses1" as &[u8]),
        text: Vec::from(b"hi" as &[u8]),
        delivery: Delivery::Steer,
        seq: 7,
        time_created: 99,
    };
    for event in vec![
        RunnerEvent::PromptAdmitted(item.clone()),
        RunnerEvent::StepStarted {
            session_id: Vec::from(b"ses1" as &[u8]),
            step: 1,
            attempt: 1,
        },
        RunnerEvent::StepStarted {
            session_id: Vec::from(b"ses1" as &[u8]),
            step: 2,
            attempt: 1,
        },
        RunnerEvent::RetryScheduled {
            session_id: Vec::from(b"ses1" as &[u8]),
            attempt: 1,
            delay_ms: 250,
            error: runner_err1(),
        },
        RunnerEvent::AssistantMessage {
            session_id: Vec::from(b"ses1" as &[u8]),
            message: MessageProj {
                id: Vec::from(b"a1" as &[u8]),
                kind: Vec::from(b"assistant" as &[u8]),
            },
        },
        RunnerEvent::TitleGenerated {
            session_id: Vec::from(b"ses1" as &[u8]),
            title: Vec::from(b"T" as &[u8]),
        },
        RunnerEvent::PromptPromoted(item.clone()),
        RunnerEvent::Idle {
            session_id: Vec::from(b"ses1" as &[u8]),
            outcome: Vec::from(b"succeeded" as &[u8]),
            error: None,
        },
    ] {
        (callbacks.on_event)(event).unwrap();
    }
    runner_flush(&fake, "runner.emit");
    p("runner.emit.stats", &runner_stats_name(&stats(&t)));
    pb("runner.emit.last.none", last_compaction(&t).is_none());
    runner_try(
        &fake,
        "runner.create.ask",
        (callbacks.ask)(&runner_req(b"r20", false)).map(|(reply, feedback)| {
            format!(
                "{} feedback={}",
                runner_str(runner_reply_name(reply)),
                match &feedback {
                    Some(v) => runner_str(v),
                    None => "-".to_string(),
                }
            )
            .into_bytes()
        }),
    );
    fake.borrow_mut().raise_on_event =
        Some(Vec::from(b"observer-boom" as &[u8]));
    runner_try(
        &fake,
        "runner.emit.raise",
        (callbacks.on_event)(RunnerEvent::StepStarted {
            session_id: Vec::from(b"ses1" as &[u8]),
            step: 3,
            attempt: 1,
        })
        .map(|_| Vec::from(b"returned" as &[u8])),
    );
    fake.borrow_mut().raise_on_event = None;
    p(
        "runner.emit.raise.stats",
        &runner_stats_name(&stats(&t)),
    );
    runner_reset(&fake);
    {
        let mut inner = fake.borrow_mut();
        inner.sessions = vec![runner_session1(runner_default_model())];
        inner.create_suffix = Vec::from(
            b"agents=[] cwd=/x provider=p title=- formatter=- \
              tool_output=- tool_hooks=-" as &[u8],
        );
    }
    let t2 = create(
        runner_host(&fake),
        Surface::Tui,
        None,
        None,
        Mode::Interactive(runner_interactive_ask(&fake)),
    )
    .unwrap();
    runner_flush(&fake, "runner.create.default");
    (runner_captured(&fake).on_event)(RunnerEvent::TitleGenerated {
        session_id: Vec::from(b"ses1" as &[u8]),
        title: Vec::from(b"X" as &[u8]),
    })
    .unwrap();
    p(
        "runner.create.default.stats",
        &runner_stats_name(&stats(&t2)),
    );

    // maybe_compact branches
    let runner_compact_case = |label: &str,
                               sessions: Vec<RunnerSession>,
                               compaction: Option<CompactionConfig>,
                               plan: Option<CompactionPlan>,
                               reason: TriggerReason| {
        runner_reset(&fake);
        fake.borrow_mut().plan_value = plan;
        let t = runner_make_t(
            &fake,
            sessions,
            compaction,
            Mode::Noninteractive { auto: true },
            Surface::Run,
        );
        fake.borrow_mut().log.clear();
        runner_try(
            &fake,
            label,
            maybe_compact(&t, b"ses1", reason).map(|result| match result {
                CompactResult::Skipped => Vec::from(b"skipped" as &[u8]),
                CompactResult::Compacted(s) => {
                    let mut out = Vec::from(b"compacted:" as &[u8]);
                    out.extend_from_slice(&s);
                    out
                }
                CompactResult::Failed => Vec::from(b"failed" as &[u8]),
            }),
        );
        p(
            &format!("{}.stats", label),
            &runner_stats_name(&stats(&t)),
        );
        p(
            &format!("{}.last", label),
            &match last_compaction(&t) {
                None => Vec::from(b"none" as &[u8]),
                Some((sid, s)) => {
                    format!("{}:{}", runner_str(&sid), runner_str(&s)).into_bytes()
                }
            },
        );
    };
    let runner_proceed = |budget: i64,
                          split: Option<CompactionSplit>,
                          prompt: &[u8],
                          update: bool|
     -> CompactionPlan {
        CompactionPlan::Proceed {
            budget,
            split,
            prompt: Vec::from(prompt),
            update,
        }
    };
    let runner_split_some = |keep_id: Option<&[u8]>, kept: &[u8]| {
        Some(CompactionSplit {
            keep_id: keep_id.map(Vec::from),
            kept_text: Vec::from(kept),
        })
    };
    runner_compact_case(
        "runner.compact.noconfig",
        vec![runner_session1(runner_default_model())],
        None,
        None,
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.noconfig.nosession",
        Vec::new(),
        None,
        None,
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.config.nosession",
        Vec::new(),
        Some(runner_config(&fake, 0)),
        None,
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.plan.skipped",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Some(CompactionPlan::Skipped),
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.proceed.splitnone",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Some(runner_proceed(10, None, b"P1", false)),
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.proceed.some",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Some(runner_proceed(
            10,
            runner_split_some(Some(b"msg2"), b"kept"),
            b"P2",
            true,
        )),
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.proceed.summarize-none",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 1)),
        Some(runner_proceed(
            10,
            runner_split_some(None, b""),
            b"P3",
            false,
        )),
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.overflow",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Some(runner_proceed(
            5,
            runner_split_some(None, b""),
            b"P4",
            false,
        )),
        TriggerReason::OverflowTrigger,
    );
    runner_compact_case(
        "runner.compact.manual",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Some(runner_proceed(
            5,
            runner_split_some(None, b""),
            b"P5",
            false,
        )),
        TriggerReason::ManualTrigger,
    );
    runner_compact_case(
        "runner.compact.nomodel",
        vec![runner_session1(None)],
        Some(runner_config(&fake, 0)),
        Some(CompactionPlan::Skipped),
        TriggerReason::AutoTrigger,
    );
    runner_compact_case(
        "runner.compact.summarize.raise",
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 2)),
        Some(runner_proceed(
            5,
            runner_split_some(None, b""),
            b"P6",
            false,
        )),
        TriggerReason::AutoTrigger,
    );
    runner_reset(&fake);
    fake.borrow_mut().plan_raise = true;
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    runner_try(
        &fake,
        "runner.compact.plan.raise",
        maybe_compact(&t, b"ses1", TriggerReason::AutoTrigger).map(|result| {
            match result {
                CompactResult::Skipped => Vec::from(b"skipped" as &[u8]),
                CompactResult::Compacted(s) => s,
                CompactResult::Failed => Vec::from(b"failed" as &[u8]),
            }
        }),
    );
    runner_reset(&fake);
    fake.borrow_mut().estimate_raise = true;
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    runner_try(
        &fake,
        "runner.compact.estimate.raise",
        maybe_compact(&t, b"ses1", TriggerReason::AutoTrigger).map(|result| {
            match result {
                CompactResult::Skipped => Vec::from(b"skipped" as &[u8]),
                CompactResult::Compacted(s) => s,
                CompactResult::Failed => Vec::from(b"failed" as &[u8]),
            }
        }),
    );
    runner_reset(&fake);
    fake.borrow_mut().plan_value = Some(runner_proceed(
        5,
        runner_split_some(None, b""),
        b"PN",
        false,
    ));
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    runner_try(
        &fake,
        "runner.compact.now",
        compact_now(&t, b"ses1").map(|result| match result {
            CompactResult::Skipped => Vec::from(b"skipped" as &[u8]),
            CompactResult::Compacted(s) => {
                let mut out = Vec::from(b"compacted:" as &[u8]);
                out.extend_from_slice(&s);
                out
            }
            CompactResult::Failed => Vec::from(b"failed" as &[u8]),
        }),
    );

    // prompt / drain
    runner_reset(&fake);
    fake.borrow_mut().plan_value = Some(CompactionPlan::Skipped);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    runner_try(
        &fake,
        "runner.prompt.ok",
        prompt(&t, b"ses1", None, None, b"hello")
            .map(|result| runner_result_name(&result)),
    );
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    {
        let mut inner = fake.borrow_mut();
        inner.admit_mode = 1;
        inner.admit_error = Vec::from(b"admit-denied" as &[u8]);
    }
    runner_try(
        &fake,
        "runner.prompt.admit-error",
        prompt(&t, b"ses1", Some(b"msgX"), Some(Delivery::Queue), b"hello")
            .map(|result| runner_result_name(&result)),
    );
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        None,
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    {
        let mut inner = fake.borrow_mut();
        inner.drain_mode = 1;
        inner.drain_error = Vec::from(b"drain-denied" as &[u8]);
    }
    runner_try(
        &fake,
        "runner.prompt.drain-error",
        prompt(&t, b"ses1", None, None, b"hello")
            .map(|result| runner_result_name(&result)),
    );
    runner_reset(&fake);
    fake.borrow_mut().plan_value = Some(CompactionPlan::Skipped);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    runner_try(
        &fake,
        "runner.drain.default",
        drain(&t, b"ses1", None).map(|result| runner_result_name(&result)),
    );
    runner_try(
        &fake,
        "runner.drain.noqueue",
        drain(&t, b"ses1", Some(false))
            .map(|result| runner_result_name(&result)),
    );
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    {
        let mut inner = fake.borrow_mut();
        inner.admit_mode = 2;
        inner.admit_error = Vec::from(b"admit-boom" as &[u8]);
    }
    runner_try(
        &fake,
        "runner.prompt.admit.raise",
        prompt(&t, b"ses1", None, None, b"hello")
            .map(|result| runner_result_name(&result)),
    );

    // outcome mapping
    for (i, outcome) in runner_outcomes().iter().enumerate() {
        pi(
            &format!("runner.exit_code.{}", i),
            exit_code_of_outcome(outcome),
        );
        p(
            &format!("runner.exit_code.{}.name", i),
            &runner_outcome_name(outcome),
        );
    }
    for (i, outcome) in runner_outcomes().into_iter().enumerate() {
        runner_reset(&fake);
        let t = runner_make_t(
            &fake,
            vec![runner_session1(runner_default_model())],
            None,
            Mode::Noninteractive { auto: true },
            Surface::Run,
        );
        fake.borrow_mut().log.clear();
        fake.borrow_mut().drain_outcome = outcome;
        runner_try(
            &fake,
            &format!("runner.run_prompt.{}", i),
            run_prompt(&t, b"ses1", None, b"hi").map(|(code, result)| {
                format!(
                    "code={} {}",
                    code,
                    runner_str(&runner_result_name(&result))
                )
                .into_bytes()
            }),
        );
    }
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        None,
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    {
        let mut inner = fake.borrow_mut();
        inner.admit_mode = 1;
        inner.admit_error = Vec::from(b"nope" as &[u8]);
    }
    runner_try(
        &fake,
        "runner.run_prompt.error",
        run_prompt(&t, b"ses1", Some(b"m9"), b"hi").map(|(code, result)| {
            format!(
                "code={} {}",
                code,
                runner_str(&runner_result_name(&result))
            )
            .into_bytes()
        }),
    );

    // tui
    runner_reset(&fake);
    fake.borrow_mut().plan_value = Some(CompactionPlan::Skipped);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        Some(runner_config(&fake, 0)),
        Mode::Noninteractive { auto: true },
        Surface::Tui,
    );
    fake.borrow_mut().log.clear();
    runner_try(
        &fake,
        "runner.tui_submit",
        tui_submit(&t, b"ses1", b"steer-me")
            .map(|result| runner_result_name(&result)),
    );
    runner_try(
        &fake,
        "runner.tui_queue",
        tui_queue(&t, b"ses1", b"queue-me").map(|result| match result {
            Ok(item) => format!(
                "ok item={} delivery={} text={}",
                runner_str(&item.id),
                match item.delivery {
                    Delivery::Steer => "steer",
                    Delivery::Queue => "queue",
                },
                runner_str(&item.text)
            )
            .into_bytes(),
            Err(m) => {
                let mut out = Vec::from(b"error:" as &[u8]);
                out.extend_from_slice(&m);
                out
            }
        }),
    );
    {
        let mut inner = fake.borrow_mut();
        inner.admit_mode = 1;
        inner.admit_error = Vec::from(b"queue-denied" as &[u8]);
    }
    runner_try(
        &fake,
        "runner.tui_queue.error",
        tui_queue(&t, b"ses1", b"queue-me").map(|result| match result {
            Ok(item) => {
                let mut out = Vec::from(b"ok " as &[u8]);
                out.extend_from_slice(&item.id);
                out
            }
            Err(m) => {
                let mut out = Vec::from(b"error:" as &[u8]);
                out.extend_from_slice(&m);
                out
            }
        }),
    );

    // acp
    let runner_acp_cases: Vec<(Outcome, Option<&[u8]>, Option<&[u8]>)> = vec![
        (Outcome::Succeeded, None, None),
        (Outcome::NoWork, None, None),
        (Outcome::Interrupted, None, None),
        (Outcome::Declined, Some(b"length"), None),
        (Outcome::Failed(runner_err1()), None, None),
        (Outcome::Busy, None, None),
        (Outcome::Succeeded, Some(b"length"), None),
        (Outcome::Succeeded, Some(b"content-filter"), None),
        (
            Outcome::Succeeded,
            None,
            Some(b"provider.content-filter"),
        ),
        (Outcome::Succeeded, None, Some(b"aborted")),
        (
            Outcome::Failed(runner_err1()),
            Some(b"length"),
            Some(b"aborted"),
        ),
        (Outcome::Interrupted, Some(b"content-filter"), None),
        (Outcome::Succeeded, Some(b"stop"), Some(b"other")),
    ];
    for (i, (outcome, finish, error)) in runner_acp_cases.iter().enumerate() {
        runner_reset(&fake);
        let host = runner_host(&fake);
        runner_try(
            &fake,
            &format!("runner.acp_stop.{}", i),
            acp_stop_reason(&host, outcome, *finish, *error),
        );
    }
    runner_reset(&fake);
    fake.borrow_mut().raise_stop = Some(Vec::from(b"acp-boom" as &[u8]));
    let host = runner_host(&fake);
    runner_try(
        &fake,
        "runner.acp_stop.raise",
        acp_stop_reason(&host, &Outcome::Succeeded, None, None),
    );
    for (i, outcome) in runner_outcomes().into_iter().enumerate() {
        runner_reset(&fake);
        let t = runner_make_t(
            &fake,
            vec![runner_session1(runner_default_model())],
            None,
            Mode::Noninteractive { auto: true },
            Surface::Acp,
        );
        fake.borrow_mut().log.clear();
        fake.borrow_mut().drain_outcome = outcome;
        runner_try(
            &fake,
            &format!("runner.acp_prompt.{}", i),
            acp_prompt(&t, b"ses1", b"hi").map(|result| match result {
                Ok((outcome, reason)) => format!(
                    "{} reason={}",
                    runner_str(&runner_outcome_name(&outcome)),
                    runner_str(&reason)
                )
                .into_bytes(),
                Err(m) => {
                    let mut out = Vec::from(b"error:" as &[u8]);
                    out.extend_from_slice(&m);
                    out
                }
            }),
        );
    }
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        None,
        Mode::Noninteractive { auto: true },
        Surface::Acp,
    );
    fake.borrow_mut().log.clear();
    {
        let mut inner = fake.borrow_mut();
        inner.admit_mode = 1;
        inner.admit_error = Vec::from(b"acp-denied" as &[u8]);
    }
    runner_try(
        &fake,
        "runner.acp_prompt.error",
        acp_prompt(&t, b"ses1", b"hi").map(|result| match result {
            Ok((outcome, reason)) => format!(
                "{} {}",
                runner_str(&runner_outcome_name(&outcome)),
                runner_str(&reason)
            )
            .into_bytes(),
            Err(m) => {
                let mut out = Vec::from(b"error:" as &[u8]);
                out.extend_from_slice(&m);
                out
            }
        }),
    );

    // interrupt/is_active/pending passthrough
    runner_reset(&fake);
    let t = runner_make_t(
        &fake,
        vec![runner_session1(runner_default_model())],
        None,
        Mode::Noninteractive { auto: true },
        Surface::Run,
    );
    fake.borrow_mut().log.clear();
    {
        let mut inner = fake.borrow_mut();
        inner.interrupt_mode = 1;
        inner.is_active_mode = 1;
        inner.pending_mode = 1;
    }
    pb("runner.interrupt.ses1", interrupt(&t, b"ses1").unwrap());
    pb("runner.interrupt.other", interrupt(&t, b"ses2").unwrap());
    pb("runner.is_active", is_active(&t, b"ses1").unwrap());
    let runner_pending = pending(&t, b"ses1").unwrap();
    let runner_pending_parts: Vec<String> = runner_pending
        .iter()
        .map(|item| {
            format!("{}:{}", runner_str(&item.id), runner_str(&item.text))
        })
        .collect();
    p(
        "runner.pending",
        runner_pending_parts.join(",").as_bytes(),
    );
    runner_flush(&fake, "runner.passthrough");
}

// Slice 28 differential driver (Rattle side): generation.
// Scenario-for-scenario mirror of
// slice28_generation_oracle.inc (probe scenarios plus
// x01-x20 counterexample supplements). Expects the driver
// root to declare pub mod generation; pub mod json; and
// the hex/p/pi/pb print helpers before this file.

use std::cell::RefCell;
use std::rc::Rc;

use crate::generation::{
    Error, Observation, Outcome, Polling, Route, Running, Started, Status,
    WaitResult,
};

fn s28_pf(label: &str, f: f64) {
    p(label, (f.to_bits() as i64).to_string().as_bytes());
}

fn s28_pfo(label: &str, value: Option<f64>) {
    match value {
        None => p(label, b"<none>"),
        Some(f) => s28_pf(label, f),
    }
}

fn s28_err_repr(e: &Error) -> Vec<u8> {
    fn opt_s(value: &Option<Vec<u8>>) -> Vec<u8> {
        match value {
            None => b"<none>".to_vec(),
            Some(s) => s.clone(),
        }
    }
    let timeout = match e.timeout_ms {
        None => b"<none>".to_vec(),
        Some(i) => i.to_string().into_bytes(),
    };
    let parts: Vec<Vec<u8>> = vec![
        e.tag.clone(),
        e.message.clone(),
        opt_s(&e.problem),
        opt_s(&e.scope),
        timeout,
        if e.retryable {
            b"true".to_vec()
        } else {
            b"false".to_vec()
        },
    ];
    let mut out: Vec<u8> = Vec::new();
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.push(b'|');
        }
        out.extend_from_slice(part);
    }
    out
}

fn s28_pe(label: &str, e: &Error) {
    p(label, &s28_err_repr(e));
}

fn s28_running_empty() -> Running {
    generation::running(
        None, None, None, None, None, None, None, None, None, None, None,
        None, None,
    )
}

fn s28_running_prog(progress: Option<f64>) -> Running {
    generation::running(
        progress, None, None, None, None, None, None, None, None, None,
        None, None, None,
    )
}

fn s28_section1() {
    s28_pe(
        "e01",
        &generation::make_error(
            b"T".to_vec(),
            b"m".to_vec(),
            None,
            None,
            None,
            false,
        ),
    );
    s28_pe(
        "e02",
        &generation::make_error(
            b"T".to_vec(),
            b"m".to_vec(),
            Some(b"p".to_vec()),
            Some(b"s".to_vec()),
            Some(42),
            true,
        ),
    );
    s28_pe(
        "e03",
        &generation::make_error(
            Vec::new(),
            Vec::new(),
            None,
            None,
            None,
            true,
        ),
    );
    s28_pe(
        "e04",
        &generation::make_error(
            b"T".to_vec(),
            b"m".to_vec(),
            None,
            None,
            Some(-7),
            false,
        ),
    );
    let statuses: Vec<(&str, Status)> = vec![
        ("running", Status::Running(s28_running_empty())),
        ("completed", Status::Completed),
        (
            "failed",
            Status::Failed(generation::make_error(
                b"X".to_vec(),
                b"y".to_vec(),
                None,
                None,
                None,
                false,
            )),
        ),
        ("cancelled", Status::Cancelled),
        ("expired", Status::Expired),
    ];
    for (name, st) in &statuses {
        p(&format!("st-{}", name), &generation::status_name(st));
        pb(&format!("term-{}", name), generation::is_terminal(st));
    }
    p(
        "obs-empty",
        &json::to_string(&generation::observation_json(
            &generation::observation(b"id1".to_vec(), &s28_running_empty()),
        )),
    );
    let full = generation::running(
        Some(0.5),
        Some(2.0),
        Some(4.0),
        Some(12.5),
        Some(30.0),
        Some(3.0),
        Some(9.0),
        Some(b"render".to_vec()),
        Some(7.0),
        Some(10.0),
        Some(1.0),
        Some(2.0),
        Some(vec![b"u1".to_vec(), b"u2".to_vec()]),
    );
    p(
        "obs-full",
        &json::to_string(&generation::observation_json(
            &generation::observation(b"id2".to_vec(), &full),
        )),
    );
    let preview_empty = generation::running(
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        Some(Vec::new()),
    );
    p(
        "obs-preview-empty",
        &json::to_string(&generation::observation_json(
            &generation::observation(Vec::new(), &preview_empty),
        )),
    );
    let escapes = generation::running(
        None,
        None,
        None,
        None,
        None,
        None,
        None,
        Some(b"p\nq".to_vec()),
        None,
        None,
        None,
        None,
        Some(vec![vec![0xfe, b'x']]),
    );
    p(
        "obs-escapes",
        &json::to_string(&generation::observation_json(
            &generation::observation(
                vec![b'a', b'"', b'b', b'\\', b'c', 0x01, 0xff],
                &escapes,
            ),
        )),
    );
    let g_values: Vec<f64> = vec![
        0.0,
        -0.0,
        0.5,
        1.0 / 3.0,
        123456.0,
        1234567.0,
        100000.0,
        999999.0,
        9999999.0,
        0.0001,
        0.00001,
        1e20,
        1e-20,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NAN,
        2.5,
        123.456,
        0.000123456,
        999999.5,
        -1.5,
        1e6,
        1e-4,
        9.999999e5,
        0.1,
    ];
    for (i, v) in g_values.iter().enumerate() {
        p(
            &format!("g{:02}", i),
            &json::to_string(&generation::observation_json(
                &generation::observation(
                    b"i".to_vec(),
                    &s28_running_prog(Some(*v)),
                ),
            )),
        );
    }
}

fn s28_section2() {
    let inputs: Vec<&[u8]> = vec![
        b"0",
        b"5",
        b"5.",
        b".5",
        b"+5",
        b"-5",
        b"-0",
        b"1e3",
        b"1e-3",
        b"0x10",
        b"0x1p4",
        b"1_000",
        b"inf",
        b"-inf",
        b"infinity",
        b"nan",
        b" 5 ",
        b"\t5\n",
        b"\x0c5\x0c",
        b"\x0b5",
        b"5 seconds",
        b"5 second",
        b"5 s",
        b"5 ms",
        b"5 millis",
        b"5 milli",
        b"5 us",
        b"5 micros",
        b"5 micro",
        b"5 ns",
        b"5 nanos",
        b"5 nano",
        b"5 m",
        b"5 minutes",
        b"5 minute",
        b"5 h",
        b"5 hours",
        b"5 hour",
        b"5 d",
        b"5 days",
        b"5 day",
        b"5 w",
        b"5 weeks",
        b"5 week",
        b"5  seconds",
        b" 5 seconds ",
        b"5\tseconds",
        b"5 seconds extra",
        b"seconds",
        b"5 sec",
        b"5 S",
        b"5 Seconds",
        b"5.5s",
        b"",
        b" ",
        b"abc",
        b"5 abc",
        b"-2 minutes",
        b"1e308 weeks",
        b"1e-320 ns",
        b"0.1 ms",
        b"2.5 hours",
        b"5. seconds",
        b".5 s",
        b"+.5 s",
        b"0x1p4 s",
        b"1_0 s",
        b"inf s",
        b"nan s",
        b"-inf s",
        b"5\xc2\xa0seconds",
        b"5 seconds\t",
        b"5 \t seconds",
        b"5  ",
        b"0 seconds",
        b"-0 seconds",
        b"1e2 ms",
        b"5e-3 seconds",
    ];
    for (i, s) in inputs.iter().enumerate() {
        s28_pfo(
            &format!("dur{:02}", i),
            generation::duration_of_string(s),
        );
    }
}

fn s28_section3() {
    let values: Vec<f64> = vec![
        0.0,
        -0.0,
        -1.0,
        -1000.0,
        f64::NAN,
        f64::INFINITY,
        f64::NEG_INFINITY,
        0.0001,
        0.0004,
        0.001,
        0.0015,
        0.01,
        0.1,
        0.5,
        0.999,
        0.9999,
        1.0,
        1.5,
        1.0004,
        1.001,
        1.010,
        1.100,
        9.9999,
        999.0,
        999.5,
        999.9999,
        1000.0,
        1500.0,
        59999.0,
        60000.0,
        90000.0,
        61000.0,
        3599999.0,
        3600000.0,
        5400000.0,
        86399999.0,
        86400000.0,
        129600000.0,
        604800000.0,
        1e12,
        86400000.0 * 4611686018427387904.0,
        86400000.0 * 1e10,
        123456789.0,
        0.0000001,
        5e-7,
        0.0025,
        2.675,
        1.0005,
        60000.5,
        3600000.0 * 1.0004,
        999.9,
        86400000.0 * 2.5,
        0.0009,
        0.0014,
        59999.9,
        3600000.0 * 1.5,
        1000.0 * 1.0004,
    ];
    for (i, v) in values.iter().enumerate() {
        p(&format!("fmt{:02}", i), &generation::format_duration(*v));
    }
}

fn s28_ppoll(label: &str, result: Result<Polling, Error>) {
    match result {
        Ok(pol) => {
            let text = format!(
                "{}/{}",
                pol.interval_ms.to_bits() as i64,
                pol.timeout_ms.to_bits() as i64
            );
            p(label, text.as_bytes());
        }
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&s28_err_repr(&e));
            p(label, &out);
        }
    }
}

fn s28_section4() {
    s28_ppoll("poll01", generation::polling(None, None));
    s28_ppoll("poll02", generation::polling(Some(b"2 seconds"), None));
    s28_ppoll("poll03", generation::polling(None, Some(b"2 minutes")));
    s28_ppoll(
        "poll04",
        generation::polling(Some(b"100"), Some(b"200")),
    );
    s28_ppoll("poll05", generation::polling(Some(b"bogus"), None));
    s28_ppoll("poll06", generation::polling(None, Some(b"bogus")));
    s28_ppoll(
        "poll07",
        generation::polling(Some(b"bad1"), Some(b"bad2")),
    );
    s28_ppoll(
        "poll08",
        generation::polling(Some(b" 5 parsecs "), None),
    );
    s28_ppoll("poll09", generation::polling(Some(b""), None));
    s28_ppoll("poll10", generation::polling(Some(b"0"), Some(b"0")));
    s28_ppoll(
        "poll11",
        generation::polling(Some(b"-5 seconds"), None),
    );
    s28_ppoll(
        "poll12",
        generation::polling(Some(b"nan"), Some(b"inf")),
    );
    s28_ppoll("poll13", generation::polling(None, Some(b"-1")));
    s28_pf("poll-default-i", generation::default_polling().interval_ms);
    s28_pf("poll-default-t", generation::default_polling().timeout_ms);
    s28_pf("cancel-timeout", generation::cancel_timeout_ms());
    let toes: Vec<(&[u8], f64)> = vec![
        (b"gen1", 600000.0),
        (b"", 1000.0),
        (b"a b", 0.0),
        (b"x", -5.0),
        (b"x", 0.1),
        (b"x", 999.1),
        (b"x", f64::NAN),
        (b"x", f64::INFINITY),
        (b"x", 1e20),
        (b"x", 4611686018427387904.0),
        (b"x", -0.0),
        (b"\xffid", 1500.0),
        (b"x", 0.5),
        (b"x", 86399999.0),
    ];
    for (i, (id, t)) in toes.iter().enumerate() {
        s28_pe(
            &format!("toe{:02}", i),
            &generation::timeout_error(id, *t),
        );
    }
}

// ---------- drive / wait / result_events harness ----------

#[derive(Clone, Drop)]
enum S28SItem {
    Run(Option<f64>),
    RunFull,
    Completed,
    Failed(Vec<u8>),
    Cancelled,
    Expired,
    Hang,
    Raise(Vec<u8>),
}

#[derive(Clone, Drop)]
enum S28RItem {
    Ok(Vec<u8>),
    Err(Vec<u8>),
    Hang,
    Raise(Vec<u8>),
}

#[derive(Clone, Drop)]
enum S28CItem {
    None,
    Ok,
    Err,
    Hang,
    Raise(Vec<u8>),
}

#[derive(Clone, Copy, Drop)]
enum S28Init {
    Run,
    Completed,
    Failed,
    Cancelled,
    Expired,
}

#[derive(Clone, Copy, Drop)]
enum S28Mode {
    Drive,
    Wait,
    Events,
    EventsRaise,
}

#[derive(Drop)]
struct S28Cfg {
    init: S28Init,
    statuses: Vec<S28SItem>,
    repeat: bool,
    result: S28RItem,
    cancel: S28CItem,
    interval: f64,
    timeout: f64,
    interrupt: Option<f64>,
    take: Option<i64>,
    emit_raise: Option<i64>,
    mode: S28Mode,
}

fn s28_cfg() -> S28Cfg {
    S28Cfg {
        init: S28Init::Run,
        statuses: Vec::new(),
        repeat: false,
        result: S28RItem::Ok(b"v".to_vec()),
        cancel: S28CItem::Ok,
        interval: 100.0,
        timeout: 1000.0,
        interrupt: None,
        take: None,
        emit_raise: None,
        mode: S28Mode::Drive,
    }
}

fn s28_with_init(mut c: S28Cfg, v: S28Init) -> S28Cfg {
    c.init = v;
    c
}
fn s28_with_statuses(mut c: S28Cfg, v: Vec<S28SItem>) -> S28Cfg {
    c.statuses = v;
    c
}
fn s28_with_repeat(mut c: S28Cfg, v: bool) -> S28Cfg {
    c.repeat = v;
    c
}
fn s28_with_result(mut c: S28Cfg, v: S28RItem) -> S28Cfg {
    c.result = v;
    c
}
fn s28_with_cancel(mut c: S28Cfg, v: S28CItem) -> S28Cfg {
    c.cancel = v;
    c
}
fn s28_with_interval(mut c: S28Cfg, v: f64) -> S28Cfg {
    c.interval = v;
    c
}
fn s28_with_timeout(mut c: S28Cfg, v: f64) -> S28Cfg {
    c.timeout = v;
    c
}
fn s28_with_interrupt(mut c: S28Cfg, v: Option<f64>) -> S28Cfg {
    c.interrupt = v;
    c
}
fn s28_with_take(mut c: S28Cfg, v: Option<i64>) -> S28Cfg {
    c.take = v;
    c
}
fn s28_with_emit_raise(mut c: S28Cfg, v: Option<i64>) -> S28Cfg {
    c.emit_raise = v;
    c
}
fn s28_with_mode(mut c: S28Cfg, v: S28Mode) -> S28Cfg {
    c.mode = v;
    c
}

#[derive(Drop)]
struct S28Counters {
    status: i64,
    result: i64,
    cancel: i64,
    emit: i64,
    expand: i64,
    emits: Vec<Vec<u8>>,
}

#[derive(Drop)]
struct S28Script {
    items: Vec<S28SItem>,
    idx: usize,
    last: S28SItem,
}

fn s28_outcome_repr(outcome: WaitResult<Vec<u8>>) -> Vec<u8> {
    match outcome {
        WaitResult::Done(v) => {
            let mut out = b"Done:".to_vec();
            out.extend_from_slice(&v);
            out
        }
        WaitResult::FailedWith(e) => {
            let mut out = b"Failed:".to_vec();
            out.extend_from_slice(&s28_err_repr(&e));
            out
        }
        WaitResult::Interrupted => b"Interrupted".to_vec(),
    }
}

fn s28_raised(payload: Vec<u8>) -> Vec<u8> {
    let mut out = b"Raised:".to_vec();
    out.extend_from_slice(&payload);
    out
}

fn s28_sc(label: &str, cfg: S28Cfg) {
    let counters = Rc::new(RefCell::new(S28Counters {
        status: 0,
        result: 0,
        cancel: 0,
        emit: 0,
        expand: 0,
        emits: Vec::new(),
    }));
    let script = Rc::new(RefCell::new(S28Script {
        items: cfg.statuses.clone(),
        idx: 0,
        last: S28SItem::Hang,
    }));
    let repeat = cfg.repeat;
    let c_status = counters.clone();
    let s_status = script.clone();
    let status_fn = move || {
        c_status.borrow_mut().status += 1;
        let item = {
            let mut sc = s_status.borrow_mut();
            if sc.idx < sc.items.len() {
                let item = sc.items[sc.idx].clone();
                sc.idx += 1;
                sc.last = item.clone();
                item
            } else if repeat {
                sc.last.clone()
            } else {
                S28SItem::Hang
            }
        };
        match item {
            S28SItem::Run(prog) => {
                Ok(Outcome::Ready(Status::Running(s28_running_prog(prog))))
            }
            S28SItem::RunFull => Ok(Outcome::Ready(Status::Running(
                generation::running(
                    Some(0.25),
                    None,
                    None,
                    None,
                    None,
                    Some(3.0),
                    None,
                    Some(b"ph".to_vec()),
                    Some(7.0),
                    None,
                    None,
                    None,
                    Some(vec![b"pv".to_vec()]),
                ),
            ))),
            S28SItem::Completed => Ok(Outcome::Ready(Status::Completed)),
            S28SItem::Failed(tag) => Ok(Outcome::Ready(Status::Failed(
                generation::make_error(
                    tag,
                    b"status-fail".to_vec(),
                    None,
                    None,
                    None,
                    false,
                ),
            ))),
            S28SItem::Cancelled => Ok(Outcome::Ready(Status::Cancelled)),
            S28SItem::Expired => Ok(Outcome::Ready(Status::Expired)),
            S28SItem::Hang => Ok(Outcome::Hang),
            S28SItem::Raise(msg) => Err(msg),
        }
    };
    let result_item = cfg.result.clone();
    let c_result = counters.clone();
    let result_fn = move || {
        c_result.borrow_mut().result += 1;
        match &result_item {
            S28RItem::Ok(v) => Ok(Outcome::Ready(Ok(v.clone()))),
            S28RItem::Err(tag) => Ok(Outcome::Ready(Err(
                generation::make_error(
                    tag.clone(),
                    b"result-fail".to_vec(),
                    None,
                    None,
                    None,
                    false,
                ),
            ))),
            S28RItem::Hang => Ok(Outcome::Hang),
            S28RItem::Raise(msg) => Err(msg.clone()),
        }
    };
    let cancel_item = cfg.cancel.clone();
    let c_cancel = counters.clone();
    let cancel_fn = move || {
        c_cancel.borrow_mut().cancel += 1;
        match &cancel_item {
            S28CItem::Ok => Ok(Outcome::Ready(Ok(()))),
            S28CItem::Err => Ok(Outcome::Ready(Err(generation::make_error(
                b"CancelErr".to_vec(),
                b"no".to_vec(),
                None,
                None,
                None,
                false,
            )))),
            S28CItem::Hang => Ok(Outcome::Hang),
            S28CItem::Raise(msg) => Err(msg.clone()),
            S28CItem::None => Ok(Outcome::Ready(Ok(()))),
        }
    };
    let cancel_opt = match cfg.cancel {
        S28CItem::None => None,
        _ => Some(cancel_fn),
    };
    let initial = match cfg.init {
        S28Init::Run => Status::Running(s28_running_prog(Some(0.1))),
        S28Init::Completed => Status::Completed,
        S28Init::Failed => Status::Failed(generation::make_error(
            b"InitFail".to_vec(),
            b"i".to_vec(),
            None,
            None,
            None,
            false,
        )),
        S28Init::Cancelled => Status::Cancelled,
        S28Init::Expired => Status::Expired,
    };
    let mut started = Started {
        id: b"gen9".to_vec(),
        status: initial,
        route: Route {
            status: status_fn,
            result: result_fn,
            cancel: cancel_opt,
        },
    };
    let poll = Polling {
        interval_ms: cfg.interval,
        timeout_ms: cfg.timeout,
    };
    let emit_raise = cfg.emit_raise;
    let c_emit = counters.clone();
    let mut emit_fn = move |obs: Observation| {
        let count = {
            let mut c = c_emit.borrow_mut();
            c.emit += 1;
            c.emit
        };
        if let Some(n) = emit_raise {
            if count == n {
                return Err(b"emit-boom".to_vec());
            }
        }
        let text = json::to_string(&generation::observation_json(&obs));
        c_emit.borrow_mut().emits.push(text);
        Ok(())
    };
    let body = match cfg.mode {
        S28Mode::Drive => match generation::drive(
            Some(poll),
            cfg.interrupt,
            cfg.take,
            &mut emit_fn,
            &mut started,
        ) {
            Ok(outcome) => s28_outcome_repr(outcome),
            Err(payload) => s28_raised(payload),
        },
        S28Mode::Wait => {
            match generation::wait(Some(poll), cfg.interrupt, &mut started) {
                Ok(outcome) => s28_outcome_repr(outcome),
                Err(payload) => s28_raised(payload),
            }
        }
        S28Mode::Events | S28Mode::EventsRaise => {
            let raise = match cfg.mode {
                S28Mode::EventsRaise => true,
                _ => false,
            };
            let c_expand = counters.clone();
            let mut expand_fn = move |mut v: Vec<u8>| {
                c_expand.borrow_mut().expand += 1;
                if raise {
                    Err(b"expand-boom".to_vec())
                } else {
                    v.extend_from_slice(b"-x");
                    Ok(v)
                }
            };
            match generation::result_events(
                Some(poll),
                cfg.interrupt,
                cfg.take,
                &mut started,
                &mut expand_fn,
            ) {
                Ok((observations, outcome)) => {
                    let mut out = b"obs[".to_vec();
                    for (i, obs) in observations.iter().enumerate() {
                        if i > 0 {
                            out.push(b';');
                        }
                        out.extend_from_slice(&json::to_string(
                            &generation::observation_json(obs),
                        ));
                    }
                    out.push(b']');
                    out.extend_from_slice(&s28_outcome_repr(outcome));
                    out
                }
                Err(payload) => s28_raised(payload),
            }
        }
    };
    let c = counters.borrow();
    let emits_repr = if c.emits.len() <= 10 {
        let mut out: Vec<u8> = Vec::new();
        for (i, e) in c.emits.iter().enumerate() {
            if i > 0 {
                out.push(b';');
            }
            out.extend_from_slice(e);
        }
        out
    } else {
        let mut out = format!("n={} first=", c.emits.len()).into_bytes();
        out.extend_from_slice(&c.emits[0]);
        out.extend_from_slice(b" last=");
        out.extend_from_slice(&c.emits[c.emits.len() - 1]);
        out
    };
    let mut out = body;
    out.extend_from_slice(
        format!(
            "|status={}|result={}|cancel={}|emit={}|expand={}|emits=",
            c.status, c.result, c.cancel, c.emit, c.expand
        )
        .as_bytes(),
    );
    out.extend_from_slice(&emits_repr);
    p(label, &out);
}

fn s28_section5() {
    use S28CItem as C;
    use S28Init as I;
    use S28Mode as M;
    use S28RItem as R;
    use S28SItem as S;
    s28_sc("d01", s28_with_init(s28_cfg(), I::Completed));
    s28_sc("d02", s28_with_init(s28_cfg(), I::Failed));
    s28_sc(
        "d03",
        s28_with_result(
            s28_with_init(s28_cfg(), I::Cancelled),
            R::Err(b"R1".to_vec()),
        ),
    );
    s28_sc(
        "d04",
        s28_with_result(s28_with_init(s28_cfg(), I::Expired), R::Hang),
    );
    s28_sc(
        "d05",
        s28_with_interrupt(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            Some(500.0),
        ),
    );
    s28_sc(
        "d06",
        s28_with_interrupt(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            Some(1000.0),
        ),
    );
    s28_sc(
        "d07",
        s28_with_interrupt(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            Some(1001.0),
        ),
    );
    s28_sc(
        "d08",
        s28_with_interrupt(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            Some(0.0),
        ),
    );
    s28_sc(
        "d09",
        s28_with_interrupt(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            Some(-5.0),
        ),
    );
    s28_sc(
        "d10",
        s28_with_statuses(s28_cfg(), vec![S::Completed]),
    );
    s28_sc(
        "d11",
        s28_with_statuses(
            s28_cfg(),
            vec![S::Run(Some(0.2)), S::Run(None), S::Completed],
        ),
    );
    s28_sc(
        "d12",
        s28_with_timeout(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            250.0,
        ),
    );
    s28_sc(
        "d13",
        s28_with_timeout(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            200.0,
        ),
    );
    s28_sc(
        "d14",
        s28_with_timeout(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            0.0,
        ),
    );
    s28_sc(
        "d15",
        s28_with_timeout(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            -100.0,
        ),
    );
    s28_sc(
        "d16",
        s28_with_take(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                f64::NAN,
            ),
            Some(2),
        ),
    );
    s28_sc(
        "d17",
        s28_with_interval(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            f64::NAN,
        ),
    );
    s28_sc(
        "d18",
        s28_with_interval(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            f64::INFINITY,
        ),
    );
    s28_sc(
        "d19",
        s28_with_interval(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            5000.0,
        ),
    );
    s28_sc(
        "d20",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                10000.0,
            ),
            Some(250.0),
        ),
    );
    s28_sc(
        "d21",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                10000.0,
            ),
            Some(200.0),
        ),
    );
    s28_sc(
        "d22",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                250.0,
            ),
            Some(0.0),
        ),
    );
    s28_sc(
        "d23",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                10000.0,
            ),
            Some(100.0),
        ),
    );
    s28_sc(
        "d24",
        s28_with_interrupt(
            s28_with_statuses(s28_cfg(), vec![S::Hang]),
            Some(500.0),
        ),
    );
    s28_sc("d25", s28_with_statuses(s28_cfg(), vec![S::Hang]));
    s28_sc(
        "d26",
        s28_with_interrupt(
            s28_with_statuses(s28_cfg(), vec![S::Hang]),
            Some(1500.0),
        ),
    );
    s28_sc(
        "d27",
        s28_with_interrupt(
            s28_with_statuses(s28_cfg(), vec![S::Hang]),
            Some(1000.0),
        ),
    );
    s28_sc(
        "d28",
        s28_with_interrupt(
            s28_with_statuses(s28_cfg(), vec![S::Run(None), S::Hang]),
            Some(150.0),
        ),
    );
    s28_sc(
        "d29",
        s28_with_interrupt(
            s28_with_result(
                s28_with_statuses(s28_cfg(), vec![S::Completed]),
                R::Hang,
            ),
            Some(50.0),
        ),
    );
    s28_sc(
        "d30",
        s28_with_interrupt(
            s28_with_result(
                s28_with_statuses(
                    s28_cfg(),
                    vec![S::Run(None), S::Completed],
                ),
                R::Hang,
            ),
            Some(50.0),
        ),
    );
    s28_sc(
        "d31",
        s28_with_take(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            Some(1),
        ),
    );
    s28_sc(
        "d32",
        s28_with_take(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            Some(2),
        ),
    );
    s28_sc(
        "d33",
        s28_with_take(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            Some(0),
        ),
    );
    s28_sc(
        "d34",
        s28_with_take(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            Some(-3),
        ),
    );
    s28_sc(
        "d35",
        s28_with_take(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Completed],
            ),
            Some(5),
        ),
    );
    s28_sc(
        "d36",
        s28_with_take(s28_with_init(s28_cfg(), I::Completed), Some(1)),
    );
    s28_sc(
        "d37",
        s28_with_interrupt(
            s28_with_take(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(2),
            ),
            Some(150.0),
        ),
    );
    s28_sc(
        "d38",
        s28_with_cancel(
            s28_with_take(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(1),
            ),
            C::Hang,
        ),
    );
    s28_sc(
        "d39",
        s28_with_cancel(
            s28_with_interrupt(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(150.0),
            ),
            C::Err,
        ),
    );
    s28_sc(
        "d40",
        s28_with_cancel(
            s28_with_take(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(1),
            ),
            C::Raise(b"cancel-boom".to_vec()),
        ),
    );
    s28_sc(
        "d41",
        s28_with_cancel(
            s28_with_interrupt(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(150.0),
            ),
            C::None,
        ),
    );
    s28_sc(
        "d42",
        s28_with_cancel(
            s28_with_interrupt(
                s28_with_statuses(s28_cfg(), vec![S::Hang]),
                Some(500.0),
            ),
            C::Raise(b"cancel-boom".to_vec()),
        ),
    );
    s28_sc(
        "d43",
        s28_with_statuses(
            s28_cfg(),
            vec![S::Raise(b"status-boom".to_vec())],
        ),
    );
    s28_sc(
        "d44",
        s28_with_statuses(
            s28_cfg(),
            vec![S::Run(None), S::Raise(b"status-boom".to_vec())],
        ),
    );
    s28_sc(
        "d45",
        s28_with_result(
            s28_with_init(s28_cfg(), I::Completed),
            R::Raise(b"result-boom".to_vec()),
        ),
    );
    s28_sc(
        "d46",
        s28_with_result(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Completed],
            ),
            R::Raise(b"result-boom".to_vec()),
        ),
    );
    s28_sc(
        "d47",
        s28_with_emit_raise(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Completed],
            ),
            Some(1),
        ),
    );
    s28_sc(
        "d48",
        s28_with_emit_raise(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Run(None), S::Completed],
            ),
            Some(2),
        ),
    );
    s28_sc(
        "d49",
        s28_with_mode(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(Some(0.5)), S::Completed],
            ),
            M::Events,
        ),
    );
    s28_sc(
        "d50",
        s28_with_mode(
            s28_with_result(
                s28_with_statuses(
                    s28_cfg(),
                    vec![S::Run(None), S::Completed],
                ),
                R::Err(b"R2".to_vec()),
            ),
            M::Events,
        ),
    );
    s28_sc(
        "d51",
        s28_with_mode(
            s28_with_take(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(1),
            ),
            M::Events,
        ),
    );
    s28_sc(
        "d52",
        s28_with_mode(
            s28_with_statuses(s28_cfg(), vec![S::Completed]),
            M::EventsRaise,
        ),
    );
    s28_sc(
        "d53",
        s28_with_mode(s28_with_init(s28_cfg(), I::Completed), M::Events),
    );
    s28_sc(
        "d54",
        s28_with_mode(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Run(None), S::Completed],
            ),
            M::Wait,
        ),
    );
    s28_sc(
        "d55",
        s28_with_statuses(s28_cfg(), vec![S::Failed(b"SF".to_vec())]),
    );
    s28_sc(
        "d56",
        s28_with_result(
            s28_with_statuses(s28_cfg(), vec![S::Failed(b"SF".to_vec())]),
            R::Err(b"R3".to_vec()),
        ),
    );
    s28_sc(
        "d57",
        s28_with_result(
            s28_with_statuses(s28_cfg(), vec![S::Cancelled]),
            R::Err(b"R4".to_vec()),
        ),
    );
    s28_sc(
        "d58",
        s28_with_result(
            s28_with_statuses(s28_cfg(), vec![S::Expired]),
            R::Hang,
        ),
    );
    s28_sc(
        "d59",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                f64::INFINITY,
            ),
            Some(300.0),
        ),
    );
    s28_sc(
        "d60",
        s28_with_timeout(
            s28_with_interval(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                5000.0,
            ),
            1.0,
        ),
    );
    s28_sc(
        "d61",
        s28_with_timeout(
            s28_with_interval(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                0.25,
            ),
            0.5,
        ),
    );
    s28_sc(
        "d62",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_interval(
                    s28_with_repeat(
                        s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                        true,
                    ),
                    0.25,
                ),
                10.0,
            ),
            Some(0.3),
        ),
    );
    s28_sc(
        "d63",
        s28_with_statuses(s28_cfg(), vec![S::RunFull, S::Completed]),
    );
    s28_sc(
        "d64",
        s28_with_mode(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                250.0,
            ),
            M::Wait,
        ),
    );
    s28_sc(
        "d65",
        s28_with_interrupt(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            Some(50.0),
        ),
    );
    s28_sc(
        "d66",
        s28_with_cancel(
            s28_with_take(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(1),
            ),
            C::None,
        ),
    );
    s28_sc(
        "d67",
        s28_with_timeout(
            s28_with_interval(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                5000.0,
            ),
            600000.0,
        ),
    );
    s28_sc(
        "d68",
        s28_with_timeout(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            100.0,
        ),
    );
    s28_sc(
        "d69",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                200.0,
            ),
            Some(200.0),
        ),
    );
    s28_sc(
        "d70",
        s28_with_interrupt(
            s28_with_statuses(s28_cfg(), vec![S::Run(None), S::Hang]),
            Some(100.0),
        ),
    );
    s28_sc(
        "d71",
        s28_with_take(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Completed],
            ),
            Some(2),
        ),
    );
    s28_sc(
        "d72",
        s28_with_result(
            s28_with_mode(
                s28_with_statuses(
                    s28_cfg(),
                    vec![S::Failed(b"SF".to_vec())],
                ),
                M::Events,
            ),
            R::Err(b"R5".to_vec()),
        ),
    );
    s28_sc(
        "d73",
        s28_with_take(
            s28_with_statuses(s28_cfg(), vec![S::Completed]),
            Some(0),
        ),
    );
    s28_sc(
        "d74",
        s28_with_take(s28_with_statuses(s28_cfg(), vec![S::Hang]), Some(1)),
    );
    s28_sc(
        "d75",
        s28_with_timeout(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            0.0,
        ),
    );
    s28_sc(
        "d76",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_result(
                    s28_with_init(s28_cfg(), I::Completed),
                    R::Hang,
                ),
                0.0,
            ),
            Some(0.0),
        ),
    );
    s28_sc(
        "d77",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                1000.0,
            ),
            Some(f64::NAN),
        ),
    );
    s28_sc(
        "d78",
        s28_with_mode(
            s28_with_statuses(
                s28_cfg(),
                vec![
                    S::Run(None),
                    S::Run(None),
                    S::Run(None),
                    S::Completed,
                ],
            ),
            M::Events,
        ),
    );
}

fn s28_extras() {
    use S28CItem as C;
    use S28Init as I;
    use S28Mode as M;
    use S28RItem as R;
    use S28SItem as S;
    s28_pfo("x05a", generation::duration_of_string(b"\x0b5 seconds"));
    s28_pfo("x05b", generation::duration_of_string(b"5 seconds\x0b"));
    s28_pfo("x05c", generation::duration_of_string(b"5 \x0bseconds"));
    s28_pfo(
        "x05d",
        generation::duration_of_string(b"\x0c5 seconds\x0c"),
    );
    s28_pfo("x05e", generation::duration_of_string(b"5\nseconds"));
    s28_pfo(
        "x05f",
        generation::duration_of_string(b"5 seconds\nseconds"),
    );
    s28_pfo("x20", generation::duration_of_string(b"0x1p4 seconds"));
    s28_pfo("x21a", generation::duration_of_string(b"\x0b\t5"));
    s28_pfo("x21b", generation::duration_of_string(b"5\x0b seconds"));
    s28_pfo("x21c", generation::duration_of_string(b"\x0b-5 seconds"));
    s28_pfo("x21d", generation::duration_of_string(b"\x0binf"));
    let fmt_values: Vec<f64> =
        vec![999999.9, 0.00005, 59.9999, 3599999.9, 0.0004999];
    for (i, v) in fmt_values.iter().enumerate() {
        p(
            &format!("x06{}", (b'a' + i as u8) as char),
            &generation::format_duration(*v),
        );
    }
    let g_values: Vec<f64> =
        vec![0.0 / 0.0, -f64::NAN, 123456789.0, 0.0000999999];
    for (i, v) in g_values.iter().enumerate() {
        p(
            &format!("x07{}", (b'a' + i as u8) as char),
            &json::to_string(&generation::observation_json(
                &generation::observation(
                    b"i".to_vec(),
                    &s28_running_prog(Some(*v)),
                ),
            )),
        );
    }
    let x18 = generation::running(
        Some(f64::INFINITY),
        Some(f64::NAN),
        None,
        None,
        None,
        None,
        None,
        Some(Vec::new()),
        None,
        None,
        None,
        None,
        Some(vec![Vec::new()]),
    );
    p(
        "x18",
        &json::to_string(&generation::observation_json(
            &generation::observation(b"i".to_vec(), &x18),
        )),
    );
    s28_ppoll(
        "x08a",
        generation::polling(Some(b"5 seconds"), Some(b"bogus ")),
    );
    s28_ppoll("x08b", generation::polling(None, Some(b"\t5 parsecs")));
    s28_pe("x09a", &generation::timeout_error(b"%s%d%n", 1000.0));
    s28_pe(
        "x09b",
        &generation::timeout_error(b"x", 4611686018427387903.0),
    );
    s28_sc(
        "x01",
        s28_with_interrupt(
            s28_with_result(
                s28_with_statuses(
                    s28_cfg(),
                    vec![S::Run(None), S::Completed],
                ),
                R::Hang,
            ),
            Some(150.0),
        ),
    );
    s28_sc(
        "x02",
        s28_with_timeout(s28_with_init(s28_cfg(), I::Completed), -100.0),
    );
    s28_sc(
        "x03",
        s28_with_take(
            s28_with_timeout(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                f64::NAN,
            ),
            Some(1),
        ),
    );
    s28_sc(
        "x04",
        s28_with_take(
            s28_with_interrupt(
                s28_with_timeout(
                    s28_with_repeat(
                        s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                        true,
                    ),
                    f64::NAN,
                ),
                Some(250.0),
            ),
            Some(3),
        ),
    );
    s28_sc(
        "x10",
        s28_with_emit_raise(
            s28_with_take(
                s28_with_statuses(
                    s28_cfg(),
                    vec![S::Run(None), S::Completed],
                ),
                Some(1),
            ),
            Some(1),
        ),
    );
    s28_sc(
        "x11",
        s28_with_mode(
            s28_with_interrupt(
                s28_with_repeat(
                    s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                    true,
                ),
                Some(150.0),
            ),
            M::Events,
        ),
    );
    s28_sc(
        "x12",
        s28_with_mode(
            s28_with_cancel(
                s28_with_interrupt(
                    s28_with_statuses(s28_cfg(), vec![S::Hang]),
                    Some(500.0),
                ),
                C::Hang,
            ),
            M::Wait,
        ),
    );
    s28_sc(
        "x13a",
        s28_with_interval(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Completed],
            ),
            -0.0,
        ),
    );
    s28_sc(
        "x13b",
        s28_with_interrupt(
            s28_with_interval(
                s28_with_statuses(
                    s28_cfg(),
                    vec![S::Run(None), S::Completed],
                ),
                -50.0,
            ),
            Some(-25.0),
        ),
    );
    s28_sc(
        "x14",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_statuses(s28_cfg(), vec![S::Hang]),
                f64::INFINITY,
            ),
            Some(f64::INFINITY),
        ),
    );
    s28_sc(
        "x15",
        s28_with_interrupt(
            s28_with_timeout(
                s28_with_result(
                    s28_with_init(s28_cfg(), I::Completed),
                    R::Hang,
                ),
                f64::INFINITY,
            ),
            Some(f64::INFINITY),
        ),
    );
    s28_sc(
        "x16",
        s28_with_take(
            s28_with_timeout(
                s28_with_interval(
                    s28_with_repeat(
                        s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                        true,
                    ),
                    f64::INFINITY,
                ),
                f64::INFINITY,
            ),
            Some(2),
        ),
    );
    s28_sc(
        "x17a",
        s28_with_timeout(
            s28_with_repeat(
                s28_with_statuses(s28_cfg(), vec![S::Run(None)]),
                true,
            ),
            f64::NEG_INFINITY,
        ),
    );
    s28_sc(
        "x17b",
        s28_with_timeout(
            s28_with_result(s28_with_init(s28_cfg(), I::Completed), R::Hang),
            f64::NEG_INFINITY,
        ),
    );
    s28_sc(
        "x19",
        s28_with_take(
            s28_with_statuses(
                s28_cfg(),
                vec![S::Run(None), S::Run(None), S::Completed],
            ),
            Some(1000000),
        ),
    );
}

fn slice28_generation_run() {
    s28_section1();
    s28_section2();
    s28_section3();
    s28_section4();
    s28_section5();
    s28_extras();
}

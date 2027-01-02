// Differential scenario: drive_ui (slice 24).
// Mirror of drive_ui_oracle.inc, same labels same order.
// Assumes pub mod drive_ui/json/websocket/sha1 and
// p/pi/pb helpers (p label &[u8] prints hex). Fake host
// mirrors the oracle socket layer: listen truncates the
// port to 16 bits (0 -> ephemeral 4242), double bind of
// a bound truncated port is EADDRINUSE, serve scripts
// feed the Client step machine in <=4096 chunks (the
// oracle read cap). Entry: drive_run.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

fn drive_v(drive_s: &[u8]) -> Vec<u8> {
    Vec::from(drive_s)
}

fn drive_cat(drive_parts: Vec<Vec<u8>>) -> Vec<u8> {
    let mut drive_out = Vec::new();
    for drive_part in &drive_parts {
        drive_out.extend_from_slice(drive_part);
    }
    drive_out
}

fn drive_obj(
    drive_fields: Vec<(&[u8], crate::json::Json)>,
) -> crate::json::Json {
    crate::json::Json::Object(
        drive_fields
            .into_iter()
            .map(|(drive_k, drive_v)| (Vec::from(drive_k), drive_v))
            .collect(),
    )
}

fn drive_s(drive_s: &[u8]) -> crate::json::Json {
    crate::json::Json::String(Vec::from(drive_s))
}

fn drive_n(drive_s: &[u8]) -> crate::json::Json {
    crate::json::Json::Number(Vec::from(drive_s))
}

fn drive_a(drive_xs: Vec<crate::json::Json>) -> crate::json::Json {
    crate::json::Json::Array(drive_xs)
}

// OCaml Printexc form of Failure(payload), %S escaping.
fn drive_printexc_failure(drive_msg: &[u8]) -> Vec<u8> {
    let mut drive_out = Vec::from(&b"Failure(\""[..]);
    for drive_c in drive_msg {
        match drive_c {
            b'"' => drive_out.extend_from_slice(b"\\\""),
            b'\\' => drive_out.extend_from_slice(b"\\\\"),
            b'\n' => drive_out.extend_from_slice(b"\\n"),
            b'\r' => drive_out.extend_from_slice(b"\\r"),
            b'\t' => drive_out.extend_from_slice(b"\\t"),
            0x20..=0x7e => drive_out.push(*drive_c),
            drive_c => drive_out.extend_from_slice(
                format!("\\{:03}", drive_c).as_bytes(),
            ),
        }
    }
    drive_out.extend_from_slice(b"\")");
    drive_out
}

fn drive_raise_text(drive_r: &crate::drive_ui::Raise) -> Vec<u8> {
    match drive_r {
        crate::drive_ui::Raise::Failure(drive_m) => {
            drive_printexc_failure(drive_m)
        }
        crate::drive_ui::Raise::Other(drive_m) => drive_m.clone(),
    }
}

// parse_endpoint/start Err: payload for failwith,
// Printexc form for int_of_string / host Unix_error.
// Reconstruct the oracle Printexc text for comparison.
fn drive_err_text(drive_e: &[u8]) -> Vec<u8> {
    if drive_e.starts_with(b"Failure(\"")
        || drive_e.starts_with(b"Unix.Unix_error(")
    {
        Vec::from(drive_e)
    } else {
        drive_printexc_failure(drive_e)
    }
}

#[derive(Drop)]
struct DriveFake {
    bound: Vec<i64>,
    next_fd: i64,
    closed: Vec<i64>,
    reads: Vec<Vec<u8>>,
    read_idx: usize,
    writes: Vec<Vec<u8>>,
    accept_queue: Vec<Result<i64, Vec<u8>>>,
    write_cap: i64,
}

fn drive_fake() -> Rc<RefCell<DriveFake>> {
    Rc::new(RefCell::new(DriveFake {
        bound: Vec::new(),
        next_fd: 100,
        closed: Vec::new(),
        reads: Vec::new(),
        read_idx: 0,
        writes: Vec::new(),
        accept_queue: Vec::new(),
        write_cap: 1 << 30,
    }))
}

fn drive_harness(
    drive_log: &Rc<RefCell<Vec<Vec<u8>>>>,
    drive_cap_mode: &Rc<Cell<i64>>,
) -> crate::drive_ui::Harness {
    let drive_l1 = drive_log.clone();
    let drive_m1 = drive_cap_mode.clone();
    let drive_l2 = drive_log.clone();
    let drive_l3 = drive_log.clone();
    let drive_l4 = drive_log.clone();
    let drive_l5 = drive_log.clone();
    crate::drive_ui::Harness {
        capture: Box::new(move || {
            drive_l1.borrow_mut().push(drive_v(b"capture"));
            match drive_m1.get() {
                1 => Err(crate::drive_ui::Raise::Failure(
                    drive_v(b"cap boom"),
                )),
                2 => Err(crate::drive_ui::Raise::Other(drive_v(
                    b"Unix.Unix_error(Unix.EIO, \"read\", \"\")",
                ))),
                _ => Ok(drive_obj(vec![(b"cap", drive_n(b"1"))])),
            }
        }),
        state: Box::new(move || {
            drive_l2.borrow_mut().push(drive_v(b"state"));
            Ok(drive_obj(vec![(b"st", drive_s(b"idle"))]))
        }),
        snapshot: Box::new(move || {
            drive_l3.borrow_mut().push(drive_v(b"snapshot"));
            Ok(drive_a(vec![drive_s(b"row")]))
        }),
        matches: Box::new(move |drive_text: &[u8]| {
            let mut drive_note = drive_v(b"matches:");
            drive_note.extend_from_slice(drive_text);
            drive_l4.borrow_mut().push(drive_note);
            Ok(drive_text == b"hello")
        }),
        execute: Box::new(
            move |drive_m: &[u8], drive_params: &crate::json::Json| {
                let mut drive_note = drive_v(b"execute:");
                drive_note.extend_from_slice(drive_m);
                drive_note.push(b':');
                drive_note.extend_from_slice(
                    &crate::json::to_string(drive_params),
                );
                drive_l5.borrow_mut().push(drive_note);
                if drive_m == b"ui.type" {
                    Err(drive_v(b"type exploded"))
                } else {
                    Ok(drive_obj(vec![(b"did", drive_s(drive_m))]))
                }
            },
        ),
    }
}

fn drive_drain(drive_log: &Rc<RefCell<Vec<Vec<u8>>>>) -> Vec<u8> {
    let drive_entries =
        std::mem::take(&mut *drive_log.borrow_mut());
    let mut drive_out = Vec::new();
    for (drive_i, drive_entry) in drive_entries.iter().enumerate() {
        if drive_i > 0 {
            drive_out.push(b';');
        }
        drive_out.extend_from_slice(drive_entry);
    }
    drive_out
}

fn drive_frame(drive_fin: bool, drive_opcode: i64, drive_payload: &[u8]) -> Vec<u8> {
    let drive_mask: &[u8] = b"\x01\x02\x03\x04";
    let drive_len = drive_payload.len();
    let mut drive_b = Vec::new();
    drive_b.push(
        ((if drive_fin { 0x80 } else { 0 }) | drive_opcode) as u8,
    );
    if drive_len < 126 {
        drive_b.push((0x80 | drive_len) as u8);
    } else if drive_len <= 0xffff {
        drive_b.push(0x80 | 126);
        drive_b.push((drive_len >> 8) as u8);
        drive_b.push((drive_len & 0xff) as u8);
    } else {
        drive_b.push(0x80 | 127);
        for drive_i in (0..8).rev() {
            drive_b.push(((drive_len >> (8 * drive_i)) & 0xff) as u8);
        }
    }
    drive_b.extend_from_slice(drive_mask);
    for (drive_i, drive_c) in drive_payload.iter().enumerate() {
        drive_b.push(drive_c ^ drive_mask[drive_i % 4]);
    }
    drive_b
}

fn drive_headers(drive_key: &[u8]) -> Vec<u8> {
    let mut drive_out =
        drive_v(b"GET / HTTP/1.1\r\nHost: x\r\nSec-WebSocket-Key: ");
    drive_out.extend_from_slice(drive_key);
    drive_out.extend_from_slice(b"\r\n\r\n");
    drive_out
}

fn drive_pad_headers(drive_total: usize) -> Vec<u8> {
    let drive_prefix: &[u8] =
        b"GET / HTTP/1.1\r\nSec-WebSocket-Key: kb\r\nX-Pad: ";
    let mut drive_out = Vec::from(drive_prefix);
    drive_out.resize(drive_total, b'a');
    drive_out
}

fn drive_huge_headers() -> Vec<u8> {
    let mut drive_out = drive_v(b"GET / HTTP/1.1\r\nX-Pad: ");
    drive_out.resize(drive_out.len() + 70000, b'a');
    drive_out.extend_from_slice(
        b"\r\nSec-WebSocket-Key: kbig\r\n\r\n",
    );
    drive_out
}

fn drive_long_rpc() -> Vec<u8> {
    let mut drive_out = drive_v(
        b"{\"id\":31,\"method\":\"ui.matches\",\"params\":{\"text\":\"",
    );
    drive_out.resize(drive_out.len() + 200, b'x');
    drive_out.extend_from_slice(b"\"}}");
    drive_out
}

#[derive(Drop)]
struct DriveCtx {
    server: crate::drive_ui::DriveUi,
    fake: Rc<RefCell<DriveFake>>,
    log: Rc<RefCell<Vec<Vec<u8>>>>,
    cap_mode: Rc<Cell<i64>>,
}

fn drive_try_handle(
    drive_ctx: &mut DriveCtx,
    drive_label: &str,
    drive_method: &[u8],
    drive_params: crate::json::Json,
) {
    drive_drain(&drive_ctx.log);
    match crate::drive_ui::handle(
        &mut drive_ctx.server,
        drive_method,
        &drive_params,
    ) {
        Ok(drive_j) => {
            let mut drive_out = drive_v(b"ok:");
            drive_out.extend_from_slice(&crate::json::to_string(&drive_j));
            p(drive_label, &drive_out);
        }
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_raise_text(&drive_e));
            p(drive_label, &drive_out);
        }
    }
    let drive_log = drive_drain(&drive_ctx.log);
    p(&format!("{}.log", drive_label), &drive_log);
}

fn drive_dispatch(
    drive_ctx: &mut DriveCtx,
    drive_label: &str,
    drive_mode: &str,
    drive_input: &[u8],
) {
    drive_drain(&drive_ctx.log);
    let drive_sent: Rc<RefCell<Vec<Vec<u8>>>> =
        Rc::new(RefCell::new(Vec::new()));
    let drive_sent2 = drive_sent.clone();
    let drive_log2 = drive_ctx.log.clone();
    let drive_mode = drive_v(drive_mode.as_bytes());
    let mut drive_send = move |drive_s: &[u8]| {
        let mut drive_note = drive_v(b"send:");
        drive_note.extend_from_slice(drive_s);
        drive_log2.borrow_mut().push(drive_note);
        if drive_mode == b"fail" {
            Err(crate::drive_ui::Raise::Failure(drive_v(b"send boom")))
        } else if drive_mode == b"fail-once"
            && drive_sent2.borrow().is_empty()
        {
            drive_sent2.borrow_mut().push(Vec::from(drive_s));
            Err(crate::drive_ui::Raise::Failure(drive_v(b"send boom")))
        } else if drive_mode == b"unix" {
            Err(crate::drive_ui::Raise::Other(drive_v(
                b"Unix.Unix_error(Unix.EPIPE, \"write\", \"\")",
            )))
        } else {
            drive_sent2.borrow_mut().push(Vec::from(drive_s));
            Ok(())
        }
    };
    match crate::drive_ui::dispatch(
        &mut drive_ctx.server,
        &mut drive_send,
        drive_input,
    ) {
        Ok(()) => p(drive_label, b"ok"),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_raise_text(&drive_e));
            p(drive_label, &drive_out);
        }
    }
    let drive_joined = drive_cat(
        drive_sent
            .borrow()
            .iter()
            .enumerate()
            .flat_map(|(drive_i, drive_s)| {
                if drive_i > 0 {
                    vec![drive_v(b"\n"), drive_s.clone()]
                } else {
                    vec![drive_s.clone()]
                }
            })
            .collect(),
    );
    p(&format!("{}.sent", drive_label), &drive_joined);
    let drive_log = drive_drain(&drive_ctx.log);
    p(&format!("{}.log", drive_label), &drive_log);
}

fn drive_serve(
    drive_ctx: &mut DriveCtx,
    drive_label: &str,
    drive_chunks: Vec<Vec<u8>>,
) {
    drive_drain(&drive_ctx.log);
    let mut drive_client = crate::drive_ui::make_client();
    let mut drive_writes: Vec<Vec<u8>> = Vec::new();
    let mut drive_closed = false;
    for drive_chunk in &drive_chunks {
        let mut drive_off = 0;
        while drive_off < drive_chunk.len() {
            let drive_end =
                (drive_off + 4096).min(drive_chunk.len());
            let drive_step = crate::drive_ui::client_feed(
                &mut drive_ctx.server,
                &mut drive_client,
                &drive_chunk[drive_off..drive_end],
            );
            drive_writes.extend(drive_step.writes);
            drive_closed = drive_step.closed;
            drive_off = drive_end;
        }
    }
    p(drive_label, &drive_cat(drive_writes));
    pb(&format!("{}.closed", drive_label), drive_closed);
    let drive_log = drive_drain(&drive_ctx.log);
    p(&format!("{}.log", drive_label), &drive_log);
}

fn drive_run() {
    let drive_log: Rc<RefCell<Vec<Vec<u8>>>> =
        Rc::new(RefCell::new(Vec::new()));
    let drive_cap_mode = Rc::new(Cell::new(0i64));
    let drive_fake_state = drive_fake();
    // start the main server through the fake host
    let drive_server = {
        let drive_f1 = drive_fake_state.clone();
        let drive_f2 = drive_fake_state.clone();
        let drive_f3 = drive_fake_state.clone();
        let drive_f4 = drive_fake_state.clone();
        let drive_f5 = drive_fake_state.clone();
        let drive_f6 = drive_fake_state.clone();
        let mut drive_write = move |drive_fd: i64, drive_text: &[u8]| {
            let _ = drive_fd;
            let mut drive_st = drive_f1.borrow_mut();
            let drive_n =
                (drive_text.len() as i64).min(drive_st.write_cap);
            drive_st
                .writes
                .push(Vec::from(&drive_text[..drive_n as usize]));
            Ok(drive_n)
        };
        let mut drive_read = move |drive_fd: i64, drive_cap: i64| {
            let _ = (drive_fd, drive_cap);
            let mut drive_st = drive_f2.borrow_mut();
            if drive_st.read_idx < drive_st.reads.len() {
                let drive_chunk =
                    drive_st.reads[drive_st.read_idx].clone();
                drive_st.read_idx += 1;
                Ok(drive_chunk)
            } else {
                Ok(Vec::new())
            }
        };
        let mut drive_close = move |drive_fd: i64| {
            let mut drive_st = drive_f3.borrow_mut();
            drive_st.bound.retain(|drive_p| *drive_p != drive_fd);
            drive_st.closed.push(drive_fd);
            Ok(())
        };
        let mut drive_listen = move |drive_port: i64| {
            let mut drive_st = drive_f4.borrow_mut();
            let drive_trunc = drive_port & 0xffff;
            let drive_bound_port =
                if drive_trunc == 0 { 4242 } else { drive_trunc };
            if drive_st.bound.contains(&drive_bound_port) {
                return Err(drive_v(
                    b"Unix.Unix_error(Unix.EADDRINUSE, \"bind\", \"\")",
                ));
            }
            drive_st.bound.push(drive_bound_port);
            let drive_fd = drive_st.next_fd;
            drive_st.next_fd += 1;
            // remember bound port under the fd number too
            drive_st.bound.push(drive_fd);
            Ok(drive_fd)
        };
        let mut drive_accept = move |drive_fd: i64| {
            let _ = drive_fd;
            let mut drive_st = drive_f5.borrow_mut();
            if drive_st.accept_queue.is_empty() {
                Err(drive_v(
                    b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")",
                ))
            } else {
                drive_st.accept_queue.remove(0)
            }
        };
        let mut drive_getsockname = move |drive_fd: i64| {
            let _ = drive_fd;
            let drive_st = drive_f6.borrow();
            // last bound port recorded before the fd marker
            let drive_port = drive_st
                .bound
                .iter()
                .rev()
                .find(|drive_p| **drive_p < 100 || **drive_p > 1000)
                .copied();
            Ok(drive_port)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_write,
            read: &mut drive_read,
            close: &mut drive_close,
            listen: &mut drive_listen,
            accept: &mut drive_accept,
            getsockname: &mut drive_getsockname,
        };
        crate::drive_ui::start(
            &mut drive_host,
            b"ws://127.0.0.1:0",
            b"9.9",
            drive_harness(&drive_log, &drive_cap_mode),
        )
        .unwrap()
    };
    let mut drive_ctx = DriveCtx {
        server: drive_server,
        fake: drive_fake_state,
        log: drive_log,
        cap_mode: drive_cap_mode,
    };
    let drive_caps = crate::drive_ui::capabilities();
    let mut drive_caps_joined = Vec::new();
    for (drive_i, drive_cap) in drive_caps.iter().enumerate() {
        if drive_i > 0 {
            drive_caps_joined.push(b',');
        }
        drive_caps_joined.extend_from_slice(drive_cap);
    }
    p("capabilities", &drive_caps_joined);
    pi("capabilities.n", drive_caps.len() as i64);

    drive_try_handle(&mut drive_ctx, "hs.good", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")])), (b"requiredCapabilities", drive_a(vec![drive_s(b"ui.type"), drive_s(b"ui.capture")]))]));
    drive_try_handle(&mut drive_ctx, "hs.no-params", b"simulation.handshake", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "hs.params-arr", b"simulation.handshake", drive_a(vec![]));
    drive_try_handle(&mut drive_ctx, "hs.params-null", b"simulation.handshake", crate::json::Json::Null);
    drive_try_handle(&mut drive_ctx, "hs.role-other", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"agent")), (b"offeredVersions", drive_a(vec![drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.role-empty", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"")), (b"offeredVersions", drive_a(vec![drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.role-num", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_n(b"1")), (b"offeredVersions", drive_a(vec![drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.role-case", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"UI")), (b"offeredVersions", drive_a(vec![drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.role-dup-bad-first", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"x")), (b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.role-dup-good-first", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"expectedRole", drive_s(b"x")), (b"offeredVersions", drive_a(vec![drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-absent", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui"))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-null", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", crate::json::Json::Null)]));
    drive_try_handle(&mut drive_ctx, "hs.ver-1.0", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1.0")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-1e0", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1e0")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-01", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"01")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-str1", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_s(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-plus1", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"+1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-nested", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_a(vec![drive_n(b"1")])]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-second", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"2"), drive_n(b"1")]))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-notarray", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_n(b"1"))]));
    drive_try_handle(&mut drive_ctx, "hs.ver-empty", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![]))]));
    drive_try_handle(&mut drive_ctx, "hs.req-nonstring", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")])), (b"requiredCapabilities", drive_a(vec![drive_n(b"1"), crate::json::Json::Bool(true), crate::json::Json::Null, drive_a(vec![])]))]));
    drive_try_handle(&mut drive_ctx, "hs.req-unknown", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")])), (b"requiredCapabilities", drive_a(vec![drive_s(b"ui.nope")]))]));
    drive_try_handle(&mut drive_ctx, "hs.req-unknown-dup", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")])), (b"requiredCapabilities", drive_a(vec![drive_s(b"x"), drive_s(b"ui.type"), drive_s(b"x"), drive_s(b"y")]))]));
    drive_try_handle(&mut drive_ctx, "hs.req-notarray", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")])), (b"requiredCapabilities", drive_s(b"ui.type"))]));
    drive_try_handle(&mut drive_ctx, "hs.req-semantic-known", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![drive_n(b"1")])), (b"requiredCapabilities", drive_a(vec![drive_s(b"ui.click.semantic"), drive_s(b"ui.recording.pointer")]))]));
    drive_try_handle(&mut drive_ctx, "hs.order-role-first", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"x")), (b"offeredVersions", drive_a(vec![])), (b"requiredCapabilities", drive_a(vec![drive_s(b"nope")]))]));
    drive_try_handle(&mut drive_ctx, "hs.order-ver-before-caps", b"simulation.handshake", drive_obj(vec![(b"expectedRole", drive_s(b"ui")), (b"offeredVersions", drive_a(vec![])), (b"requiredCapabilities", drive_a(vec![drive_s(b"nope")]))]));
    drive_try_handle(&mut drive_ctx, "h.capture", b"ui.capture", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.state", b"ui.state", drive_n(b"5"));
    drive_try_handle(&mut drive_ctx, "h.snapshot", b"ui.snapshot", crate::json::Json::Null);
    drive_try_handle(&mut drive_ctx, "h.matches-hello", b"ui.matches", drive_obj(vec![(b"text", drive_s(b"hello"))]));
    drive_try_handle(&mut drive_ctx, "h.matches-other", b"ui.matches", drive_obj(vec![(b"text", drive_s(b"bye"))]));
    drive_try_handle(&mut drive_ctx, "h.matches-notext", b"ui.matches", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.matches-textnum", b"ui.matches", drive_obj(vec![(b"text", drive_n(b"1"))]));
    drive_try_handle(&mut drive_ctx, "h.matches-paramsarr", b"ui.matches", drive_a(vec![drive_s(b"hello")]));
    drive_try_handle(&mut drive_ctx, "h.recording-finish", b"ui.recording.finish", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.recording-pointer", b"ui.recording.pointer", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.click-semantic", b"ui.click.semantic", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.type", b"ui.type", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.press", b"ui.press", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.enter", b"ui.enter", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.arrow", b"ui.arrow", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.focus", b"ui.focus", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.click", b"ui.click", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.mouse", b"ui.mouse", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.act.ui.resize", b"ui.resize", drive_obj(vec![(b"k", drive_n(b"2"))]));
    drive_try_handle(&mut drive_ctx, "h.unknown", b"ui.nope", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.empty-method", b"", drive_obj(vec![]));
    drive_try_handle(&mut drive_ctx, "h.case", b"UI.CAPTURE", drive_obj(vec![]));
    drive_ctx.cap_mode.set(1);
    drive_try_handle(&mut drive_ctx, "h.capture-fail", b"ui.capture", drive_obj(vec![]));
    drive_ctx.cap_mode.set(2);
    drive_try_handle(&mut drive_ctx, "h.capture-unix", b"ui.capture", drive_obj(vec![]));
    drive_ctx.cap_mode.set(0);
    drive_dispatch(&mut drive_ctx, "d.capture-id", "ok", b"{\"id\":7,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-noid", "ok", b"{\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-idnull", "ok", b"{\"id\":null,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-idstr", "ok", b"{\"id\":\"abc\",\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-idobj", "ok", b"{\"id\":{\"x\":1},\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-idarr", "ok", b"{\"id\":[1,\"a\"],\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-idnum-src", "ok", b"{\"id\":1.50e2,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.unknown-id", "ok", b"{\"id\":3,\"method\":\"ui.nope\"}");
    drive_dispatch(&mut drive_ctx, "d.unknown-noid", "ok", b"{\"method\":\"ui.nope\"}");
    drive_dispatch(&mut drive_ctx, "d.parse-err", "ok", b"{oops");
    drive_dispatch(&mut drive_ctx, "d.parse-empty", "ok", b"");
    drive_dispatch(&mut drive_ctx, "d.request-arr", "ok", b"[1,2]");
    drive_dispatch(&mut drive_ctx, "d.request-num", "ok", b"42");
    drive_dispatch(&mut drive_ctx, "d.request-null", "ok", b"null");
    drive_dispatch(&mut drive_ctx, "d.request-str", "ok", b"\"hi\"");
    drive_dispatch(&mut drive_ctx, "d.method-num", "ok", b"{\"id\":1,\"method\":5}");
    drive_dispatch(&mut drive_ctx, "d.method-missing", "ok", b"{\"id\":1}");
    drive_dispatch(&mut drive_ctx, "d.params-missing-matches", "ok", b"{\"id\":1,\"method\":\"ui.matches\"}");
    drive_dispatch(&mut drive_ctx, "d.params-null-matches", "ok", b"{\"id\":1,\"method\":\"ui.matches\",\"params\":null}");
    drive_dispatch(&mut drive_ctx, "d.execute-err-id", "ok", b"{\"id\":9,\"method\":\"ui.type\",\"params\":{\"text\":\"x\"}}");
    drive_dispatch(&mut drive_ctx, "d.execute-err-noid", "ok", b"{\"method\":\"ui.type\",\"params\":{}}");
    drive_dispatch(&mut drive_ctx, "d.execute-ok-noid", "ok", b"{\"method\":\"ui.press\",\"params\":{}}");
    drive_dispatch(&mut drive_ctx, "d.handshake", "ok", b"{\"id\":1,\"method\":\"simulation.handshake\",\"params\":{\"expectedRole\":\"ui\",\"offeredVersions\":[1],\"requiredCapabilities\":[\"ui.type\"]}}");
    drive_dispatch(&mut drive_ctx, "d.handshake-ver10", "ok", b"{\"id\":1,\"method\":\"simulation.handshake\",\"params\":{\"expectedRole\":\"ui\",\"offeredVersions\":[1.0]}}");
    drive_dispatch(&mut drive_ctx, "d.dup-id-key", "ok", b"{\"id\":1,\"id\":2,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.dup-method-key", "ok", b"{\"id\":1,\"method\":\"ui.nope\",\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.send-fail-always", "fail", b"{\"id\":4,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.send-fail-once", "fail-once", b"{\"id\":4,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.send-unix", "unix", b"{\"id\":4,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.send-fail-noid-success", "fail", b"{\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.send-fail-parse-err", "fail", b"{bad");
    drive_dispatch(&mut drive_ctx, "d.send-unix-errframe", "unix", b"{\"id\":4,\"method\":\"ui.nope\"}");
    drive_ctx.cap_mode.set(1);
    drive_dispatch(&mut drive_ctx, "d.capture-fail-id", "ok", b"{\"id\":4,\"method\":\"ui.capture\"}");
    drive_dispatch(&mut drive_ctx, "d.capture-fail-noid", "ok", b"{\"method\":\"ui.capture\"}");
    drive_ctx.cap_mode.set(2);
    drive_dispatch(&mut drive_ctx, "d.capture-unix-id", "ok", b"{\"id\":4,\"method\":\"ui.capture\"}");
    drive_ctx.cap_mode.set(0);
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:8080") {
        Ok(drive_n) => pi("ep.0", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.0", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0") {
        Ok(drive_n) => pi("ep.1", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.1", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:65535") {
        Ok(drive_n) => pi("ep.2", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.2", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:65536") {
        Ok(drive_n) => pi("ep.3", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.3", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:-1") {
        Ok(drive_n) => pi("ep.4", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.4", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:+80") {
        Ok(drive_n) => pi("ep.5", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.5", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0x1F") {
        Ok(drive_n) => pi("ep.6", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.6", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0o17") {
        Ok(drive_n) => pi("ep.7", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.7", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0b101") {
        Ok(drive_n) => pi("ep.8", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.8", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:1_000") {
        Ok(drive_n) => pi("ep.9", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.9", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:_1") {
        Ok(drive_n) => pi("ep.10", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.10", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:1_") {
        Ok(drive_n) => pi("ep.11", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.11", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:1__0") {
        Ok(drive_n) => pi("ep.12", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.12", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:+0x10") {
        Ok(drive_n) => pi("ep.13", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.13", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:-0x10") {
        Ok(drive_n) => pi("ep.14", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.14", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:080") {
        Ok(drive_n) => pi("ep.15", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.15", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:80/path") {
        Ok(drive_n) => pi("ep.16", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.16", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:80/") {
        Ok(drive_n) => pi("ep.17", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.17", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:/path") {
        Ok(drive_n) => pi("ep.18", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.18", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:") {
        Ok(drive_n) => pi("ep.19", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.19", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1") {
        Ok(drive_n) => pi("ep.20", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.20", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:80x") {
        Ok(drive_n) => pi("ep.21", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.21", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1: 80") {
        Ok(drive_n) => pi("ep.22", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.22", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:80 ") {
        Ok(drive_n) => pi("ep.23", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.23", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:99999999999999999999999") {
        Ok(drive_n) => pi("ep.24", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.24", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:4611686018427387903") {
        Ok(drive_n) => pi("ep.25", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.25", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:4611686018427387904") {
        Ok(drive_n) => pi("ep.26", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.26", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:-4611686018427387904") {
        Ok(drive_n) => pi("ep.27", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.27", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://localhost:80") {
        Ok(drive_n) => pi("ep.28", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.28", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"wss://127.0.0.1:80") {
        Ok(drive_n) => pi("ep.29", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.29", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"WS://127.0.0.1:80") {
        Ok(drive_n) => pi("ep.30", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.30", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.2:80") {
        Ok(drive_n) => pi("ep.31", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.31", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:80?x") {
        Ok(drive_n) => pi("ep.32", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.32", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"") {
        Ok(drive_n) => pi("ep.33", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.33", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"x") {
        Ok(drive_n) => pi("ep.34", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.34", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0X1f") {
        Ok(drive_n) => pi("ep.35", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.35", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0x_1f") {
        Ok(drive_n) => pi("ep.36", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.36", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:0x1f_") {
        Ok(drive_n) => pi("ep.37", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.37", &drive_out);
        }
    }
    match crate::drive_ui::parse_endpoint(b"ws://127.0.0.1:-0") {
        Ok(drive_n) => pi("ep.38", drive_n),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.38", &drive_out);
        }
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"Sec-WebSocket-Key: abc")], b"sec-websocket-key") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.basic", &drive_out);
        }
        None => p("hv.basic", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"SEC-WEBSOCKET-KEY: abc")], b"sec-websocket-key") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.case-name", &drive_out);
        }
        None => p("hv.case-name", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"sec-websocket-key: abc")], b"SEC-WEBSOCKET-KEY") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.case-query", &drive_out);
        }
        None => p("hv.case-query", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"  X-Key \t : \t v v \r")], b"x-key") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.trim", &drive_out);
        }
        None => p("hv.trim", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X-Key: v")], b" x-key ") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.query-spaces", &drive_out);
        }
        None => p("hv.query-spaces", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X: 1"), drive_v(b"X: 2")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.first-wins", &drive_out);
        }
        None => p("hv.first-wins", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"garbage"), drive_v(b"X: 2")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.no-colon-skip", &drive_out);
        }
        None => p("hv.no-colon-skip", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X: a:b:c")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.colon-in-value", &drive_out);
        }
        None => p("hv.colon-in-value", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X:")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.empty-value", &drive_out);
        }
        None => p("hv.empty-value", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X:   ")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.empty-value-spaces", &drive_out);
        }
        None => p("hv.empty-value-spaces", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b": v")], b"") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.empty-name", &drive_out);
        }
        None => p("hv.empty-name", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b": v")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.empty-name-query-x", &drive_out);
        }
        None => p("hv.empty-name-query-x", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"Y: 1")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.absent", &drive_out);
        }
        None => p("hv.absent", b"N"),
    }
    match crate::drive_ui::header_value(&vec![], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.empty-headers", &drive_out);
        }
        None => p("hv.empty-headers", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X: v\r")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.cr-line", &drive_out);
        }
        None => p("hv.cr-line", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X:\x0bv\x0c")], b"x") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.vtab-value", &drive_out);
        }
        None => p("hv.vtab-value", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X Key: v")], b"x key") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.name-inner-space", &drive_out);
        }
        None => p("hv.name-inner-space", b"N"),
    }
    match crate::drive_ui::header_value(&vec![drive_v(b"X-\xc3\x84: v")], b"x-\xc3\xa4") {
        Some(drive_vv) => {
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("hv.nonascii", &drive_out);
        }
        None => p("hv.nonascii", b"N"),
    }
    match crate::drive_ui::string_field(
        &drive_obj(vec![(b"a", drive_s(b"v"))]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.ok", &drive_out); }
        None => p("sf.ok", b"N"),
    }
    match crate::drive_ui::string_field(
        &drive_obj(vec![(b"a", drive_n(b"1"))]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.num", &drive_out); }
        None => p("sf.num", b"N"),
    }
    match crate::drive_ui::string_field(&drive_obj(vec![]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.absent", &drive_out); }
        None => p("sf.absent", b"N"),
    }
    match crate::drive_ui::string_field(&drive_a(vec![]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.nonobj", &drive_out); }
        None => p("sf.nonobj", b"N"),
    }
    drive_serve(&mut drive_ctx, "sc.basic", vec![drive_headers(b"dGhlIHNhbXBsZSBub25jZQ=="), drive_frame(true, 1, b"{\"id\":1,\"method\":\"ui.capture\"}")]);
    drive_serve(&mut drive_ctx, "sc.leftover", vec![drive_cat(vec![drive_headers(b"key1"), drive_frame(true, 1, b"{\"id\":2,\"method\":\"ui.state\"}")])]);
    drive_serve(&mut drive_ctx, "sc.headers-split", vec![drive_v(b"GET / HTTP/1.1\r"), drive_v(b"\nSec-WebSocket-Key: k2\r"), drive_v(b"\n\r"), drive_v(b"\n"), drive_frame(true, 1, b"{\"id\":3,\"method\":\"ui.snapshot\"}")]);
    drive_serve(&mut drive_ctx, "sc.missing-key", vec![drive_v(b"GET / HTTP/1.1\r\nHost: x\r\n\r\n")]);
    drive_serve(&mut drive_ctx, "sc.empty-key", vec![drive_headers(b"")]);
    drive_serve(&mut drive_ctx, "sc.key-case", vec![drive_v(b"GET / HTTP/1.1\r\nsec-websocket-key: k3\r\n\r\n"), drive_frame(true, 9, b"pingdata")]);
    drive_serve(&mut drive_ctx, "sc.ping", vec![drive_headers(b"k"), drive_frame(true, 9, b"abc")]);
    drive_serve(&mut drive_ctx, "sc.ping-nofin", vec![drive_headers(b"k"), drive_frame(false, 9, b"abc")]);
    drive_serve(&mut drive_ctx, "sc.ping-empty", vec![drive_headers(b"k"), drive_frame(true, 9, b"")]);
    drive_serve(&mut drive_ctx, "sc.close", vec![drive_headers(b"k"), drive_frame(true, 8, b"\x03\xe8")]);
    drive_serve(&mut drive_ctx, "sc.fragment", vec![drive_headers(b"k"), drive_frame(false, 1, b"{\"id\":5,\"method\":"), drive_frame(false, 0, b"\"ui.capture\""), drive_frame(true, 0, b"}")]);
    drive_serve(&mut drive_ctx, "sc.fragment-ping-between", vec![drive_headers(b"k"), drive_frame(false, 1, b"{\"id\":5,\"method\":"), drive_frame(true, 9, b"p"), drive_frame(true, 0, b"\"ui.capture\"}")]);
    drive_serve(&mut drive_ctx, "sc.binary", vec![drive_headers(b"k"), drive_frame(true, 2, b"{\"id\":6,\"method\":\"ui.state\"}")]);
    drive_serve(&mut drive_ctx, "sc.cont-alone", vec![drive_headers(b"k"), drive_frame(true, 0, b"{\"id\":7,\"method\":\"ui.state\"}")]);
    drive_serve(&mut drive_ctx, "sc.pong-ignored", vec![drive_headers(b"k"), drive_frame(true, 10, b"zz"), drive_frame(true, 1, b"{\"id\":8,\"method\":\"ui.state\"}")]);
    drive_serve(&mut drive_ctx, "sc.other-ignored", vec![drive_headers(b"k"), drive_frame(true, 3, b"zz"), drive_frame(true, 1, b"{\"id\":9,\"method\":\"ui.state\"}")]);
    drive_serve(&mut drive_ctx, "sc.other15-ignored", vec![drive_headers(b"k"), drive_frame(true, 15, b"zz"), drive_frame(true, 1, b"{\"id\":9,\"method\":\"ui.state\"}")]);
    drive_serve(&mut drive_ctx, "sc.unmasked", vec![drive_headers(b"k"), drive_v(b"\x81\x02hi")]);
    drive_serve(&mut drive_ctx, "sc.unmasked-leftover", vec![drive_cat(vec![drive_headers(b"k"), drive_v(b"\x81\x02hi")])]);
    drive_serve(&mut drive_ctx, "sc.two-in-one", vec![drive_headers(b"k"), drive_cat(vec![drive_frame(true, 1, b"{\"id\":11,\"method\":\"ui.state\"}"), drive_frame(true, 9, b"p"), drive_frame(true, 1, b"{\"id\":12,\"method\":\"ui.capture\"}")])]);
    drive_serve(&mut drive_ctx, "sc.close-then-more", vec![drive_headers(b"k"), drive_cat(vec![drive_frame(true, 8, b""), drive_frame(true, 1, b"{\"id\":13,\"method\":\"ui.capture\"}")])]);
    drive_serve(&mut drive_ctx, "sc.ping-then-close-same", vec![drive_headers(b"k"), drive_cat(vec![drive_frame(true, 9, b"p"), drive_frame(true, 8, b"")])]);
    drive_serve(&mut drive_ctx, "sc.good-then-unmasked-same", vec![drive_headers(b"k"), drive_cat(vec![drive_frame(true, 1, b"{\"id\":14,\"method\":\"ui.state\"}"), drive_v(b"\x81\x02hi")])]);
    drive_serve(&mut drive_ctx, "sc.noid-sideeffect", vec![drive_headers(b"k"), drive_frame(true, 1, b"{\"method\":\"ui.capture\"}")]);
    drive_serve(&mut drive_ctx, "sc.err-noid", vec![drive_headers(b"k"), drive_frame(true, 1, b"{\"method\":\"ui.nope\"}")]);
    drive_serve(&mut drive_ctx, "sc.parse-err-frame", vec![drive_headers(b"k"), drive_frame(true, 1, b"{bad")]);
    drive_serve(&mut drive_ctx, "sc.closed-mid-headers", vec![drive_v(b"GET / HTTP/1.1\r\n")]);
    drive_serve(&mut drive_ctx, "sc.closed-immediately", vec![]);
    drive_serve(&mut drive_ctx, "sc.headers-too-large", vec![vec![b'a'; 70000]]);
    drive_serve(&mut drive_ctx, "sc.headers-huge-with-term", vec![drive_huge_headers()]);
    drive_serve(&mut drive_ctx, "sc.headers-exact-65536", vec![drive_pad_headers(65536), drive_v(b"\r\n\r\n")]);
    drive_ctx.cap_mode.set(1);
    drive_serve(&mut drive_ctx, "sc.capture-fail", vec![drive_headers(b"k"), drive_frame(true, 1, b"{\"id\":20,\"method\":\"ui.capture\"}"), drive_frame(true, 1, b"{\"id\":21,\"method\":\"ui.state\"}")]);
    drive_ctx.cap_mode.set(0);
    drive_ctx.cap_mode.set(2);
    drive_serve(&mut drive_ctx, "sc.capture-unix", vec![drive_headers(b"k"), drive_frame(true, 1, b"{\"id\":22,\"method\":\"ui.capture\"}"), drive_frame(true, 1, b"{\"id\":23,\"method\":\"ui.state\"}")]);
    drive_ctx.cap_mode.set(0);
    drive_serve(&mut drive_ctx, "sc.long-text-frame", vec![drive_headers(b"k"), drive_frame(true, 1, &drive_long_rpc())]);
    // write_all with a partial-write host (3 bytes/call)
    {
        drive_ctx.fake.borrow_mut().write_cap = 3;
        drive_ctx.fake.borrow_mut().writes.clear();
        let drive_f1 = drive_ctx.fake.clone();
        let mut drive_write = move |drive_fd: i64, drive_text: &[u8]| {
            let _ = drive_fd;
            let mut drive_st = drive_f1.borrow_mut();
            let drive_n =
                (drive_text.len() as i64).min(drive_st.write_cap);
            drive_st
                .writes
                .push(Vec::from(&drive_text[..drive_n as usize]));
            Ok(drive_n)
        };
        let mut drive_noop_read =
            |drive_fd: i64, drive_cap: i64| {
                let _ = (drive_fd, drive_cap);
                Ok(Vec::new())
            };
        let mut drive_noop_close = |drive_fd: i64| {
            let _ = drive_fd;
            Ok(())
        };
        let mut drive_noop_listen = |drive_port: i64| {
            let _ = drive_port;
            Ok(0)
        };
        let mut drive_noop_accept = |drive_fd: i64| {
            let _ = drive_fd;
            Err(drive_v(b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")"))
        };
        let mut drive_noop_name = |drive_fd: i64| {
            let _ = drive_fd;
            Ok(None)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_write,
            read: &mut drive_noop_read,
            close: &mut drive_noop_close,
            listen: &mut drive_noop_listen,
            accept: &mut drive_noop_accept,
            getsockname: &mut drive_noop_name,
        };
        crate::drive_ui::write_all(
            &mut drive_host,
            7,
            b"hello world, drive",
        )
        .unwrap();
        let drive_data =
            drive_cat(drive_ctx.fake.borrow().writes.clone());
        assert!(drive_ctx.fake.borrow().writes.len() == 6);
        p("writeall.data", &drive_data);
        drive_ctx.fake.borrow_mut().write_cap = 1 << 30;
    }
    // start/stop through the fake host
    p("start.url-prefix", &drive_ctx.server.url[..15]);
    pb(
        "start.port-nonzero",
        crate::drive_ui::parse_endpoint(&drive_ctx.server.url)
            .unwrap()
            > 0,
    );
    for drive_endpoint in [
        &b"ws://127.0.0.1:99999"[..],
        b"ws://127.0.0.1:-1",
        b"ws://127.0.0.1:abc",
        b"bad",
    ] {
        let drive_label = format!(
            "start.{}",
            String::from_utf8_lossy(drive_endpoint)
        );
        let drive_f1 = drive_ctx.fake.clone();
        let drive_f2 = drive_ctx.fake.clone();
        let mut drive_noop_write =
            |drive_fd: i64, drive_text: &[u8]| {
                let _ = (drive_fd, drive_text);
                Ok(drive_text.len() as i64)
            };
        let mut drive_noop_read =
            |drive_fd: i64, drive_cap: i64| {
                let _ = (drive_fd, drive_cap);
                Ok(Vec::new())
            };
        let drive_f3 = drive_ctx.fake.clone();
        let mut drive_close = move |drive_fd: i64| {
            drive_f3.borrow_mut().closed.push(drive_fd);
            Ok(())
        };
        let mut drive_listen = move |drive_port: i64| {
            let mut drive_st = drive_f1.borrow_mut();
            let drive_trunc = drive_port & 0xffff;
            let drive_bound_port =
                if drive_trunc == 0 { 4242 } else { drive_trunc };
            if drive_st.bound.contains(&drive_bound_port) {
                return Err(drive_v(
                    b"Unix.Unix_error(Unix.EADDRINUSE, \"bind\", \"\")",
                ));
            }
            drive_st.bound.push(drive_bound_port);
            let drive_fd = drive_st.next_fd;
            drive_st.next_fd += 1;
            drive_st.bound.push(drive_fd);
            Ok(drive_fd)
        };
        let mut drive_noop_accept = |drive_fd: i64| {
            let _ = drive_fd;
            Err(drive_v(b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")"))
        };
        let mut drive_getsockname = move |drive_fd: i64| {
            let _ = drive_fd;
            let drive_st = drive_f2.borrow();
            let drive_port = drive_st
                .bound
                .iter()
                .rev()
                .find(|drive_p| **drive_p < 100 || **drive_p > 1000)
                .copied();
            Ok(drive_port)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_noop_write,
            read: &mut drive_noop_read,
            close: &mut drive_close,
            listen: &mut drive_listen,
            accept: &mut drive_noop_accept,
            getsockname: &mut drive_getsockname,
        };
        match crate::drive_ui::start(
            &mut drive_host,
            drive_endpoint,
            b"v",
            drive_harness(&drive_ctx.log, &drive_ctx.cap_mode),
        ) {
            Ok(mut drive_s) => {
                p(&drive_label, &drive_s.url.clone());
                crate::drive_ui::stop(&mut drive_host, &mut drive_s);
            }
            Err(drive_e) => {
                let mut drive_out = drive_v(b"err:");
                drive_out.extend_from_slice(&drive_err_text(&drive_e));
                p(&drive_label, &drive_out);
            }
        }
    }
    // double bind + serve_client driver + accept_step
    {
        drive_drain(&drive_ctx.log);
        drive_ctx.fake.borrow_mut().reads = vec![drive_cat(vec![
            drive_headers(b"kloop"),
            drive_frame(
                true,
                1,
                b"{\"id\":30,\"method\":\"ui.state\"}",
            ),
        ])];
        drive_ctx.fake.borrow_mut().read_idx = 0;
        drive_ctx.fake.borrow_mut().writes.clear();
        drive_ctx.fake.borrow_mut().accept_queue = vec![
            Ok(55),
            Err(drive_v(
                b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")",
            )),
        ];
        let drive_f1 = drive_ctx.fake.clone();
        let drive_f2 = drive_ctx.fake.clone();
        let drive_f3 = drive_ctx.fake.clone();
        let drive_f4 = drive_ctx.fake.clone();
        let drive_f5 = drive_ctx.fake.clone();
        let drive_f6 = drive_ctx.fake.clone();
        let mut drive_write = move |drive_fd: i64, drive_text: &[u8]| {
            let _ = drive_fd;
            drive_f1
                .borrow_mut()
                .writes
                .push(Vec::from(drive_text));
            Ok(drive_text.len() as i64)
        };
        let mut drive_read = move |drive_fd: i64, drive_cap: i64| {
            let _ = (drive_fd, drive_cap);
            let mut drive_st = drive_f2.borrow_mut();
            if drive_st.read_idx < drive_st.reads.len() {
                let drive_chunk =
                    drive_st.reads[drive_st.read_idx].clone();
                drive_st.read_idx += 1;
                Ok(drive_chunk)
            } else {
                Ok(Vec::new())
            }
        };
        let mut drive_close = move |drive_fd: i64| {
            drive_f3.borrow_mut().closed.push(drive_fd);
            Ok(())
        };
        let mut drive_listen = move |drive_port: i64| {
            let mut drive_st = drive_f4.borrow_mut();
            let drive_trunc = drive_port & 0xffff;
            let drive_bound_port =
                if drive_trunc == 0 { 4242 } else { drive_trunc };
            if drive_st.bound.contains(&drive_bound_port) {
                return Err(drive_v(
                    b"Unix.Unix_error(Unix.EADDRINUSE, \"bind\", \"\")",
                ));
            }
            drive_st.bound.push(drive_bound_port);
            let drive_fd = drive_st.next_fd;
            drive_st.next_fd += 1;
            drive_st.bound.push(drive_fd);
            Ok(drive_fd)
        };
        let mut drive_accept = move |drive_fd: i64| {
            let _ = drive_fd;
            let mut drive_st = drive_f5.borrow_mut();
            if drive_st.accept_queue.is_empty() {
                Err(drive_v(
                    b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")",
                ))
            } else {
                drive_st.accept_queue.remove(0)
            }
        };
        let mut drive_getsockname = move |drive_fd: i64| {
            let _ = drive_fd;
            let drive_st = drive_f6.borrow();
            let drive_port = drive_st
                .bound
                .iter()
                .rev()
                .find(|drive_p| **drive_p < 100 || **drive_p > 1000)
                .copied();
            Ok(drive_port)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_write,
            read: &mut drive_read,
            close: &mut drive_close,
            listen: &mut drive_listen,
            accept: &mut drive_accept,
            getsockname: &mut drive_getsockname,
        };
        // second start on the main server's bound port fails
        match crate::drive_ui::start(
            &mut drive_host,
            b"ws://127.0.0.1:4242",
            b"v",
            drive_harness(&drive_ctx.log, &drive_ctx.cap_mode),
        ) {
            Ok(mut drive_s) => {
                let mut drive_out = drive_v(b"ok:");
                drive_out.extend_from_slice(&drive_s.url.clone());
                p("start.double-bind", &drive_out);
                crate::drive_ui::stop(&mut drive_host, &mut drive_s);
            }
            Err(drive_e) => {
                let mut drive_out = drive_v(b"err:");
                drive_out.extend_from_slice(&drive_err_text(&drive_e));
                p("start.double-bind", &drive_out);
            }
        }
        assert!(
            crate::drive_ui::accept_step(
                &mut drive_host,
                &drive_ctx.server
            ) == crate::drive_ui::AcceptStep::Spawn(55)
        );
        assert!(
            crate::drive_ui::accept_step(
                &mut drive_host,
                &drive_ctx.server
            ) == crate::drive_ui::AcceptStep::Retry
        );
        crate::drive_ui::serve_client(
            &mut drive_host,
            &mut drive_ctx.server,
            55,
        );
        let drive_data =
            drive_cat(drive_ctx.fake.borrow().writes.clone());
        p("serve-driver.writes", &drive_data);
        assert!(drive_ctx.fake.borrow().closed.contains(&55));
        crate::drive_ui::stop(
            &mut drive_host,
            &mut drive_ctx.server,
        );
        assert!(
            crate::drive_ui::accept_step(
                &mut drive_host,
                &drive_ctx.server
            ) == crate::drive_ui::AcceptStep::Stopped
        );
        crate::drive_ui::stop(
            &mut drive_host,
            &mut drive_ctx.server,
        );
        p("start.stop-twice", b"ok");
        let drive_log = drive_drain(&drive_ctx.log);
        p("serve-driver.log", &drive_log);
    }
    p("done", b"done");
}

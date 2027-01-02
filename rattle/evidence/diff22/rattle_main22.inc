// Scenario mirror of diff22/oracle_main22.inc.

fn obj(fields: Vec<(Vec<u8>, Json)>) -> Json {
    Json::Object(fields)
}
fn s(v: &[u8]) -> Vec<u8> {
    Vec::from(v)
}
fn jstr(v: &[u8]) -> Json {
    Json::String(Vec::from(v))
}
fn join(parts: &[Vec<u8>], sep: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.extend_from_slice(sep);
        }
        out.extend_from_slice(part);
    }
    out
}

fn bus_probe() {
    let enc_calls = Rc::new(Cell::new(0i64));
    let enc = enc_calls.clone();
    let encode: bus::EncodeFn = Rc::new(move |data: &Json| {
        enc.set(enc.get() + 1);
        obj(vec![(s(b"enc"), data.clone())])
    });
    let d = bus::durable(b"session.created", 2, b"sessionID", encode.clone());
    let e = bus::ephemeral(b"ping", encode);
    let mut b = bus::create(false);
    let seen: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let seen1 = seen.clone();
    let l1 = move |payload: &bus::Payload| -> Result<(), Vec<u8>> {
        let mut entry = s(b"l1:");
        entry.extend_from_slice(&payload.type_);
        seen1.borrow_mut().push(entry);
        Ok(())
    };
    bus::listen(&mut b, 1, l1);
    let seen2 = seen.clone();
    bus::listen(&mut b, 1, move |payload: &bus::Payload| {
        let mut entry = s(b"l1:");
        entry.extend_from_slice(&payload.type_);
        seen2.borrow_mut().push(entry);
        Ok(())
    });
    let seen3 = seen.clone();
    bus::listen(&mut b, 3, move |payload: &bus::Payload| {
        let mut entry = s(b"l3:");
        entry.extend_from_slice(&payload.type_);
        seen3.borrow_mut().push(entry);
        Ok(())
    });
    let pay1 = bus::publish(&mut b, &d, obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    pi("bus.seq1", pay1.durable.as_ref().unwrap().seq);
    pi("bus.ver", pay1.durable.as_ref().unwrap().version);
    p("bus.agg", &pay1.durable.as_ref().unwrap().aggregate_id);
    let pay2 = bus::publish(&mut b, &d, obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    pi("bus.seq2", pay2.durable.as_ref().unwrap().seq);
    let pay3 = bus::publish(&mut b, &d, obj(vec![(s(b"sessionID"), jstr(b"s2"))])).unwrap();
    pi("bus.seq-other", pay3.durable.as_ref().unwrap().seq);
    let paye = bus::publish(&mut b, &e, obj(vec![])).unwrap();
    pb("bus.eph-none", paye.durable.is_none());
    pi("bus.enc-calls-nopersist", enc_calls.get());
    pi("bus.stored-nopersist", bus::stored(&b).len() as i64);
    p("bus.seen", &join(&seen.borrow(), b","));
    bus::unsubscribe(&mut b, 1);
    seen.borrow_mut().clear();
    let _ = bus::publish(&mut b, &e, obj(vec![])).unwrap();
    p("bus.seen-after-unsub-same-closure", &join(&seen.borrow(), b","));
    match bus::publish(&mut b, &d, obj(vec![(s(b"other"), jstr(b"x"))])) {
        Ok(_) => p("bus.missing", b"no-raise"),
        Err(msg) => p("bus.missing", &msg),
    }
    match bus::publish(&mut b, &d, obj(vec![(s(b"sessionID"), Json::Number(s(b"3")))])) {
        Ok(_) => p("bus.nonstring", b"no-raise"),
        Err(msg) => p("bus.nonstring", &msg),
    }
    match bus::publish(&mut b, &d, jstr(b"x")) {
        Ok(_) => p("bus.nonobject", b"no-raise"),
        Err(msg) => p("bus.nonobject", &msg),
    }
    let pay4 = bus::publish(&mut b, &d, obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    pi("bus.seq-after-fail", pay4.durable.as_ref().unwrap().seq);
    let pay5 = bus::publish(&mut b, &d, obj(vec![
        (s(b"sessionID"), jstr(b"dup")),
        (s(b"sessionID"), jstr(b"s1")),
    ])).unwrap();
    p("bus.dup-agg", &pay5.durable.as_ref().unwrap().aggregate_id);
    pi("bus.dup-seq", pay5.durable.as_ref().unwrap().seq);
    let mut bp = bus::create(true);
    enc_calls.set(0);
    let _ = bus::publish(&mut bp, &d, obj(vec![(s(b"sessionID"), jstr(b"a"))])).unwrap();
    let _ = bus::publish(&mut bp, &e, obj(vec![(s(b"x"), Json::Number(s(b"1")))])).unwrap();
    let _ = bus::publish(&mut bp, &d, obj(vec![(s(b"sessionID"), jstr(b"a"))])).unwrap();
    pi("bus.enc-calls-persist", enc_calls.get());
    for (i, (t, j)) in bus::stored(&bp).iter().enumerate() {
        let mut entry = t.clone();
        entry.push(b'=');
        entry.extend_from_slice(&json::to_string(j));
        p(&format!("bus.stored{}", i), &entry);
    }
    let all = bus::publish_all(&mut bp, vec![
        (e.clone(), obj(vec![])),
        (d.clone(), obj(vec![(s(b"sessionID"), jstr(b"a"))])),
    ]).unwrap();
    pi("bus.publish-all-len", all.len() as i64);
    pi("bus.publish-all-seq", all[1].durable.as_ref().unwrap().seq);
    let mut br = bus::create(false);
    let after = Rc::new(Cell::new(0i64));
    let raise_once = Rc::new(Cell::new(true));
    let raise_flag = raise_once.clone();
    bus::listen(&mut br, 1, move |_payload: &bus::Payload| {
        if raise_flag.get() {
            raise_flag.set(false);
            Err(s(b"boom"))
        } else {
            Ok(())
        }
    });
    let after_count = after.clone();
    bus::listen(&mut br, 2, move |_payload: &bus::Payload| {
        after_count.set(after_count.get() + 1);
        Ok(())
    });
    match bus::publish(&mut br, &d, obj(vec![(s(b"sessionID"), jstr(b"r"))])) {
        Ok(_) => p("bus.raise", b"no-raise"),
        Err(msg) => p("bus.raise", &msg),
    }
    pi("bus.raise-after", after.get());
    let payr2 = bus::publish(&mut br, &d, obj(vec![(s(b"sessionID"), jstr(b"r"))])).unwrap();
    pi("bus.raise-seq-consumed", payr2.durable.as_ref().unwrap().seq);
    pi("bus.raise-after2", after.get());
    let mut br2 = bus::create(false);
    bus::listen(&mut br2, 1, |_payload: &bus::Payload| Ok(()));
    let payr = bus::publish(&mut br2, &d, obj(vec![(s(b"sessionID"), jstr(b"r"))])).unwrap();
    pi("bus.raise-fresh-seq", payr.durable.as_ref().unwrap().seq);
}

fn loc(dir: &[u8], ws: Option<&[u8]>) -> bus::Location {
    bus::Location {
        directory: s(dir),
        workspace_id: ws.map(|w| s(w)),
    }
}
fn loc_json(dir: &[u8], ws: Option<&[u8]>) -> Json {
    let mut fields = vec![(s(b"directory"), jstr(dir))];
    if let Some(w) = ws {
        fields.push((s(b"workspaceID"), jstr(w)));
    }
    obj(fields)
}

fn routing_probe() {
    fn show_scopes(label: &str, scopes: &[Option<bus::Location>]) {
        let parts: Vec<Vec<u8>> = scopes.iter().map(|scope| match scope {
            None => s(b"*"),
            Some(x) => {
                let mut entry = x.directory.clone();
                entry.push(b'/');
                entry.extend_from_slice(
                    x.workspace_id.as_deref().unwrap_or(b"-"));
                entry
            }
        }).collect();
        p(label, &join(&parts, b";"));
    }
    let mut t = bus::routing_create();
    let sub_a = bus::subscribe(&mut t, Some(loc(b"/a", None)), None);
    let sub_b = bus::subscribe(&mut t, Some(loc(b"/b", Some(b"w1"))), None);
    let sub_all = bus::subscribe(&mut t, None, None);
    let sub_types = bus::subscribe(&mut t, None,
        Some(vec![s(b"session.created"), s(b"ping")]));
    let heard: Rc<RefCell<Vec<Vec<u8>>>> = Rc::new(RefCell::new(Vec::new()));
    let heard_push = heard.clone();
    bus::routing_listen(&mut t, move |ev: &bus::Event| {
        heard_push.borrow_mut().push(ev.id.clone());
        Ok(())
    });
    let dump = |label: &str,
                sub_a: &bus::Subscriber,
                sub_b: &bus::Subscriber,
                sub_all: &bus::Subscriber,
                sub_types: &bus::Subscriber| {
        let ids = |sub: &bus::Subscriber| -> Vec<u8> {
            let parts: Vec<Vec<u8>> = bus::received(sub).iter().map(|ev| {
                let mut entry = ev.id.clone();
                entry.push(b':');
                entry.extend_from_slice(&ev.type_);
                entry
            }).collect();
            join(&parts, b",")
        };
        p(&format!("{}.a", label), &ids(sub_a));
        p(&format!("{}.b", label), &ids(sub_b));
        p(&format!("{}.all", label), &ids(sub_all));
        p(&format!("{}.types", label), &ids(sub_types));
    };
    let ev1 = bus::routing_publish(&mut t, None, None, b"session.created",
        obj(vec![(s(b"sessionID"), jstr(b"s1")),
                 (s(b"location"), loc_json(b"/a", None))])).unwrap();
    p("route.ev1-id", &ev1.id);
    dump("route.created", &sub_a, &sub_b, &sub_all, &sub_types);
    let ev2 = bus::routing_publish(&mut t, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    p("route.ev2-id", &ev2.id);
    dump("route.updated", &sub_a, &sub_b, &sub_all, &sub_types);
    let ev3 = bus::routing_publish(&mut t, Some(s(b"custom")), None,
        b"ping", obj(vec![])).unwrap();
    p("route.ev3-id", &ev3.id);
    let ev4 = bus::routing_publish(&mut t, None, None, b"ping",
        obj(vec![])).unwrap();
    p("route.ev4-id-after-custom", &ev4.id);
    dump("route.ping", &sub_a, &sub_b, &sub_all, &sub_types);
    let _ = bus::routing_publish(&mut t, None, None, b"session.moved",
        obj(vec![(s(b"sessionID"), jstr(b"s1")),
                 (s(b"location"), loc_json(b"/b", Some(b"w1")))])).unwrap();
    dump("route.moved", &sub_a, &sub_b, &sub_all, &sub_types);
    let _ = bus::routing_publish(&mut t, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    dump("route.after-move", &sub_a, &sub_b, &sub_all, &sub_types);
    let _ = bus::routing_publish(&mut t, None, None, b"session.forked",
        obj(vec![(s(b"sessionID"), jstr(b"s2")),
                 (s(b"parentID"), jstr(b"s1"))])).unwrap();
    dump("route.forked", &sub_a, &sub_b, &sub_all, &sub_types);
    let _ = bus::routing_publish(&mut t, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s2"))])).unwrap();
    dump("route.fork-child", &sub_a, &sub_b, &sub_all, &sub_types);
    let _ = bus::routing_publish(&mut t, None, None, b"session.deleted",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    dump("route.deleted", &sub_a, &sub_b, &sub_all, &sub_types);
    let _ = bus::routing_publish(&mut t, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    dump("route.after-delete", &sub_a, &sub_b, &sub_all, &sub_types);
    p("route.heard", &join(&heard.borrow(), b","));
    let mut t2 = bus::routing_create();
    bus::seed(&mut t2, b"s1", loc(b"/a", None));
    show_scopes("scope.explicit", &bus::route(&mut t2,
        Some(&loc(b"/x", None)), b"session.updated",
        &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.explicit-moved", &bus::route(&mut t2,
        Some(&loc(b"/x", None)), b"session.moved",
        &obj(vec![(s(b"sessionID"), jstr(b"s1")),
                  (s(b"location"), loc_json(b"/y", None))])));
    show_scopes("scope.explicit-moved-same", &bus::route(&mut t2,
        Some(&loc(b"/y", None)), b"session.moved",
        &obj(vec![(s(b"sessionID"), jstr(b"s1")),
                  (s(b"location"), loc_json(b"/y", None))])));
    show_scopes("scope.explicit-moved-noloc", &bus::route(&mut t2,
        Some(&loc(b"/x", None)), b"session.moved",
        &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.non-session", &bus::route(&mut t2, None, b"ping",
        &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.session-bare", &bus::route(&mut t2, None, b"session",
        &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.session-dot", &bus::route(&mut t2, None, b"session.",
        &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.sessionx", &bus::route(&mut t2, None, b"sessionx.y",
        &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.created-noloc", &bus::route(&mut t2, None,
        b"session.created", &obj(vec![(s(b"sessionID"), jstr(b"s9"))])));
    show_scopes("scope.created-badloc", &bus::route(&mut t2, None,
        b"session.created",
        &obj(vec![(s(b"sessionID"), jstr(b"s9")),
                  (s(b"location"), obj(vec![(s(b"workspaceID"), jstr(b"w"))]))])));
    show_scopes("scope.created-ws-nonstring", &bus::route(&mut t2, None,
        b"session.created",
        &obj(vec![(s(b"sessionID"), jstr(b"s9")),
                  (s(b"location"), obj(vec![
                      (s(b"directory"), jstr(b"/d")),
                      (s(b"workspaceID"), Json::Number(s(b"1")))]))])));
    show_scopes("scope.moved-noowner", &bus::route(&mut t2, None,
        b"session.moved",
        &obj(vec![(s(b"sessionID"), jstr(b"ghost")),
                  (s(b"location"), loc_json(b"/z", None))])));
    show_scopes("scope.moved-nodest", &bus::route(&mut t2, None,
        b"session.moved", &obj(vec![(s(b"sessionID"), jstr(b"s1"))])));
    show_scopes("scope.moved-neither", &bus::route(&mut t2, None,
        b"session.moved", &obj(vec![(s(b"sessionID"), jstr(b"ghost2"))])));
    show_scopes("scope.moved-same", &bus::route(&mut t2, None,
        b"session.moved",
        &obj(vec![(s(b"sessionID"), jstr(b"s1")),
                  (s(b"location"), loc_json(b"/a", None))])));
    show_scopes("scope.forked-noparent", &bus::route(&mut t2, None,
        b"session.forked",
        &obj(vec![(s(b"sessionID"), jstr(b"s3")),
                  (s(b"parentID"), jstr(b"ghost"))])));
    show_scopes("scope.unknown-session", &bus::route(&mut t2, None,
        b"session.updated", &obj(vec![(s(b"sessionID"), jstr(b"ghost"))])));
    show_scopes("scope.no-sessionid", &bus::route(&mut t2, None,
        b"session.updated", &obj(vec![])));
    let _ = bus::route(&mut t2, None, b"session.created",
        &obj(vec![(s(b"sessionID"), jstr(b"s7")),
                  (s(b"location"), loc_json(b"/c", None))]));
    show_scopes("scope.after-route-created", &bus::route(&mut t2, None,
        b"session.updated", &obj(vec![(s(b"sessionID"), jstr(b"s7"))])));
    pb("match.none-sub",
        bus::scope_matches(&[Some(loc(b"/a", None))], None));
    pb("match.broadcast",
        bus::scope_matches(&[None], Some(&loc(b"/a", None))));
    pb("match.hit", bus::scope_matches(
        &[Some(loc(b"/b", None)), Some(loc(b"/a", None))],
        Some(&loc(b"/a", None))));
    pb("match.miss", bus::scope_matches(
        &[Some(loc(b"/b", None))], Some(&loc(b"/a", None))));
    pb("match.empty", bus::scope_matches(&[], Some(&loc(b"/a", None))));
    pb("match.ws-diff", bus::scope_matches(
        &[Some(loc(b"/a", Some(b"w")))], Some(&loc(b"/a", None))));
    let mut t3 = bus::routing_create();
    let sub3 = bus::subscribe(&mut t3, Some(loc(b"/a", None)), None);
    let r1 = bus::replay(&mut t3, false, b"r1", b"session.created",
        obj(vec![(s(b"sessionID"), jstr(b"s1")),
                 (s(b"location"), loc_json(b"/a", None))])).unwrap();
    p("replay.silent-id", &r1.id);
    pb("replay.silent-loc-none", r1.location.is_none());
    pi("replay.silent-queue", bus::received(&sub3).len() as i64);
    let _ = bus::routing_publish(&mut t3, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    pi("replay.owner-claimed", bus::received(&sub3).len() as i64);
    let _ = bus::replay(&mut t3, false, b"r2", b"session.forked",
        obj(vec![(s(b"sessionID"), jstr(b"s2")),
                 (s(b"parentID"), jstr(b"s1"))])).unwrap();
    let _ = bus::routing_publish(&mut t3, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s2"))])).unwrap();
    pi("replay.fork-not-claimed", bus::received(&sub3).len() as i64);
    let _ = bus::replay(&mut t3, false, b"r3", b"session.moved",
        obj(vec![(s(b"sessionID"), jstr(b"s1")),
                 (s(b"location"), loc_json(b"/b", None))])).unwrap();
    let _ = bus::routing_publish(&mut t3, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    pi("replay.moved-away", bus::received(&sub3).len() as i64);
    let _ = bus::replay(&mut t3, true, b"r4", b"session.created",
        obj(vec![(s(b"sessionID"), jstr(b"s5")),
                 (s(b"location"), loc_json(b"/a", None))])).unwrap();
    pi("replay.publish-queue", bus::received(&sub3).len() as i64);
    let ev_next = bus::routing_publish(&mut t3, None, None, b"ping",
        obj(vec![])).unwrap();
    p("replay.next-id", &ev_next.id);
    let _ = bus::replay(&mut t3, false, b"r5", b"session.deleted",
        obj(vec![(s(b"sessionID"), jstr(b"s5"))])).unwrap();
    let _ = bus::routing_publish(&mut t3, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s5"))])).unwrap();
    pi("replay.deleted-broadcast", bus::received(&sub3).len() as i64);
    let mut t4 = bus::routing_create();
    let sub4 = bus::subscribe(&mut t4, Some(loc(b"/a", None)), None);
    let raise4 = Rc::new(Cell::new(true));
    let raise_flag = raise4.clone();
    bus::routing_listen(&mut t4, move |_ev: &bus::Event| {
        if raise_flag.get() {
            raise_flag.set(false);
            Err(s(b"rboom"))
        } else {
            Ok(())
        }
    });
    match bus::routing_publish(&mut t4, None, None, b"session.created",
        obj(vec![(s(b"sessionID"), jstr(b"s1")),
                 (s(b"location"), loc_json(b"/a", None))])) {
        Ok(_) => p("route.raise", b"no-raise"),
        Err(msg) => p("route.raise", &msg),
    }
    pi("route.raise-queue", bus::received(&sub4).len() as i64);
    let _ = bus::routing_publish(&mut t4, None, None, b"session.updated",
        obj(vec![(s(b"sessionID"), jstr(b"s1"))])).unwrap();
    pi("route.raise-no-transition", bus::received(&sub4).len() as i64);
    let all3 = bus::routing_publish_all(&mut t3, vec![
        (s(b"ping"), obj(vec![])),
        (s(b"session.updated"), obj(vec![(s(b"sessionID"), jstr(b"s5"))])),
    ]).unwrap();
    let ids: Vec<Vec<u8>> = all3.iter().map(|ev| ev.id.clone()).collect();
    p("route.publish-all-ids", &join(&ids, b","));
}

fn base() -> message::Base {
    message::Base {
        id: s(b"m1"),
        metadata: None,
        time_created: 1,
    }
}
fn mjstr(v: &[u8]) -> MessageJson {
    MessageJson::String(s(v))
}
fn file(mime_type: &[u8], data: &[u8],
        extra: Vec<(Vec<u8>, MessageJson)>) -> MessageJson {
    let mut fields = vec![
        (s(b"mime"), mjstr(mime_type)),
        (s(b"data"), mjstr(data)),
    ];
    fields.extend(extra);
    MessageJson::Object(fields)
}
fn user(files: Vec<MessageJson>) -> Message {
    Message::User {
        base: base(),
        text: s(b"t"),
        files: Some(files),
        agents: None,
        skills: None,
    }
}
fn show_split(label: &str, msg: Message) {
    let (stored, blobs) = session_blob::split(msg);
    p(&format!("{}.stored", label), &message_json::to_string(&stored));
    for (i, blob) in blobs.iter().enumerate() {
        let mut entry = blob.hash.clone();
        entry.push(b'|');
        entry.extend_from_slice(&blob.mime);
        entry.push(b'|');
        entry.extend_from_slice(blob.name.as_deref().unwrap_or(b"-"));
        entry.push(b'|');
        entry.extend_from_slice(hex(&blob.bytes).as_bytes());
        p(&format!("{}.blob{}", label, i), &entry);
    }
    pi(&format!("{}.nblobs", label), blobs.len() as i64);
    for (i, (hash, mime_type, name)) in
        session_blob::refs_of(&stored).iter().enumerate()
    {
        let mut entry = hash.clone();
        entry.push(b'|');
        entry.extend_from_slice(mime_type);
        entry.push(b'|');
        entry.extend_from_slice(name.as_deref().unwrap_or(b"-"));
        p(&format!("{}.ref{}", label, i), &entry);
    }
}
fn tool(state: ToolState) -> Message {
    Message::Assistant {
        base: base(),
        agent: s(b"a"),
        model: message::ModelRef {
            id: s(b"m"),
            provider_id: s(b"p"),
            variant: None,
        },
        credential_id: None,
        content: vec![AssistantContent::Tool {
            id: s(b"t1"),
            name: s(b"read"),
            executed: None,
            native: None,
            state,
            time_created: 1,
            time_ran: None,
            time_completed: None,
        }],
        snapshot: None,
        finish: None,
        raw_finish: None,
        native: None,
        cost: None,
        tokens: None,
        error: None,
        retry: None,
        time_first_token: None,
        time_streamed: None,
        time_completed: None,
    }
}
fn tf(uri: &[u8], mime_type: &[u8], name: Option<&[u8]>) -> ToolContent {
    ToolContent::File {
        uri: s(uri),
        mime: s(mime_type),
        name: name.map(|n| s(n)),
    }
}
fn tool_error() -> message::Error {
    message::Error {
        type_: s(b"E"),
        message: s(b"m"),
        status: None,
        retry_after_ms: None,
    }
}

fn blob_probe() {
    pb("blob.is-hash-ok", session_blob::is_hash(&vec![b'a'; 64]));
    pb("blob.is-hash-upper", session_blob::is_hash(&vec![b'A'; 64]));
    pb("blob.is-hash-short", session_blob::is_hash(&vec![b'a'; 63]));
    pb("blob.is-hash-g", session_blob::is_hash(&vec![b'g'; 64]));
    let h = session_blob::hash_of_bytes(b"hello");
    p("blob.hash-hello", &h);
    p("blob.ref", &session_blob::ref_of_hash(&h));
    let mut media_ref = s(b"media:");
    media_ref.extend_from_slice(&h);
    p("blob.hash-of-ref",
        session_blob::hash_of_ref(&media_ref).as_deref().unwrap_or(b"-"));
    p("blob.hash-of-ref-bad",
        session_blob::hash_of_ref(b"media:xyz").as_deref().unwrap_or(b"-"));
    let mut nocolon = s(b"media");
    nocolon.extend_from_slice(&h);
    p("blob.hash-of-ref-nocolon",
        session_blob::hash_of_ref(&nocolon).as_deref().unwrap_or(b"-"));
    let mut extra = media_ref.clone();
    extra.push(b'a');
    p("blob.hash-of-ref-extra",
        session_blob::hash_of_ref(&extra).as_deref().unwrap_or(b"-"));
    p("blob.b64", &mime::base64_decode(b"aGVsbG8="));
    p("blob.b64-nopad", &mime::base64_decode(b"aGVsbG8"));
    p("blob.b64-rem2", &mime::base64_decode(b"aGk"));
    p("blob.b64-rem1", &mime::base64_decode(b"a"));
    p("blob.b64-invalid", &mime::base64_decode(b"a!VsbG8="));
    p("blob.b64-pad-mid", &mime::base64_decode(b"aG==aGk="));
    p("blob.b64-empty", &mime::base64_decode(b""));
    p("blob.b64-ws", &mime::base64_decode(b"aGVs bG8="));
    pb("blob.valid-b64", mime::is_valid_base64(b"aGVsbG8="));
    pb("blob.valid-b64-ws", mime::is_valid_base64(b"aGVs bG8="));
    pb("blob.valid-b64-empty", mime::is_valid_base64(b""));
    pb("blob.valid-b64-pad3", mime::is_valid_base64(b"a==="));
    pb("blob.valid-b64-len5", mime::is_valid_base64(b"aGVsb"));
    show_split("split.user", user(vec![
        file(b"image/png", b"aGVsbG8=", vec![
            (s(b"name"), mjstr(b"x.png")),
            (s(b"uri"), mjstr(b"old")),
        ]),
        file(b"text/plain", b"aGVsbG8=", vec![]),
        file(b"application/x-directory", b"aGVsbG8=", vec![]),
        file(b"image/png", b"aGVsbG8=", vec![
            (s(b"name"), mjstr(b"dup.png")),
        ]),
        file(b"image/jpeg", b"d29ybGQ=", vec![]),
        MessageJson::Object(vec![(s(b"mime"), mjstr(b"image/png"))]),
        MessageJson::Object(vec![(s(b"data"), mjstr(b"aGVsbG8="))]),
        mjstr(b"notafile"),
    ]));
    show_split("split.user-nofiles", Message::User {
        base: base(),
        text: s(b"t"),
        files: None,
        agents: None,
        skills: None,
    });
    show_split("split.user-empty", user(vec![]));
    show_split("split.tool-completed", tool(ToolState::Completed {
        input: vec![],
        metadata: None,
        content: vec![
            tf(b"data:image/png;base64,aGVsbG8=", b"image/png", Some(b"a.png")),
            tf(b"data:text/plain;base64,aGVsbG8=", b"text/plain", None),
            tf(b"data:image/png;base64,d29ybGQ=", b"image/png", None),
            tf(b"https://x/y.png", b"image/png", None),
            ToolContent::Text { text: s(b"hi") },
        ],
    }));
    show_split("split.tool-error", tool(ToolState::Error {
        input: vec![],
        metadata: None,
        error: tool_error(),
        content: Some(vec![tf(b"data:;base64,aGVsbG8=", b"image/gif", None)]),
    }));
    show_split("split.tool-error-none", tool(ToolState::Error {
        input: vec![],
        metadata: None,
        error: tool_error(),
        content: None,
    }));
    show_split("split.tool-streaming", tool(ToolState::Streaming {
        input: s(b"{}"),
    }));
    show_split("split.system", Message::System {
        base: base(),
        text: s(b"s"),
        description: None,
    });
    let uris: Vec<&[u8]> = vec![
        b"data:image/png;BASE64,aGVsbG8=",
        b"data:image/png;base64;charset=utf-8,aGVsbG8=",
        b"data:;base64,",
        b"data:base64,aGVsbG8=",
        b"data:,aGVsbG8=",
        b"data:image/png;base64,aGVs,bG8=",
        b"DATA:image/png;base64,aGVsbG8=",
        b"data:image/png;base64",
    ];
    for (i, uri) in uris.iter().enumerate() {
        show_split(&format!("split.uri{}", i), tool(ToolState::Completed {
            input: vec![],
            metadata: None,
            content: vec![tf(uri, b"image/png", None)],
        }));
    }
    let stored_user = user(vec![
        MessageJson::Object(vec![
            (s(b"uri"), MessageJson::String(media_ref.clone())),
            (s(b"mime"), mjstr(b"image/png")),
            (s(b"name"), mjstr(b"n")),
        ]),
        MessageJson::Object(vec![
            (s(b"uri"), MessageJson::String(media_ref.clone())),
            (s(b"mime"), mjstr(b"image/jpeg")),
        ]),
        MessageJson::Object(vec![
            (s(b"uri"), mjstr(b"media:bad")),
            (s(b"mime"), mjstr(b"image/png")),
        ]),
        MessageJson::Object(vec![
            (s(b"uri"), MessageJson::String(media_ref.clone())),
        ]),
    ]);
    for (i, (hash, mime_type, name)) in
        session_blob::refs_of(&stored_user).iter().enumerate()
    {
        let mut entry = hash.clone();
        entry.push(b'|');
        entry.extend_from_slice(mime_type);
        entry.push(b'|');
        entry.extend_from_slice(name.as_deref().unwrap_or(b"-"));
        p(&format!("refs.hand{}", i), &entry);
    }
}

fn path_str(path: &[u8]) -> String {
    String::from_utf8_lossy(path).into_owned()
}

fn stage_probe() {
    let dir = b"/tmp/xhj_rattle22_fix/blobs";
    let mut exists = |path: &[u8]| -> bool {
        std::fs::metadata(path_str(path)).is_ok()
    };
    let mut mkdir = |path: &[u8], mode: i64|
        -> Result<(), session_blob::MkdirError> {
        use std::os::unix::fs::PermissionsExt;
        match std::fs::create_dir(path_str(path)) {
            Ok(()) => {
                let _ = std::fs::set_permissions(
                    path_str(path),
                    std::fs::Permissions::from_mode(mode as u32));
                Ok(())
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                Err(session_blob::MkdirError::Exists)
            }
            Err(_) => Err(session_blob::MkdirError::Other(s(b"mkdir"))),
        }
    };
    let mut chmod = |path: &[u8], mode: i64| -> Result<(), Vec<u8>> {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(
            path_str(path),
            std::fs::Permissions::from_mode(mode as u32))
            .map_err(|_| s(b"chmod"))
    };
    let counter = Rc::new(Cell::new(0i64));
    let counter_next = counter.clone();
    let mut descending_id = move || -> Vec<u8> {
        counter_next.set(counter_next.get() + 1);
        s(format!("fakeid{:020}", counter_next.get()).as_bytes())
    };
    let mut write_excl = |path: &[u8], mode: i64, bytes: &[u8]|
        -> Result<(), Vec<u8>> {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let mut file = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode as u32)
            .open(path_str(path))
            .map_err(|_| s(b"open"))?;
        file.write_all(bytes).map_err(|_| s(b"write"))?;
        file.sync_all().map_err(|_| s(b"fsync"))?;
        Ok(())
    };
    let mut rename = |from: &[u8], to: &[u8]| -> Result<(), Vec<u8>> {
        std::fs::rename(path_str(from), path_str(to))
            .map_err(|_| s(b"rename"))
    };
    let mut remove = |path: &[u8]| -> Result<(), Vec<u8>> {
        std::fs::remove_file(path_str(path)).map_err(|_| s(b"remove"))
    };
    let mut host = session_blob::Host {
        exists: &mut exists,
        mkdir: &mut mkdir,
        chmod: &mut chmod,
        descending_id: &mut descending_id,
        write_excl: &mut write_excl,
        rename: &mut rename,
        remove: &mut remove,
    };
    let blob = session_blob::Blob {
        hash: session_blob::hash_of_bytes(b"hello"),
        bytes: s(b"hello"),
        mime: s(b"image/png"),
        name: None,
    };
    match session_blob::stage(&mut host, dir, &blob) {
        Ok(()) => p("stage.first", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("stage.first", &entry);
        }
    }
    let target = filename_util::concat(dir, &blob.hash);
    let mode_of = |path: &[u8]| -> i64 {
        use std::os::unix::fs::PermissionsExt;
        std::fs::metadata(path_str(path))
            .map(|m| (m.permissions().mode() & 0o7777) as i64)
            .unwrap_or(-1)
    };
    pi("stage.mode", mode_of(&target));
    pi("stage.dir-mode", mode_of(dir));
    pi("stage.parent-mode", mode_of(b"/tmp/xhj_rattle22_fix"));
    p("stage.content", &std::fs::read(path_str(&target)).unwrap_or_default());
    match session_blob::stage(&mut host, dir, &blob) {
        Ok(()) => p("stage.again", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("stage.again", &entry);
        }
    }
    pi("stage.mode-again", mode_of(&target));
    let listing = |dir: &[u8]| -> Vec<u8> {
        let mut names: Vec<Vec<u8>> = std::fs::read_dir(path_str(dir))
            .map(|entries| entries
                .filter_map(|entry| entry.ok())
                .map(|entry| entry.file_name().to_string_lossy()
                    .into_owned().into_bytes())
                .collect())
            .unwrap_or_default();
        names.sort();
        join(&names, b",")
    };
    p("stage.dir-listing", &listing(dir));
    let blob2 = session_blob::Blob {
        hash: session_blob::hash_of_bytes(b"world"),
        bytes: s(b"world"),
        mime: s(b"image/png"),
        name: None,
    };
    let target2 = filename_util::concat(dir, &blob2.hash);
    std::fs::write(path_str(&target2), b"WRONG").unwrap();
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(
            path_str(&target2), std::fs::Permissions::from_mode(0o644));
    }
    match session_blob::stage(&mut host, dir, &blob2) {
        Ok(()) => p("stage.existing", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("stage.existing", &entry);
        }
    }
    p("stage.existing-content",
        &std::fs::read(path_str(&target2)).unwrap_or_default());
    pi("stage.existing-mode", mode_of(&target2));
    let file_dir = b"/tmp/xhj_rattle22_fix/afile";
    std::fs::write(path_str(file_dir), b"x").unwrap();
    match session_blob::stage(&mut host, b"/tmp/xhj_rattle22_fix/afile/sub", &blob) {
        Ok(()) => p("stage.under-file", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("stage.under-file", &entry);
        }
    }
    match session_blob::stage(&mut host, file_dir, &blob) {
        Ok(()) => p("stage.dir-is-file", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("stage.dir-is-file", &entry);
        }
    }
    let bad = session_blob::Blob {
        hash: s(b"no/such/hash"),
        bytes: blob.bytes.clone(),
        mime: blob.mime.clone(),
        name: None,
    };
    match session_blob::stage_all(&mut host, dir,
        &[blob.clone(), bad, blob2.clone()]) {
        Ok(()) => p("stage.all", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("stage.all", &entry);
        }
    }
    p("stage.dir-listing2", &listing(dir));
    let msg = user(vec![file(b"image/png", b"aGVsbG8=", vec![])]);
    match session_blob::externalize(&mut host, false, b"/nonexistent/x",
        msg.clone()) {
        Ok((stored, blobs)) => {
            p("ext.disabled", &message_json::to_string(&stored));
            pi("ext.disabled-blobs", blobs.len() as i64);
        }
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("ext.disabled", &entry);
        }
    }
    match session_blob::externalize(&mut host, true, dir, msg.clone()) {
        Ok((stored, blobs)) => {
            p("ext.enabled", &message_json::to_string(&stored));
            pi("ext.enabled-blobs", blobs.len() as i64);
        }
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("ext.enabled", &entry);
        }
    }
    match session_blob::externalize(&mut host, true,
        b"/tmp/xhj_rattle22_fix/afile/sub", msg) {
        Ok(_) => p("ext.enabled-baddir", b"ok"),
        Err(m) => {
            let mut entry = s(b"err:");
            entry.extend_from_slice(&m);
            p("ext.enabled-baddir", &entry);
        }
    }
}

fn fs_probe() {
    let dir_cases: Vec<Vec<Vec<u8>>> = vec![
        vec![],
        vec![s(b"a.txt")],
        vec![s(b"a/b.txt"), s(b"a/c/d.txt"), s(b"a/b/e.txt"),
             s(b"x.txt"), s(b"/abs.txt"), s(b"a//b.txt"), s(b"trailing/")],
    ];
    for (i, files) in dir_cases.iter().enumerate() {
        p(&format!("fs.dirs{}", i),
            &join(&fs_search::directories_of(files), b","));
    }
    let trims: Vec<&[u8]> = vec![
        b"", b"  a b  ", b"\t\tx\t", b" \t ", b"a", b"\n a \n",
    ];
    for (i, q) in trims.iter().enumerate() {
        p(&format!("fs.trim{}", i), &fs_search::trim(q));
    }
    let scores: Vec<(&[u8], &[u8])> = vec![
        (b"", b"a.txt"), (b"main", b"src/main.ml"),
        (b"main", b"src/Main.ml"), (b"main", b".gitignore"),
        (b"mn", b"src/main.ml"), (b"xyz", b"src/main.ml"),
        (b"abc", b"aXbXc"), (b"abc", b"acb"), (b"ab", b"ba"),
        (b"a", b"a"), (b"a", b"ba"), (b"a", b"b/a"),
        (b"foo", b"src/foo_bar.ml"), (b"foobar", b"src/fooBar.ml"),
        (b"fb", b"src/fooBar.ml"), (b"test", b"test/test_serve.ml"),
        (b"serve", b"test/test_serve.ml"), (b"longquery", b"lq"),
        (b"aaa", b"aaaaaa"), (b"Main", b"src/main.ml"),
        (b"MAIN", b"src/main.ml"), (b".git", b".gitignore"),
        (b"git", b".gitignore"), (b"a/b", b"a/b/c.txt"),
        (b"deep", b"a/b/c/d/e/deep.txt"),
        (b"x", b"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaax"),
    ];
    for (i, (q, path)) in scores.iter().enumerate() {
        match fs_search::fff_score(q, path) {
            Some(score) => pi(&format!("fs.score{}", i), score),
            None => p(&format!("fs.score{}", i), b"none"),
        }
    }
    let env: Rc<RefCell<Vec<(Vec<u8>, Vec<u8>)>>> =
        Rc::new(RefCell::new(vec![(s(b"HOME"), s(b"/root"))]));
    let set_env = |env: &Rc<RefCell<Vec<(Vec<u8>, Vec<u8>)>>>,
                   key: &[u8], value: &[u8]| {
        let mut env = env.borrow_mut();
        env.retain(|(k, _)| k.as_slice() != key);
        env.push((s(key), s(value)));
    };
    let rg_present = Rc::new(Cell::new(false));
    let rg_result: Rc<RefCell<Result<fs_search::RgOutcome, Vec<u8>>>> =
        Rc::new(RefCell::new(Err(s(b"Search is not available on local yet."))));
    let rg_calls: Rc<RefCell<Vec<(Vec<u8>, Vec<Vec<u8>>, i64)>>> =
        Rc::new(RefCell::new(Vec::new()));
    let env_get = env.clone();
    let mut getenv = move |name: &[u8]| -> Option<Vec<u8>> {
        env_get.borrow().iter()
            .find(|(k, _)| k.as_slice() == name)
            .map(|(_, v)| v.clone())
    };
    let mut exists = |path: &[u8]| -> bool {
        std::fs::metadata(path_str(path)).is_ok()
    };
    let rg_present_get = rg_present.clone();
    let mut find_rg = move || -> Option<Vec<u8>> {
        if rg_present_get.get() {
            Some(s(b"/fake/rg"))
        } else {
            None
        }
    };
    let rg_result_get = rg_result.clone();
    let rg_calls_push = rg_calls.clone();
    let mut run_rg = move |cwd: &[u8], args: &[Vec<u8>], max_items: i64|
        -> Result<fs_search::RgOutcome, Vec<u8>> {
        rg_calls_push.borrow_mut()
            .push((s(cwd), args.to_vec(), max_items));
        rg_result_get.borrow().clone()
    };
    let mut readdir = |path: &[u8]| -> Option<Vec<Vec<u8>>> {
        std::fs::read_dir(path_str(path)).ok().map(|entries| {
            entries.filter_map(|entry| entry.ok())
                .map(|entry| entry.file_name().to_string_lossy()
                    .into_owned().into_bytes())
                .collect()
        })
    };
    let mut lstat_kind = |path: &[u8]| -> Option<fs_search::FileKind> {
        std::fs::symlink_metadata(path_str(path)).ok().map(|m| {
            let file_type = m.file_type();
            if file_type.is_dir() {
                fs_search::FileKind::Dir
            } else if file_type.is_file() {
                fs_search::FileKind::Reg
            } else {
                fs_search::FileKind::Other
            }
        })
    };
    let mut now = || -> f64 { 1000.0 };
    let mut host = fs_search::Host {
        getenv: &mut getenv,
        os_type: s(b"Unix"),
        exists: &mut exists,
        find_rg: &mut find_rg,
        run_rg: &mut run_rg,
        readdir: &mut readdir,
        lstat_kind: &mut lstat_kind,
        now: &mut now,
    };
    let tree = b"/tmp/xhj_rattle22_fix/tree";
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"");
    pb("fs.fff-empty-env", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"0");
    pb("fs.fff-zero", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"false");
    pb("fs.fff-false", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"TRUE");
    pb("fs.fff-TRUE", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"1");
    pb("fs.fff-one", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"yes");
    pb("fs.fff-yes", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b" true");
    pb("fs.fff-space-true", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"OPENCODE_DISABLE_FFF", b"0");
    pb("fs.fff-nogit",
        fs_search::fff_enabled(&mut host, b"/tmp/xhj_rattle22_fix/plain"));
    set_env(&env, b"HOME", tree);
    pb("fs.fff-home", fs_search::fff_enabled(&mut host, tree));
    set_env(&env, b"HOME", b"/root");
    let mut search = fs_search::create();
    let show_find = |search: &mut fs_search::FsSearch,
                     host: &mut fs_search::Host,
                     label: &str,
                     directory: &[u8],
                     query: &[u8],
                     kind: Option<&[u8]>,
                     limit: i64| {
        let entries = fs_search::find(
            search, host, directory, query, kind, limit);
        let parts: Vec<Vec<u8>> = entries.iter().map(|entry| {
            let mut item = entry.path.clone();
            item.push(b':');
            item.extend_from_slice(&entry.kind);
            item
        }).collect();
        p(label, &join(&parts, b","));
    };
    show_find(&mut search, &mut host, "find.fff-empty", tree, b"", None, 100);
    show_find(&mut search, &mut host, "find.fff-empty-file", tree, b"",
        Some(b"file"), 100);
    show_find(&mut search, &mut host, "find.fff-empty-dir", tree, b"  ",
        Some(b"directory"), 100);
    show_find(&mut search, &mut host, "find.fff-empty-limit3", tree, b"",
        None, 3);
    show_find(&mut search, &mut host, "find.fff-empty-limit0", tree, b"",
        None, 0);
    show_find(&mut search, &mut host, "find.fff-main", tree, b"main",
        None, 100);
    show_find(&mut search, &mut host, "find.fff-main-trim", tree,
        b"  main\t", None, 100);
    show_find(&mut search, &mut host, "find.fff-kind-bogus", tree, b"main",
        Some(b"bogus"), 100);
    show_find(&mut search, &mut host, "find.fff-limit-neg", tree, b"main",
        None, -1);
    let plain = b"/tmp/xhj_rattle22_fix/plain";
    show_find(&mut search, &mut host, "find.plain-empty", plain, b"",
        None, 100);
    show_find(&mut search, &mut host, "find.plain-main", plain, b"main",
        None, 100);
    show_find(&mut search, &mut host, "find.plain-main-file", plain,
        b"main", Some(b"file"), 100);
    show_find(&mut search, &mut host, "find.plain-space", plain, b" ",
        None, 100);
    show_find(&mut search, &mut host, "find.plain-link", plain, b"link",
        None, 100);
    std::fs::write("/tmp/xhj_rattle22_fix/plain/newfile.txt", b"n").unwrap();
    show_find(&mut search, &mut host, "find.plain-cached", plain,
        b"newfile", None, 100);
    rg_present.set(true);
    *rg_result.borrow_mut() = Ok(fs_search::RgOutcome {
        lines: vec![s(b"rg/a.txt"), s(b"rg/b.txt")],
        code: 0,
        stderr: vec![],
        timed_out: false,
    });
    show_find(&mut search, &mut host, "find.rg-ok",
        b"/tmp/xhj_rattle22_fix/rgtree", b"a", None, 100);
    let calls: Vec<Vec<u8>> = rg_calls.borrow().iter().map(|(cwd, args, max_items)| {
        let mut entry = cwd.clone();
        entry.push(b'|');
        entry.extend_from_slice(&join(args, b" "));
        entry.push(b'|');
        entry.extend_from_slice(max_items.to_string().as_bytes());
        entry
    }).collect();
    p("find.rg-calls", &join(&calls, b";"));
    *rg_result.borrow_mut() = Ok(fs_search::RgOutcome {
        lines: vec![s(b"rg/c.txt")],
        code: 2,
        stderr: s(b"e"),
        timed_out: false,
    });
    show_find(&mut search, &mut host, "find.rg-code2-lines",
        b"/tmp/xhj_rattle22_fix/rgtree2", b"c", None, 100);
    *rg_result.borrow_mut() = Ok(fs_search::RgOutcome {
        lines: vec![],
        code: 1,
        stderr: vec![],
        timed_out: false,
    });
    show_find(&mut search, &mut host, "find.rg-code1-empty",
        b"/tmp/xhj_rattle22_fix/rgtree3", b"c", None, 100);
    *rg_result.borrow_mut() = Err(s(b"boom"));
    show_find(&mut search, &mut host, "find.rg-error-walk",
        b"/tmp/xhj_rattle22_fix/rgtree4", b"walk", None, 100);
    rg_present.set(false);
}

fn main() {
    bus_probe();
    routing_probe();
    blob_probe();
    stage_probe();
    fs_probe();
}

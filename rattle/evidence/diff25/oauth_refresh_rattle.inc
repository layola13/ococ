// Differential scenario: oauth_refresh (slice 25).
// Mirror of oauth_refresh_oracle.inc, line for line.
// Assumes main declares pub mod auth_models, credential,
// json and oauth_refresh, and provides p/pi/pb/hex. The
// fake host mirrors the oracle side: a real
// crate::credential store, scripted clock queue, logging
// stale/refresh/on_updated closures, a fake lock-file set
// (acquire on the nonexistent directory returns the same
// Unix_error text the oracle raises), and a silent
// scripted default clock for resolve (the oracle uses
// the real clock; expires values make the expiring
// outcome the same under both).

use std::cell::RefCell;
use std::rc::Rc;

#[derive(Drop)]
struct OauthFakeInner {
    log: Vec<Vec<u8>>,
    store: crate::credential::Store,
    clock_queue: Vec<i64>,
    clock_raise: Option<Vec<u8>>,
    default_counter: i64,
    lock_files: Vec<Vec<u8>>,
    fetch_queue: Vec<Result<crate::oauth_refresh::ExternalToken, Vec<u8>>>,
}

type OauthFake = Rc<RefCell<OauthFakeInner>>;

const OAUTH_MAX_INT: i64 = 4611686018427387903;
const OAUTH_LOCK_DIR: &[u8] = b"/tmp/oauth_refresh_diff_lock";
const OAUTH_NO_DIR: &[u8] = b"/tmp/oauth_refresh_no_such_dir_xyz";

fn oauth_str(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

fn oauth_add(fake: &OauthFake, entry: Vec<u8>) {
    fake.borrow_mut().log.push(entry);
}

fn oauth_flush(fake: &OauthFake, label: &str) {
    let entries: Vec<Vec<u8>> = fake.borrow_mut().log.drain(..).collect();
    for entry in &entries {
        p(&format!("{}.log", label), entry);
    }
}

fn oauth_starts_with(bytes: &[u8], prefix: &[u8]) -> bool {
    bytes.len() >= prefix.len() && &bytes[..prefix.len()] == prefix
}

// Outer Err is the oracle exception: Failure payloads are
// rendered as the oracle try wrapper renders them, full
// Printexc renderings (Unix_error) pass through.
fn oauth_show(fake: &OauthFake, label: &str, result: Result<Vec<u8>, Vec<u8>>) {
    match result {
        Ok(value) => p(label, &value),
        Err(message) => {
            if oauth_starts_with(&message, b"Unix.")
                || oauth_starts_with(&message, b"Fun.")
            {
                p(
                    label,
                    format!("raised {}", oauth_str(&message)).as_bytes(),
                );
            } else {
                p(
                    label,
                    format!("raised Failure {}", oauth_str(&message)).as_bytes(),
                );
            }
        }
    }
    oauth_flush(fake, label);
}

fn oauth_oauth(access: &[u8], refresh: &[u8], expires: i64) -> crate::credential::Value {
    crate::auth_models::CredentialValue::OAuth {
        method_id: b"m1".to_vec(),
        refresh: refresh.to_vec(),
        access: access.to_vec(),
        expires,
        metadata: None,
    }
}

fn oauth_key(key: &[u8]) -> crate::credential::Value {
    crate::auth_models::CredentialValue::Key {
        key: key.to_vec(),
        metadata: None,
    }
}

fn oauth_external() -> crate::credential::Value {
    crate::auth_models::CredentialValue::External {
        method_id: b"ext1".to_vec(),
        metadata: None,
    }
}

fn oauth_vstr(value: &crate::credential::Value) -> Vec<u8> {
    crate::credential::value_to_string(value)
}

fn oauth_outcome_str(outcome: &crate::oauth_refresh::Outcome) -> Vec<u8> {
    use crate::oauth_refresh::Outcome;
    match outcome {
        Outcome::Refreshed(v) => {
            format!("refreshed {}", oauth_str(&oauth_vstr(v))).into_bytes()
        }
        Outcome::AlreadyRefreshed(v) => {
            format!("already {}", oauth_str(&oauth_vstr(v))).into_bytes()
        }
        Outcome::DiscardedChanged(v) => {
            format!("discarded {}", oauth_str(&oauth_vstr(v))).into_bytes()
        }
        Outcome::Gone => b"gone".to_vec(),
    }
}

fn oauth_refresh_result_str(
    result: &Result<crate::oauth_refresh::Outcome, crate::oauth_refresh::AuthError>,
) -> Vec<u8> {
    match result {
        Ok(outcome) => {
            format!("ok {}", oauth_str(&oauth_outcome_str(outcome))).into_bytes()
        }
        Err(error) => format!(
            "auth-error {}",
            oauth_str(&crate::oauth_refresh::error_message(error))
        )
        .into_bytes(),
    }
}

fn oauth_resolve_result_str(
    result: &Result<Option<crate::credential::Value>, crate::oauth_refresh::AuthError>,
) -> Vec<u8> {
    match result {
        Ok(None) => b"ok none".to_vec(),
        Ok(Some(value)) => {
            format!("ok some {}", oauth_str(&oauth_vstr(value))).into_bytes()
        }
        Err(error) => format!(
            "auth-error {}",
            oauth_str(&crate::oauth_refresh::error_message(error))
        )
        .into_bytes(),
    }
}

fn oauth_fake_with(
    rows: Vec<(&[u8], &[u8], crate::credential::Value)>,
) -> OauthFake {
    let fake: OauthFake = Rc::new(RefCell::new(OauthFakeInner {
        log: Vec::new(),
        store: crate::credential::create_store(),
        clock_queue: Vec::new(),
        clock_raise: None,
        default_counter: 0,
        lock_files: Vec::new(),
        fetch_queue: Vec::new(),
    }));
    {
        let mut inner = fake.borrow_mut();
        let mut ascending = || b"asc".to_vec();
        for (id, integration_id, value) in rows {
            let _ = crate::credential::create(
                &mut inner.store,
                Some(id.to_vec()),
                None,
                None,
                integration_id,
                value,
                &mut ascending,
            );
        }
    }
    fake
}

fn oauth_dump(label: &str, fake: &OauthFake, id: &[u8]) {
    match crate::credential::get(&fake.borrow().store, id) {
        None => p(&format!("{}.store", label), b"none"),
        Some(entry) => p(
            &format!("{}.store", label),
            &crate::credential::entry_to_string(&entry),
        ),
    }
}

fn oauth_host(fake: &OauthFake) -> crate::oauth_refresh::Host {
    let f_get = fake.clone();
    let f_update = fake.clone();
    let f_acquire = fake.clone();
    let f_clock = fake.clone();
    crate::oauth_refresh::Host {
        store_get: Rc::new(move |id: &[u8]| {
            Ok(crate::credential::get(&f_get.borrow().store, id))
        }),
        store_update: Rc::new(move |id: &[u8], value: &crate::credential::Value| {
            Ok(crate::credential::update(
                &mut f_update.borrow_mut().store,
                id,
                None,
                Some(value.clone()),
            ))
        }),
        lock_acquire: Rc::new(move |dir: &[u8], id: &[u8]| {
            if dir == OAUTH_NO_DIR {
                Err(format!(
                    "Unix.Unix_error(Unix.ENOENT, \"open\", \"{}/{}\")",
                    oauth_str(dir),
                    oauth_str(&crate::oauth_refresh::lock_filename(id))
                )
                .into_bytes())
            } else {
                let name = crate::oauth_refresh::lock_filename(id);
                let mut inner = f_acquire.borrow_mut();
                if !inner.lock_files.contains(&name) {
                    inner.lock_files.push(name);
                }
                Ok(1)
            }
        }),
        lock_release: Rc::new(|_token: i64| Ok(())),
        default_now_ms: Rc::new(move || {
            let mut inner = f_clock.borrow_mut();
            inner.default_counter += 10;
            Ok(1_700_000_000_000 + inner.default_counter)
        }),
    }
}

fn oauth_clock_fn(fake: &OauthFake) -> crate::oauth_refresh::ClockFn {
    let fake = fake.clone();
    Rc::new(move || {
        let (raise, next) = {
            let mut inner = fake.borrow_mut();
            let raise = inner.clock_raise.clone();
            let next = if inner.clock_queue.is_empty() {
                None
            } else {
                Some(inner.clock_queue.remove(0))
            };
            (raise, next)
        };
        if let Some(message) = raise {
            return Err(message);
        }
        match next {
            None => Err(b"clock-empty".to_vec()),
            Some(value) => {
                oauth_add(&fake, format!("now->{}", value).into_bytes());
                Ok(value)
            }
        }
    })
}

fn oauth_value_short(value: &crate::credential::Value) -> Vec<u8> {
    use crate::auth_models::CredentialValue;
    match value {
        CredentialValue::OAuth {
            access,
            refresh,
            expires,
            ..
        } => format!(
            "oauth access={} refresh={} expires={}",
            oauth_str(access),
            oauth_str(refresh),
            expires
        )
        .into_bytes(),
        CredentialValue::Key { key, .. } => {
            format!("key {}", oauth_str(key)).into_bytes()
        }
        CredentialValue::External { method_id, .. } => {
            format!("external {}", oauth_str(method_id)).into_bytes()
        }
    }
}

fn oauth_stale_const(fake: &OauthFake, result: bool) -> crate::oauth_refresh::StaleFn {
    let fake = fake.clone();
    Rc::new(move |value: &crate::credential::Value, now: i64| {
        oauth_add(
            &fake,
            format!(
                "stale now={} value={} -> {}",
                now,
                oauth_str(&oauth_value_short(value)),
                result
            )
            .into_bytes(),
        );
        Ok(result)
    })
}

fn oauth_refresh_const(
    fake: &OauthFake,
    result: Result<crate::credential::Value, Vec<u8>>,
) -> crate::oauth_refresh::RefreshFn {
    let fake = fake.clone();
    Rc::new(move |value: &crate::credential::Value| {
        oauth_add(
            &fake,
            format!("refresh value={}", oauth_str(&oauth_value_short(value)))
                .into_bytes(),
        );
        Ok(result.clone())
    })
}

fn oauth_impl_const(
    fake: &OauthFake,
    result: Result<crate::credential::Value, Vec<u8>>,
) -> crate::oauth_refresh::RefreshFn {
    let fake = fake.clone();
    Rc::new(move |value: &crate::credential::Value| {
        oauth_add(
            &fake,
            format!(
                "refresh_impl value={}",
                oauth_str(&oauth_value_short(value))
            )
            .into_bytes(),
        );
        Ok(result.clone())
    })
}

fn oauth_on_updated_fn(fake: &OauthFake) -> crate::oauth_refresh::OnUpdatedFn {
    let fake = fake.clone();
    Rc::new(move |integration_id: &[u8], credential_id: &[u8]| {
        oauth_add(
            &fake,
            format!(
                "on_updated integration={} credential={}",
                oauth_str(integration_id),
                oauth_str(credential_id)
            )
            .into_bytes(),
        );
        Ok(())
    })
}

fn oauth_run_refresh(
    label: &str,
    fake: &OauthFake,
    pending: &crate::oauth_refresh::Pending,
    lock_dir: Option<&[u8]>,
    timeout_ms: i64,
    clock_queue: Vec<i64>,
    stale: crate::oauth_refresh::StaleFn,
    refresh_fn: crate::oauth_refresh::RefreshFn,
    on_updated: crate::oauth_refresh::OnUpdatedFn,
    id: &[u8],
) {
    fake.borrow_mut().clock_queue = clock_queue;
    let host = oauth_host(fake);
    let clock = oauth_clock_fn(fake);
    let result = crate::oauth_refresh::refresh(
        pending,
        &host,
        lock_dir,
        timeout_ms,
        &clock,
        &on_updated,
        id,
        &stale,
        &refresh_fn,
    );
    oauth_show(
        fake,
        label,
        match result {
            Ok(inner) => Ok(oauth_refresh_result_str(&inner)),
            Err(message) => Err(message),
        },
    );
    oauth_dump(label, fake, id);
}

fn oauth_refresh_run() {
    let pending = crate::oauth_refresh::create_pending();
    pi(
        "oauth.const.margin",
        crate::oauth_refresh::DEFAULT_MARGIN_MS,
    );
    pi(
        "oauth.const.timeout",
        crate::oauth_refresh::REFRESH_TIMEOUT_MS,
    );
    p(
        "oauth.error.message",
        &crate::oauth_refresh::error_message(
            &crate::oauth_refresh::AuthError::AuthorizationError(b"boom".to_vec()),
        ),
    );
    let base = oauth_oauth(b"a1", b"r1", 1000);
    let newv = oauth_oauth(b"a2", b"r2", 2000);
    let exp_cases: Vec<(&str, crate::credential::Value, i64, Option<i64>)> = vec![
        ("exp0", oauth_oauth(b"a", b"r", 0), OAUTH_MAX_INT, None),
        ("at-margin", oauth_oauth(b"a", b"r", 1_300_000), 1_000_000, None),
        ("past-margin", oauth_oauth(b"a", b"r", 1_300_001), 1_000_000, None),
        ("negative", oauth_oauth(b"a", b"r", -5), 0, None),
        ("margin0", oauth_oauth(b"a", b"r", 101), 100, Some(0)),
        ("wrap", oauth_oauth(b"a", b"r", 100), OAUTH_MAX_INT - 10, Some(100)),
        ("key", oauth_key(b"k"), OAUTH_MAX_INT, None),
        ("external", oauth_external(), OAUTH_MAX_INT, None),
    ];
    for (label, value, now, margin) in &exp_cases {
        pb(
            &format!("oauth.expiring.{}", label),
            crate::oauth_refresh::expiring(value, *now, *margin),
        );
    }
    let filename_cases: Vec<(&str, &[u8])> = vec![
        ("plain", b"cred_ABC-123_x.y"),
        ("empty", b""),
        ("slash", b"a/b\\c d:e"),
        ("unicode", b"caf\xc3\xa9\xff"),
    ];
    for (label, id) in &filename_cases {
        p(
            &format!("oauth.lock_filename.{}", label),
            &crate::oauth_refresh::lock_filename(id),
        );
    }
    // with_file_lock direct
    let fake = oauth_fake_with(vec![]);
    let host = oauth_host(&fake);
    oauth_show(
        &fake,
        "oauth.lock.none",
        crate::oauth_refresh::with_file_lock(
            &host.lock_acquire,
            &host.lock_release,
            None,
            b"id1",
            &|| Ok(b"ran".to_vec()),
        ),
    );
    oauth_show(
        &fake,
        "oauth.lock.none-raise",
        crate::oauth_refresh::with_file_lock(
            &host.lock_acquire,
            &host.lock_release,
            None,
            b"id1",
            &|| Err(b"inside".to_vec()),
        ),
    );
    {
        let f_body = fake.clone();
        let result = crate::oauth_refresh::with_file_lock(
            &host.lock_acquire,
            &host.lock_release,
            Some(OAUTH_LOCK_DIR),
            b"a/b",
            &move || {
                let exists = f_body
                    .borrow()
                    .lock_files
                    .contains(&crate::oauth_refresh::lock_filename(b"a/b"));
                oauth_add(&f_body, format!("inside exists={}", exists).into_bytes());
                Ok(b"ran".to_vec())
            },
        );
        let exists = fake
            .borrow()
            .lock_files
            .contains(&crate::oauth_refresh::lock_filename(b"a/b"));
        oauth_add(&fake, format!("after exists={}", exists).into_bytes());
        oauth_show(&fake, "oauth.lock.some", result);
    }
    {
        let first: Result<Vec<u8>, Vec<u8>> =
            crate::oauth_refresh::with_file_lock(
            &host.lock_acquire,
            &host.lock_release,
            Some(OAUTH_LOCK_DIR),
            b"a/b",
            &|| Err(b"inside-some".to_vec()),
        );
        if let Err(message) = first {
            oauth_add(
                &fake,
                format!("caught {}", oauth_str(&message)).into_bytes(),
            );
        }
        oauth_show(
            &fake,
            "oauth.lock.some-raise-retry",
            crate::oauth_refresh::with_file_lock(
                &host.lock_acquire,
                &host.lock_release,
                Some(OAUTH_LOCK_DIR),
                b"a/b",
                &|| Ok(b"retry-ran".to_vec()),
            ),
        );
    }
    {
        let f_body = fake.clone();
        let host_inner = oauth_host(&fake);
        let result = crate::oauth_refresh::with_file_lock(
            &host.lock_acquire,
            &host.lock_release,
            Some(OAUTH_LOCK_DIR),
            b"a/b",
            &move || {
                let inner = crate::oauth_refresh::with_file_lock(
                    &host_inner.lock_acquire,
                    &host_inner.lock_release,
                    Some(OAUTH_LOCK_DIR),
                    b"a_b",
                    &|| Ok(b"inner".to_vec()),
                )?;
                oauth_add(
                    &f_body,
                    format!("inner={}", oauth_str(&inner)).into_bytes(),
                );
                Ok(b"outer".to_vec())
            },
        );
        oauth_show(&fake, "oauth.lock.nested-same-file", result);
    }
    oauth_show(
        &fake,
        "oauth.lock.nonexistent",
        crate::oauth_refresh::with_file_lock(
            &host.lock_acquire,
            &host.lock_release,
            Some(OAUTH_NO_DIR),
            b"id1",
            &|| Ok(b"ran".to_vec()),
        ),
    );
    // refresh basic
    let default_timeout = crate::oauth_refresh::REFRESH_TIMEOUT_MS;
    let fake = oauth_fake_with(vec![]);
    oauth_run_refresh(
        "oauth.refresh.missing",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"nope",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", oauth_key(b"k1"))]);
    oauth_run_refresh(
        "oauth.refresh.key",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", oauth_external())]);
    oauth_run_refresh(
        "oauth.refresh.external",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.not-stale",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![500],
        oauth_stale_const(&fake, false),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.ok",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![500, 600, 700],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.error",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![500, 600, 999_999],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Err(b"provider said no".to_vec())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.timeout-eq",
        &fake,
        &pending,
        None,
        1000,
        vec![0, 100, 1100],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.timeout-over",
        &fake,
        &pending,
        None,
        1500,
        vec![0, 100, 1601],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.timeout-999",
        &fake,
        &pending,
        None,
        999,
        vec![0, 0, 1000],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.timeout-neg",
        &fake,
        &pending,
        None,
        -1500,
        vec![0, 100, 90],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    // meanwhile changes
    let meanwhile = |label: &str,
                     mutate: Rc<dyn Fn(OauthFake) + Drop + 'static>,
                     result: Result<crate::credential::Value, Vec<u8>>| {
        let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
        let f_refresh = fake.clone();
        let refresh_fn: crate::oauth_refresh::RefreshFn =
            Rc::new(move |value: &crate::credential::Value| {
                oauth_add(
                    &f_refresh,
                    format!("refresh value={}", oauth_str(&oauth_value_short(value)))
                        .into_bytes(),
                );
                mutate(f_refresh.clone());
                Ok(result.clone())
            });
        oauth_run_refresh(
            label,
            &fake,
            &pending,
            None,
            default_timeout,
            vec![0, 0, 10],
            oauth_stale_const(&fake, true),
            refresh_fn,
            oauth_on_updated_fn(&fake),
            b"c1",
        );
    };
    meanwhile(
        "oauth.refresh.meanwhile-removed",
        Rc::new(|fake: OauthFake| {
            let _ = crate::credential::remove(&mut fake.borrow_mut().store, b"c1");
        }),
        Ok(newv.clone()),
    );
    meanwhile(
        "oauth.refresh.meanwhile-key",
        Rc::new(|fake: OauthFake| {
            let _ = crate::credential::update(
                &mut fake.borrow_mut().store,
                b"c1",
                None,
                Some(oauth_key(b"k9")),
            );
        }),
        Ok(newv.clone()),
    );
    meanwhile(
        "oauth.refresh.meanwhile-access",
        Rc::new(|fake: OauthFake| {
            let _ = crate::credential::update(
                &mut fake.borrow_mut().store,
                b"c1",
                None,
                Some(oauth_oauth(b"aX", b"r1", 1000)),
            );
        }),
        Ok(newv.clone()),
    );
    meanwhile(
        "oauth.refresh.meanwhile-refresh",
        Rc::new(|fake: OauthFake| {
            let _ = crate::credential::update(
                &mut fake.borrow_mut().store,
                b"c1",
                None,
                Some(oauth_oauth(b"a1", b"rX", 1000)),
            );
        }),
        Ok(newv.clone()),
    );
    meanwhile(
        "oauth.refresh.meanwhile-expires-only",
        Rc::new(|fake: OauthFake| {
            let _ = crate::credential::update(
                &mut fake.borrow_mut().store,
                b"c1",
                None,
                Some(oauth_oauth(b"a1", b"r1", 9999)),
            );
        }),
        Ok(newv.clone()),
    );
    meanwhile(
        "oauth.refresh.meanwhile-integration-empty",
        Rc::new(|fake: OauthFake| {
            let mut inner = fake.borrow_mut();
            for row in inner.store.rows.iter_mut() {
                row.entry.integration_id = b"intX".to_vec();
                row.entry.label = b"labX".to_vec();
            }
        }),
        Ok(oauth_oauth(b"", b"", 0)),
    );
    // empty-token matrix
    let empty_case = |label: &str,
                      current: crate::credential::Value,
                      result: crate::credential::Value| {
        let fake = oauth_fake_with(vec![(b"c1", b"int1", current)]);
        oauth_run_refresh(
            label,
            &fake,
            &pending,
            None,
            default_timeout,
            vec![0, 0, 10],
            oauth_stale_const(&fake, true),
            oauth_refresh_const(&fake, Ok(result)),
            oauth_on_updated_fn(&fake),
            b"c1",
        );
    };
    empty_case(
        "oauth.refresh.empty.was-nonempty",
        base.clone(),
        oauth_oauth(b"", b"", 0),
    );
    empty_case(
        "oauth.refresh.empty.was-empty",
        oauth_oauth(b"", b"", 1000),
        oauth_oauth(b"", b"", 0),
    );
    empty_case(
        "oauth.refresh.empty.was-access-only",
        oauth_oauth(b"a1", b"", 1000),
        oauth_oauth(b"", b"", 0),
    );
    empty_case(
        "oauth.refresh.empty.new-refresh",
        base.clone(),
        oauth_oauth(b"", b"r2", 0),
    );
    empty_case("oauth.refresh.new-key", base.clone(), oauth_key(b"k2"));
    // exceptions propagate, pending cleared
    let exc_retry = |label: &str, fake: &OauthFake| {
        oauth_run_refresh(
            &format!("{}.retry", label),
            fake,
            &pending,
            None,
            default_timeout,
            vec![0],
            oauth_stale_const(fake, false),
            oauth_refresh_const(fake, Ok(newv.clone())),
            oauth_on_updated_fn(fake),
            b"c1",
        );
    };
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    let stale_raise: crate::oauth_refresh::StaleFn =
        Rc::new(|_value: &crate::credential::Value, _now: i64| {
            Err(b"stale-boom".to_vec())
        });
    oauth_run_refresh(
        "oauth.refresh.exc.stale",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![0],
        stale_raise,
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    exc_retry("oauth.refresh.exc.stale", &fake);
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    let refresh_raise: crate::oauth_refresh::RefreshFn =
        Rc::new(|_value: &crate::credential::Value| Err(b"refresh-boom".to_vec()));
    oauth_run_refresh(
        "oauth.refresh.exc.refresh",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![0, 0],
        oauth_stale_const(&fake, true),
        refresh_raise,
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    exc_retry("oauth.refresh.exc.refresh", &fake);
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    fake.borrow_mut().clock_raise = Some(b"clock-boom".to_vec());
    oauth_run_refresh(
        "oauth.refresh.exc.clock",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    fake.borrow_mut().clock_raise = None;
    exc_retry("oauth.refresh.exc.clock", &fake);
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    let on_updated_raise: crate::oauth_refresh::OnUpdatedFn =
        Rc::new(|_integration_id: &[u8], _credential_id: &[u8]| {
            Err(b"updated-boom".to_vec())
        });
    oauth_run_refresh(
        "oauth.refresh.exc.on-updated",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![0, 0, 10],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(oauth_oauth(b"", b"", 0))),
        on_updated_raise,
        b"c1",
    );
    exc_retry("oauth.refresh.exc.on-updated", &fake);
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.lock-error",
        &fake,
        &pending,
        Some(OAUTH_NO_DIR),
        default_timeout,
        vec![],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    oauth_run_refresh(
        "oauth.refresh.lock-error.retry",
        &fake,
        &pending,
        None,
        default_timeout,
        vec![0],
        oauth_stale_const(&fake, false),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    oauth_run_refresh(
        "oauth.refresh.lock-ok",
        &fake,
        &pending,
        Some(OAUTH_LOCK_DIR),
        default_timeout,
        vec![0, 0, 10],
        oauth_stale_const(&fake, true),
        oauth_refresh_const(&fake, Ok(newv.clone())),
        oauth_on_updated_fn(&fake),
        b"c1",
    );
    pb(
        "oauth.refresh.lock-ok.file-exists",
        fake.borrow()
            .lock_files
            .contains(&crate::oauth_refresh::lock_filename(b"c1")),
    );
    // pending reentrancy
    let fake = oauth_fake_with(vec![
        (b"c1", b"int1", base.clone()),
        (b"c2", b"int1", base.clone()),
    ]);
    {
        let f_refresh = fake.clone();
        let p_inner = pending.clone();
        let newv_inner = newv.clone();
        let refresh_fn: crate::oauth_refresh::RefreshFn =
            Rc::new(move |value: &crate::credential::Value| {
                oauth_add(
                    &f_refresh,
                    format!("refresh value={}", oauth_str(&oauth_value_short(value)))
                        .into_bytes(),
                );
                let host = oauth_host(&f_refresh);
                let clock = oauth_clock_fn(&f_refresh);
                let inner = crate::oauth_refresh::refresh(
                    &p_inner,
                    &host,
                    None,
                    default_timeout,
                    &clock,
                    &oauth_on_updated_fn(&f_refresh),
                    b"c1",
                    &oauth_stale_const(&f_refresh, true),
                    &oauth_refresh_const(&f_refresh, Ok(newv_inner.clone())),
                );
                let inner_str = match inner {
                    Ok(inner) => oauth_refresh_result_str(&inner),
                    Err(message) => message,
                };
                oauth_add(
                    &f_refresh,
                    format!("inner={}", oauth_str(&inner_str)).into_bytes(),
                );
                Ok(Ok(newv_inner.clone()))
            });
        oauth_run_refresh(
            "oauth.refresh.reenter-same",
            &fake,
            &pending,
            None,
            default_timeout,
            vec![0, 0, 10],
            oauth_stale_const(&fake, true),
            refresh_fn,
            oauth_on_updated_fn(&fake),
            b"c1",
        );
    }
    oauth_dump("oauth.refresh.reenter-same.c2", &fake, b"c2");
    let fake = oauth_fake_with(vec![
        (b"c1", b"int1", base.clone()),
        (b"c2", b"int1", base.clone()),
    ]);
    {
        let f_refresh = fake.clone();
        let p_inner = pending.clone();
        let newv_inner = newv.clone();
        let refresh_fn: crate::oauth_refresh::RefreshFn =
            Rc::new(move |value: &crate::credential::Value| {
                oauth_add(
                    &f_refresh,
                    format!("refresh value={}", oauth_str(&oauth_value_short(value)))
                        .into_bytes(),
                );
                let host = oauth_host(&f_refresh);
                let clock = oauth_clock_fn(&f_refresh);
                let inner = crate::oauth_refresh::refresh(
                    &p_inner,
                    &host,
                    None,
                    default_timeout,
                    &clock,
                    &oauth_on_updated_fn(&f_refresh),
                    b"c2",
                    &oauth_stale_const(&f_refresh, true),
                    &oauth_refresh_const(
                        &f_refresh,
                        Ok(oauth_oauth(b"aC2", b"rC2", 3000)),
                    ),
                );
                let inner_str = match inner {
                    Ok(inner) => oauth_refresh_result_str(&inner),
                    Err(message) => message,
                };
                oauth_add(
                    &f_refresh,
                    format!("inner={}", oauth_str(&inner_str)).into_bytes(),
                );
                Ok(Ok(newv_inner.clone()))
            });
        oauth_run_refresh(
            "oauth.refresh.reenter-other",
            &fake,
            &pending,
            None,
            default_timeout,
            vec![0, 0, 0, 0, 10, 10],
            oauth_stale_const(&fake, true),
            refresh_fn,
            oauth_on_updated_fn(&fake),
            b"c1",
        );
    }
    oauth_dump("oauth.refresh.reenter-other.c2", &fake, b"c2");
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    {
        let f_stale = fake.clone();
        let p_inner = pending.clone();
        let newv_inner = newv.clone();
        let stale_fn: crate::oauth_refresh::StaleFn = Rc::new(
            move |value: &crate::credential::Value, now: i64| {
                oauth_add(
                    &f_stale,
                    format!(
                        "stale now={} value={}",
                        now,
                        oauth_str(&oauth_value_short(value))
                    )
                    .into_bytes(),
                );
                let host = oauth_host(&f_stale);
                let clock = oauth_clock_fn(&f_stale);
                let inner = crate::oauth_refresh::refresh(
                    &p_inner,
                    &host,
                    None,
                    default_timeout,
                    &clock,
                    &oauth_on_updated_fn(&f_stale),
                    b"c1",
                    &oauth_stale_const(&f_stale, true),
                    &oauth_refresh_const(&f_stale, Ok(newv_inner.clone())),
                );
                let inner_str = match inner {
                    Ok(inner) => oauth_refresh_result_str(&inner),
                    Err(message) => message,
                };
                oauth_add(
                    &f_stale,
                    format!("inner={}", oauth_str(&inner_str)).into_bytes(),
                );
                Ok(true)
            },
        );
        oauth_run_refresh(
            "oauth.refresh.reenter-in-stale",
            &fake,
            &pending,
            None,
            default_timeout,
            vec![0, 0, 10],
            stale_fn,
            oauth_refresh_const(&fake, Ok(newv.clone())),
            oauth_on_updated_fn(&fake),
            b"c1",
        );
    }
    let ov = |label: &str, outcome: crate::oauth_refresh::Outcome| {
        p(
            &format!("oauth.outcome_value.{}", label),
            &match crate::oauth_refresh::outcome_value(&outcome) {
                None => b"none".to_vec(),
                Some(value) => {
                    format!("some {}", oauth_str(&oauth_vstr(&value))).into_bytes()
                }
            },
        );
    };
    ov(
        "refreshed",
        crate::oauth_refresh::Outcome::Refreshed(newv.clone()),
    );
    ov(
        "discarded",
        crate::oauth_refresh::Outcome::DiscardedChanged(newv.clone()),
    );
    ov("gone", crate::oauth_refresh::Outcome::Gone);
    // parse / invalid_grant / form / request
    let tok_str = |result: &Result<
        crate::oauth_refresh::TokenResponse,
        Vec<u8>,
    >|
     -> Vec<u8> {
        match result {
            Ok(t) => format!(
                "ok access={} refresh={} expires={} scope={}",
                oauth_str(&t.access_token),
                oauth_str(&t.refresh_token),
                match t.expires_in {
                    None => "-".to_string(),
                    Some(n) => n.to_string(),
                },
                match &t.scope {
                    None => "-".to_string(),
                    Some(s) => oauth_str(s),
                }
            )
            .into_bytes(),
            Err(m) => format!("error {}", oauth_str(m)).into_bytes(),
        }
    };
    let parse_cases: Vec<(&str, &[u8])> = vec![
        ("full", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":3600,\"scope\":\"read write\"}"),
        ("minimal", b"{\"access_token\":\"A\",\"refresh_token\":\"R\"}"),
        ("missing", b"{\"refresh_token\":\"R\"}"),
        ("non-string", b"{\"access_token\":1,\"refresh_token\":\"R\"}"),
        ("not-json", b"hello"),
        ("array", b"[{\"access_token\":\"A\"}]"),
        ("dup-last", b"{\"access_token\":\"A1\",\"access_token\":\"A2\",\"refresh_token\":\"R\"}"),
        ("jsonc", b"{/*c*/\"access_token\":\"A\",\"refresh_token\":\"R\",}"),
        ("expires-float", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":3600.0}"),
        ("expires-frac", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":3600.5}"),
        ("expires-string", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":\"3600\"}"),
        ("expires-neg", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":-5}"),
        ("expires-huge", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":9007199254740992}"),
        ("scope-number", b"{\"access_token\":\"A\",\"refresh_token\":\"R\",\"scope\":3}"),
    ];
    for (label, body) in &parse_cases {
        p(
            &format!("oauth.parse.{}", label),
            &tok_str(&crate::oauth_refresh::parse_token_response(body)),
        );
    }
    let grant_cases: Vec<(&str, &[u8])> = vec![
        ("exact", b"{\"error\":\"invalid_grant\"}"),
        ("other", b"{\"error\":\"invalid_client\"}"),
        ("not-json", b"invalid_grant"),
        ("dup-last", b"{\"error\":\"x\",\"error\":\"invalid_grant\"}"),
        ("trailing", b"{\"error\":\"invalid_grant\"} x"),
    ];
    for (label, body) in &grant_cases {
        pb(
            &format!("oauth.invalid_grant.{}", label),
            crate::oauth_refresh::is_invalid_grant(body),
        );
    }
    let form_cases: Vec<(&str, Vec<(Vec<u8>, Vec<u8>)>)> = vec![
        ("empty", vec![]),
        (
            "simple",
            vec![(b"a".to_vec(), b"1".to_vec()), (b"b".to_vec(), b"2".to_vec())],
        ),
        (
            "unreserved",
            vec![(b"AZaz09-_.~".to_vec(), b"AZaz09-_.~".to_vec())],
        ),
        ("space-plus", vec![(b"a b".to_vec(), b"c+d".to_vec())]),
        ("reserved", vec![(b"&=/?#".to_vec(), b"%@!:;,".to_vec())]),
        ("utf8", vec![(b"caf\xc3\xa9".to_vec(), b"\xff\x80".to_vec())]),
    ];
    for (label, pairs) in &form_cases {
        p(
            &format!("oauth.form.{}", label),
            &crate::oauth_refresh::form_encode(pairs),
        );
    }
    let req_str = |result: &Result<crate::oauth_refresh::TokenRequest, Vec<u8>>| -> Vec<u8> {
        match result {
            Ok(r) => format!(
                "ok url={} ct={} body={}",
                oauth_str(&r.url),
                oauth_str(&r.content_type),
                oauth_str(&r.body)
            )
            .into_bytes(),
            Err(m) => format!("error {}", oauth_str(m)).into_bytes(),
        }
    };
    p(
        "oauth.request.oauth",
        &req_str(&crate::oauth_refresh::refresh_request(
            b"https://example.test/token",
            b"cid 1",
            None,
            &base,
        )),
    );
    p(
        "oauth.request.resource-empty",
        &req_str(&crate::oauth_refresh::refresh_request(
            b"u",
            b"cid",
            Some(b""),
            &base,
        )),
    );
    p(
        "oauth.request.key",
        &req_str(&crate::oauth_refresh::refresh_request(
            b"u",
            b"cid",
            None,
            &oauth_key(b"k"),
        )),
    );
    // apply
    let tokens = |expires_in: Option<i64>,
                  scope: Option<&[u8]>|
     -> crate::oauth_refresh::TokenResponse {
        crate::oauth_refresh::TokenResponse {
            access_token: b"A2".to_vec(),
            refresh_token: b"R2".to_vec(),
            expires_in,
            scope: scope.map(|s| s.to_vec()),
        }
    };
    let apply_case = |label: &str,
                      now_ms: i64,
                      current: &crate::credential::Value,
                      toks: crate::oauth_refresh::TokenResponse| {
        p(
            &format!("oauth.apply.{}", label),
            &oauth_vstr(&crate::oauth_refresh::apply_token_response(
                now_ms, current, &toks,
            )),
        );
    };
    apply_case("default", 1_000_000, &base, tokens(None, None));
    apply_case("expires-neg", 1_000_000, &base, tokens(Some(-5), None));
    apply_case(
        "expires-wrap",
        OAUTH_MAX_INT - 10,
        &base,
        tokens(Some(3600), None),
    );
    let meta_current = crate::auth_models::CredentialValue::OAuth {
        method_id: b"m1".to_vec(),
        refresh: b"r1".to_vec(),
        access: b"a1".to_vec(),
        expires: 1000,
        metadata: Some(vec![
            (b"keep".to_vec(), crate::json::Json::String(b"v".to_vec())),
            (
                b"scopes".to_vec(),
                crate::json::Json::Array(vec![crate::json::Json::String(
                    b"old".to_vec(),
                )]),
            ),
            (
                b"scopes".to_vec(),
                crate::json::Json::String(b"dup".to_vec()),
            ),
        ]),
    };
    apply_case(
        "scope-replaces",
        0,
        &meta_current,
        tokens(None, Some(b"read  write ")),
    );
    apply_case("scope-empty", 0, &meta_current, tokens(None, Some(b"")));
    apply_case(
        "scope-tab",
        0,
        &meta_current,
        tokens(None, Some(b"a\tb c")),
    );
    apply_case("scope-no-meta", 0, &base, tokens(None, Some(b"read")));
    apply_case(
        "key-unchanged",
        0,
        &oauth_key(b"k1"),
        tokens(Some(60), Some(b"read")),
    );
    // endpoint
    let fake = oauth_fake_with(vec![]);
    let send_const = |result: Result<(i64, Vec<u8>), Vec<u8>>| -> crate::oauth_refresh::SendFn {
        let f_send = fake.clone();
        Rc::new(move |req: &crate::oauth_refresh::TokenRequest| {
            oauth_add(
                &f_send,
                format!(
                    "send url={} ct={} body={}",
                    oauth_str(&req.url),
                    oauth_str(&req.content_type),
                    oauth_str(&req.body)
                )
                .into_bytes(),
            );
            Ok(result.clone())
        })
    };
    let endpoint_case = |label: &str,
                         rejected_message: Option<&[u8]>,
                         send: crate::oauth_refresh::SendFn,
                         now_ms: i64,
                         current: &crate::credential::Value| {
        let result = crate::oauth_refresh::refresh_via_endpoint(
            b"https://example.test/token",
            b"cid",
            None,
            rejected_message,
            &send,
            now_ms,
            current,
        );
        oauth_show(
            &fake,
            &format!("oauth.endpoint.{}", label),
            match result {
                Ok(Ok(value)) => {
                    Ok(format!("ok {}", oauth_str(&oauth_vstr(&value))).into_bytes())
                }
                Ok(Err(message)) => {
                    Ok(format!("error {}", oauth_str(&message)).into_bytes())
                }
                Err(message) => Err(message),
            },
        );
    };
    endpoint_case(
        "ok-200",
        None,
        send_const(Ok((
            200,
            b"{\"access_token\":\"A2\",\"refresh_token\":\"R2\",\"expires_in\":60,\"scope\":\"read\"}"
                .to_vec(),
        ))),
        1_000_000,
        &base,
    );
    endpoint_case(
        "status-199",
        None,
        send_const(Ok((
            199,
            b"{\"access_token\":\"A2\",\"refresh_token\":\"R2\"}".to_vec(),
        ))),
        0,
        &base,
    );
    endpoint_case(
        "invalid-grant-rejected",
        Some(b"please reconnect"),
        send_const(Ok((400, b"{\"error\":\"invalid_grant\"}".to_vec()))),
        0,
        &base,
    );
    endpoint_case(
        "invalid-grant-default",
        None,
        send_const(Ok((400, b"{\"error\":\"invalid_grant\"}".to_vec()))),
        0,
        &base,
    );
    endpoint_case(
        "rejected-ignored-2xx",
        Some(b"please reconnect"),
        send_const(Ok((200, b"{\"error\":\"invalid_grant\"}".to_vec()))),
        0,
        &base,
    );
    endpoint_case(
        "ok-invalid-json",
        None,
        send_const(Ok((200, b"nope".to_vec()))),
        0,
        &base,
    );
    endpoint_case(
        "send-error",
        None,
        send_const(Err(b"network down".to_vec())),
        0,
        &base,
    );
    let send_raise: crate::oauth_refresh::SendFn =
        Rc::new(|_req: &crate::oauth_refresh::TokenRequest| {
            Err(b"send-boom".to_vec())
        });
    endpoint_case("send-raise", None, send_raise, 0, &base);
    endpoint_case(
        "non-oauth-no-send",
        None,
        send_const(Ok((200, b"{}".to_vec()))),
        0,
        &oauth_key(b"k"),
    );
    // external cache
    let fake = oauth_fake_with(vec![]);
    let provider = {
        let f_fetch = fake.clone();
        let fetch: crate::oauth_refresh::FetchFn =
            Rc::new(move |metadata: Option<&crate::credential::Metadata>| {
                let metadata_str = match metadata {
                    None => "none".to_string(),
                    Some(fields) => oauth_str(&crate::json::to_string(
                        &crate::json::Json::Object(fields.clone()),
                    )),
                };
                oauth_add(
                    &f_fetch,
                    format!("fetch metadata={}", metadata_str).into_bytes(),
                );
                let next = {
                    let mut inner = f_fetch.borrow_mut();
                    if inner.fetch_queue.is_empty() {
                        None
                    } else {
                        Some(inner.fetch_queue.remove(0))
                    }
                };
                match next {
                    None => Err(b"fetch-empty".to_vec()),
                    Some(result) => Ok(result),
                }
            });
        crate::oauth_refresh::external_provider(b"azure", fetch)
    };
    p("oauth.external.method_id", &provider.method_id);
    let ext_case = |label: &str,
                    scope: Option<&[u8]>,
                    now_ms: i64,
                    metadata: Option<crate::credential::Metadata>| {
        let result = crate::oauth_refresh::external_token(
            &provider,
            scope,
            now_ms,
            metadata.as_ref(),
        );
        oauth_show(
            &fake,
            &format!("oauth.external.{}", label),
            match result {
                Ok(Ok(t)) => Ok(
                    format!("ok access={} expires={}", oauth_str(&t.access), t.expires)
                        .into_bytes(),
                ),
                Ok(Err(error)) => Ok(format!(
                    "auth-error {}",
                    oauth_str(&crate::oauth_refresh::error_message(&error))
                )
                .into_bytes()),
                Err(message) => Err(message),
            },
        );
    };
    let set_fetch = |script: Vec<Result<crate::oauth_refresh::ExternalToken, Vec<u8>>>| {
        fake.borrow_mut().fetch_queue = script;
    };
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"tok1".to_vec(),
        expires: 1_000_000,
    })]);
    ext_case("first", None, 0, None);
    ext_case("cached", None, 699_999, None);
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"tok2".to_vec(),
        expires: 2_000_000,
    })]);
    ext_case(
        "margin-eq-refetch",
        None,
        700_000,
        Some(vec![(
            b"tenant".to_vec(),
            crate::json::Json::String(b"t1".to_vec()),
        )]),
    );
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"tokS".to_vec(),
        expires: 2_000_000,
    })]);
    ext_case("other-scope", Some(b"s1"), 700_001, None);
    ext_case(
        "other-scope-cached",
        Some(b"s1"),
        700_002,
        Some(vec![(
            b"tenant".to_vec(),
            crate::json::Json::String(b"other".to_vec()),
        )]),
    );
    set_fetch(vec![Err(b"cli failed".to_vec())]);
    ext_case("fetch-error", Some(b"s2"), 0, None);
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"bad".to_vec(),
        expires: 0,
    })]);
    ext_case("expires-0", Some(b"s3"), 0, None);
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"old".to_vec(),
        expires: 500,
    })]);
    ext_case("already-expired", Some(b"s4"), 1000, None);
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"tokMax".to_vec(),
        expires: OAUTH_MAX_INT,
    })]);
    ext_case("wrap-first", Some(b"s5"), 0, None);
    set_fetch(vec![Ok(crate::oauth_refresh::ExternalToken {
        access: b"tokMax2".to_vec(),
        expires: OAUTH_MAX_INT,
    })]);
    ext_case("wrap-refetch", Some(b"s5"), -1, None);
    let raising_provider = crate::oauth_refresh::external_provider(
        b"x",
        Rc::new(|_metadata: Option<&crate::credential::Metadata>| {
            Err(b"fetch-boom".to_vec())
        }),
    );
    {
        let result =
            crate::oauth_refresh::external_token(&raising_provider, None, 0, None);
        oauth_show(
            &fake,
            "oauth.external.fetch-raise",
            match result {
                Ok(Ok(t)) => Ok(format!("ok {}", oauth_str(&t.access)).into_bytes()),
                Ok(Err(error)) => Ok(format!(
                    "auth-error {}",
                    oauth_str(&crate::oauth_refresh::error_message(&error))
                )
                .into_bytes()),
                Err(message) => Err(message),
            },
        );
    }
    // resolve
    let resolve_case = |label: &str,
                        fake: &OauthFake,
                        lock_dir: Option<&[u8]>,
                        clock_queue: Vec<i64>,
                        refresh_impl: Option<crate::oauth_refresh::RefreshFn>,
                        id: &[u8]| {
        fake.borrow_mut().clock_queue = clock_queue;
        let host = oauth_host(fake);
        let clock = oauth_clock_fn(fake);
        let result = crate::oauth_refresh::resolve(
            &pending,
            &host,
            lock_dir,
            Some(&clock),
            id,
            refresh_impl.as_ref(),
        );
        oauth_show(
            fake,
            &format!("oauth.resolve.{}", label),
            match result {
                Ok(inner) => Ok(oauth_resolve_result_str(&inner)),
                Err(message) => Err(message),
            },
        );
        oauth_dump(&format!("oauth.resolve.{}", label), fake, id);
    };
    let fake = oauth_fake_with(vec![]);
    resolve_case(
        "missing",
        &fake,
        None,
        vec![],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"nope",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", oauth_key(b"k1"))]);
    resolve_case(
        "key",
        &fake,
        None,
        vec![],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(
        b"c1",
        b"int1",
        oauth_oauth(b"a1", b"r1", 10_000_000),
    )]);
    resolve_case("oauth-no-impl", &fake, None, vec![9_900_000], None, b"c1");
    let fake = oauth_fake_with(vec![(
        b"c1",
        b"int1",
        oauth_oauth(b"a1", b"r1", 10_000_000),
    )]);
    resolve_case(
        "oauth-not-expiring",
        &fake,
        None,
        vec![0],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    resolve_case(
        "oauth-refresh-ok",
        &fake,
        None,
        vec![900_000],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    resolve_case(
        "oauth-refresh-error",
        &fake,
        None,
        vec![900_000],
        Some(oauth_impl_const(&fake, Err(b"nope-impl".to_vec()))),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(
        b"c1",
        b"int1",
        oauth_oauth(b"a1", b"r1", 9_999_999_999_999),
    )]);
    resolve_case(
        "oauth-injected-future-already",
        &fake,
        None,
        vec![9_999_999_999_999],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"c1",
    );
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    {
        let f_impl = fake.clone();
        let newv_impl = newv.clone();
        let impl_fn: crate::oauth_refresh::RefreshFn =
            Rc::new(move |value: &crate::credential::Value| {
                oauth_add(
                    &f_impl,
                    format!(
                        "refresh_impl value={}",
                        oauth_str(&oauth_value_short(value))
                    )
                    .into_bytes(),
                );
                let _ =
                    crate::credential::remove(&mut f_impl.borrow_mut().store, b"c1");
                Ok(Ok(newv_impl.clone()))
            });
        resolve_case(
            "oauth-meanwhile-removed",
            &fake,
            None,
            vec![900_000],
            Some(impl_fn),
            b"c1",
        );
    }
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    fake.borrow_mut().clock_raise = Some(b"resolve-clock-boom".to_vec());
    resolve_case(
        "oauth-clock-raise",
        &fake,
        None,
        vec![],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"c1",
    );
    fake.borrow_mut().clock_raise = None;
    let fake = oauth_fake_with(vec![(b"c1", b"int1", base.clone())]);
    resolve_case(
        "oauth-lock-error",
        &fake,
        Some(OAUTH_NO_DIR),
        vec![900_000],
        Some(oauth_impl_const(&fake, Ok(newv.clone()))),
        b"c1",
    );
}

// Differential scenario: debug_log (full module).
// Mirror of diff23/debug_log_oracle.inc, same labels in
// the same order. Assumes main23 has pub mod debug_log
// and p/pi/pb/hex helpers. Fake env/clock/FS mirror the
// oracle fixture /tmp/xhj_rattle23_fix semantics (reset
// by the run script): fixed pid 4242, fixed localtime
// 2027-01-02 12:34:56.500, /proc lines Linux /
// 7.0.0-58-generic, open failure message
// "<file>: Not a directory". Log file contents are read
// back from the fake FS and printed masked via p (hex).
// Entry: dl_probe.
fn dl_s(v: &[u8]) -> Vec<u8> {
    Vec::from(v)
}

#[derive(Drop)]
struct DlFake {
    env: Vec<(Vec<u8>, Vec<u8>)>,
    dirs: Vec<Vec<u8>>,
    files: Vec<(Vec<u8>, Vec<u8>)>,
    handles: Vec<(i64, Vec<u8>)>,
    next_handle: i64,
    stderr: Vec<u8>,
    mkdir_modes: Vec<i64>,
    open_modes: Vec<i64>,
}

fn dl_set_env(fake: &std::rc::Rc<std::cell::RefCell<DlFake>>, name: &[u8], value: &[u8]) {
    let mut f = fake.borrow_mut();
    f.env.retain(|(k, _)| k != name);
    f.env.push((dl_s(name), dl_s(value)));
}

fn dl_mask_digits(s: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut in_digits = false;
    for &c in s {
        if c.is_ascii_digit() {
            if !in_digits {
                out.push(b'#');
            }
            in_digits = true;
        } else {
            out.push(c);
            in_digits = false;
        }
    }
    out
}

fn dl_find(s: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.len() > s.len() {
        return None;
    }
    let mut i = 0;
    while i + needle.len() <= s.len() {
        if &s[i..i + needle.len()] == needle {
            return Some(i);
        }
        i += 1;
    }
    None
}

fn dl_norm_line(s: &[u8]) -> Vec<u8> {
    let rest: &[u8] = if s.len() > 12 && s[2] == b':' && s[5] == b':'
        && s[8] == b'.' && s[12] == b' '
    {
        &s[13..]
    } else {
        s
    };
    if rest.len() >= 26 && &rest[..26] == b"debug log started version=" {
        match dl_find(rest, b" exe=") {
            Some(i) => dl_s(&rest[..i]),
            None => dl_s(rest),
        }
    } else if rest.len() >= 8 && &rest[..8] == b"os_type=" {
        match dl_find(rest, b" wsl=") {
            Some(i) => {
                let mut out = dl_s(b"os");
                out.extend_from_slice(&rest[i..]);
                out
            }
            None => dl_s(rest),
        }
    } else {
        dl_s(rest)
    }
}

fn dl_lines(content: &[u8]) -> Vec<Vec<u8>> {
    let mut ls: Vec<Vec<u8>> =
        content.split(|&c| c == b'\n').map(|l| dl_s(l)).collect();
    if ls.last().map(|l| l.is_empty()).unwrap_or(false) {
        ls.pop();
    }
    ls
}

fn dl_show_lines(prefix: &str, content: &[u8]) {
    for (i, l) in dl_lines(content).iter().enumerate() {
        p(&format!("{}-line{}", prefix, i), &dl_norm_line(l));
    }
}

fn dl_show_last3(prefix: &str, content: &[u8]) {
    let ls = dl_lines(content);
    let start = if ls.len() > 3 { ls.len() - 3 } else { 0 };
    for (i, l) in ls[start..].iter().enumerate() {
        p(&format!("{}-last{}", prefix, i), &dl_norm_line(l));
    }
}

fn dl_fake_read(fake: &std::rc::Rc<std::cell::RefCell<DlFake>>, path: &[u8]) -> Vec<u8> {
    fake.borrow()
        .files
        .iter()
        .find(|(k, _)| k == path)
        .map(|(_, v)| dl_s(v))
        .unwrap_or_default()
}

fn dl_parent(path: &[u8]) -> Vec<u8> {
    match path.iter().rposition(|&c| c == b'/') {
        Some(0) => dl_s(b"/"),
        Some(i) => dl_s(&path[..i]),
        None => dl_s(b"."),
    }
}

fn dl_probe() {
    let dl_fix: &[u8] = b"/tmp/xhj_rattle23_fix";
    let dl_fake = std::rc::Rc::new(std::cell::RefCell::new(DlFake {
        env: Vec::new(),
        dirs: vec![dl_s(b"/"), dl_s(b"/tmp"), dl_s(dl_fix)],
        files: Vec::new(),
        handles: Vec::new(),
        next_handle: 1,
        stderr: Vec::new(),
        mkdir_modes: Vec::new(),
        open_modes: Vec::new(),
    }));
    let dl_f = dl_fake.clone();
    let mut dl_getenv = move |name: &[u8]| {
        dl_f.borrow()
            .env
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| dl_s(v))
    };
    let dl_f = dl_fake.clone();
    let mut dl_exists = move |path: &[u8]| {
        path == b"." || path == b"/"
            || dl_f.borrow().dirs.iter().any(|d| d == path)
            || dl_f.borrow().files.iter().any(|(k, _)| k == path)
    };
    let dl_f = dl_fake.clone();
    let mut dl_mkdir = move |path: &[u8], mode: i64| {
        let mut f = dl_f.borrow_mut();
        f.mkdir_modes.push(mode);
        let parent = dl_parent(path);
        if f.dirs.iter().any(|d| d == path)
            || f.files.iter().any(|(k, _)| k == path)
            || !f.dirs.iter().any(|d| *d == parent)
        {
            Err(dl_s(b"mkdir"))
        } else {
            f.dirs.push(dl_s(path));
            Ok(())
        }
    };
    let mut dl_now = || 1000000000.5f64;
    let mut dl_localtime = |_now: f64| crate::debug_log::Tm {
        year: 2027,
        mon: 1,
        mday: 2,
        hour: 12,
        min: 34,
        sec: 56,
    };
    let mut dl_getpid = || 4242i64;
    let mut dl_read_line = |path: &[u8]| match path {
        b"/proc/sys/kernel/ostype" => Some(dl_s(b"Linux")),
        b"/proc/sys/kernel/osrelease" => Some(dl_s(b"7.0.0-58-generic")),
        _ => None,
    };
    let dl_f = dl_fake.clone();
    let mut dl_open_append = move |path: &[u8], mode: i64| {
        let mut f = dl_f.borrow_mut();
        f.open_modes.push(mode);
        let parent = dl_parent(path);
        if f.dirs.iter().any(|d| d == path) {
            let mut msg = dl_s(path);
            msg.extend_from_slice(b": Is a directory");
            return Err(msg);
        }
        if !f.dirs.iter().any(|d| *d == parent) {
            let mut msg = dl_s(path);
            msg.extend_from_slice(b": Not a directory");
            return Err(msg);
        }
        if !f.files.iter().any(|(k, _)| k == path) {
            f.files.push((dl_s(path), Vec::new()));
        }
        let handle = f.next_handle;
        f.next_handle += 1;
        f.handles.push((handle, dl_s(path)));
        Ok(handle)
    };
    let dl_f = dl_fake.clone();
    let mut dl_write = move |handle: i64, bytes: &[u8]| {
        let mut f = dl_f.borrow_mut();
        let path = match f.handles.iter().find(|(h, _)| *h == handle) {
            Some((_, p)) => dl_s(p),
            None => return Err(dl_s(b"write")),
        };
        match f.files.iter_mut().find(|(k, _)| *k == path) {
            Some((_, content)) => {
                content.extend_from_slice(bytes);
                Ok(())
            }
            None => Err(dl_s(b"write")),
        }
    };
    let dl_f = dl_fake.clone();
    let mut dl_close = move |handle: i64| {
        dl_f.borrow_mut().handles.retain(|(h, _)| *h != handle);
        Ok(())
    };
    let dl_f = dl_fake.clone();
    let mut dl_eprintf = move |bytes: &[u8]| {
        dl_f.borrow_mut().stderr.extend_from_slice(bytes);
    };
    let mut dl_host = crate::debug_log::Host {
        getenv: &mut dl_getenv,
        exists: &mut dl_exists,
        mkdir: &mut dl_mkdir,
        now: &mut dl_now,
        localtime: &mut dl_localtime,
        getpid: &mut dl_getpid,
        executable_name: dl_s(b"dl-exe"),
        os_type: dl_s(b"Unix"),
        log_dir: dl_s(b"/tmp/xhj_rattle23_fix/data1/opencode/log"),
        read_line: &mut dl_read_line,
        open_append: &mut dl_open_append,
        write: &mut dl_write,
        close: &mut dl_close,
        eprintf: &mut dl_eprintf,
    };
    let mut dl_state = crate::debug_log::create();
    pb("dl.env-unset", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"1");
    pb("dl.env-1", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"true");
    pb("dl.env-true", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"TRUE");
    pb("dl.env-TRUE", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"yes");
    pb("dl.env-yes", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"True");
    pb("dl.env-True", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"YES");
    pb("dl.env-YES", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"0");
    pb("dl.env-0", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"");
    pb("dl.env-empty", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b" 1");
    pb("dl.env-space1", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"1 ");
    pb("dl.env-trail1", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"on");
    pb("dl.env-on", crate::debug_log::env_enabled(&mut dl_host));
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"0");
    for (l, a) in [
        ("empty", vec![]),
        ("pair-debug", vec![dl_s(b"--log-level"), dl_s(b"debug")]),
        ("pair-all", vec![dl_s(b"--log-level"), dl_s(b"all")]),
        ("pair-trace", vec![dl_s(b"--log-level"), dl_s(b"trace")]),
        ("pair-DEBUG", vec![dl_s(b"--log-level"), dl_s(b"DEBUG")]),
        ("pair-Debug", vec![dl_s(b"--log-level"), dl_s(b"Debug")]),
        ("pair-info", vec![dl_s(b"--log-level"), dl_s(b"info")]),
        ("pair-warn", vec![dl_s(b"--log-level"), dl_s(b"warn")]),
        ("pair-error", vec![dl_s(b"--log-level"), dl_s(b"error")]),
        ("pair-off", vec![dl_s(b"--log-level"), dl_s(b"off")]),
        ("pair-empty", vec![dl_s(b"--log-level"), dl_s(b"")]),
        ("pair-space", vec![dl_s(b"--log-level"), dl_s(b" debug")]),
        ("pair-trail", vec![dl_s(b"--log-level"), dl_s(b"debug ")]),
        ("pair-alone", vec![dl_s(b"--log-level")]),
        ("pair-later", vec![dl_s(b"serve"), dl_s(b"--port"), dl_s(b"1"), dl_s(b"--log-level"), dl_s(b"debug")]),
        ("first-wins-off", vec![dl_s(b"--log-level"), dl_s(b"info"), dl_s(b"--log-level"), dl_s(b"debug")]),
        ("first-wins-on", vec![dl_s(b"--log-level"), dl_s(b"debug"), dl_s(b"--log-level"), dl_s(b"info")]),
        ("eq-debug", vec![dl_s(b"--log-level=debug")]),
        ("eq-all", vec![dl_s(b"--log-level=all")]),
        ("eq-trace", vec![dl_s(b"--log-level=trace")]),
        ("eq-ALL", vec![dl_s(b"--log-level=ALL")]),
        ("eq-info", vec![dl_s(b"--log-level=info")]),
        ("eq-empty", vec![dl_s(b"--log-level=")]),
        ("eq-empty-then-debug", vec![dl_s(b"--log-level="), dl_s(b"--log-level=debug")]),
        ("eq-double", vec![dl_s(b"--log-level==debug")]),
        ("eq-space", vec![dl_s(b"--log-level= debug")]),
        ("eq-trail", vec![dl_s(b"--log-level=debug ")]),
        ("eq-first-wins-off", vec![dl_s(b"--log-level=info"), dl_s(b"--log-level=debug")]),
        ("eq-then-pair-off", vec![dl_s(b"--log-level=info"), dl_s(b"--log-level"), dl_s(b"debug")]),
        ("pair-then-eq-off", vec![dl_s(b"--log-level"), dl_s(b"info"), dl_s(b"--log-level=debug")]),
        ("upper-flag", vec![dl_s(b"--LOG-LEVEL=debug")]),
        ("upper-flag-pair", vec![dl_s(b"--LOG-LEVEL"), dl_s(b"debug")]),
        ("single-dash", vec![dl_s(b"-log-level=debug")]),
        ("bare-debug", vec![dl_s(b"debug")]),
        ("debug-flag", vec![dl_s(b"--debug")]),
        ("log-level-prefix", vec![dl_s(b"--log-levelx=debug")]),
        ("value-is-flag", vec![dl_s(b"--log-level"), dl_s(b"--log-level=debug")]),
        ("eq-in-value", vec![dl_s(b"--log-level=debug=1")]),
    ] {
        pb(&format!("dl.args-{}", l), crate::debug_log::args_enabled(&a));
    }
    for (l, s) in [
        ("plain", &b"hello world, nothing here"[..]),
        ("empty", &b""[..]),
        ("bearer", &b"Authorization: Bearer abc123XYZ"[..]),
        ("bearer-lower", &b"bearer abc123"[..]),
        ("bearer-upper", &b"BEARER abc123"[..]),
        ("bearer-tab", &b"bearer\tabc123"[..]),
        ("bearer-nospace", &b"Bearerabc123"[..]),
        ("bearer-end", &b"bearer "[..]),
        ("bearer-punct", &b"bearer !abc"[..]),
        ("bearer-two-spaces", &b"bearer  abc"[..]),
        ("sk", &b"key is sk-abc123DEF456 end"[..]),
        ("sk-upper", &b"SK-ABC123"[..]),
        ("sk-underscore", &b"sk_live_abc123"[..]),
        ("sk-empty", &b"sk- end"[..]),
        ("sk-at", &b"sk-abc@def.example"[..]),
        ("sk-tokenchars", &b"sk-a/b+c=d~e.f_g-h end"[..]),
        ("sk-colon", &b"sk-abc:def"[..]),
        ("sk-in-word", &b"ask-foo bar"[..]),
        ("ghp", &b"ghp_abc123"[..]),
        ("gho", &b"gho_abc123"[..]),
        ("github-pat", &b"github_pat_abc123"[..]),
        ("xoxb", &b"xoxb-123-abc"[..]),
        ("xoxp", &b"xoxp-123-abc"[..]),
        ("akia", &b"AKIAIOSFODNN7EXAMPLE"[..]),
        ("akia-lower", &b"akia1234"[..]),
        ("akia-in-word", &b"xakia1234"[..]),
        ("url-creds", &b"https://user:pass123@example.com/path?x=1"[..]),
        ("url-token-q", &b"https://example.com/?token=abc123&y=2"[..]),
        ("kv-token", &b"token=abc123"[..]),
        ("kv-token-space", &b"token = abc123 done"[..]),
        ("kv-token-colon", &b"token: abc123"[..]),
        ("kv-token-quoted", &b"\"token\": \"abc123\""[..]),
        ("kv-token-squote", &b"token='abc123'"[..]),
        ("kv-TOKEN", &b"TOKEN=abc123"[..]),
        ("kv-api-key", &b"api_key=abc123"[..]),
        ("kv-api-dash", &b"api-key: abc123"[..]),
        ("kv-apikey", &b"apikey=abc123"[..]),
        ("kv-x-api-key", &b"x-api-key: abc123"[..]),
        ("kv-access", &b"access_token=abc123"[..]),
        ("kv-refresh", &b"refresh_token=abc123"[..]),
        ("kv-secret", &b"secret=abc123"[..]),
        ("kv-password", &b"password=hunter2"[..]),
        ("kv-authorization-raw", &b"authorization: abc123"[..]),
        ("kv-in-word", &b"mytoken=abc123"[..]),
        ("kv-tokenize", &b"tokenize=abc123"[..]),
        ("kv-tokenize-space", &b"tokenize abc"[..]),
        ("kv-no-value-end", &b"token:"[..]),
        ("kv-no-value-punct", &b"token: !abc"[..]),
        ("kv-seps-only", &b"token := \"' abc"[..]),
        ("kv-tab-sep", &b"token\t=\tabc"[..]),
        ("kv-value-tokenchars", &b"token=a/b+c=d~e.f_g-h rest"[..]),
        ("kv-value-at", &b"token=abc@def"[..]),
        ("kv-overlap", &b"token=secret=abc123"[..]),
        ("kv-two", &b"token=aaa secret=bbb"[..]),
        ("auth-basic", &b"authorization: Basic dXNlcjpwYXNz"[..]),
        ("auth-basic-lower", &b"authorization: basic abc123"[..]),
        ("auth-bearer-tab", &b"authorization: Bearer\tabc123"[..]),
        ("auth-bearer-multispace", &b"authorization: Bearer   abc123 x"[..]),
        ("auth-bearer-noval", &b"authorization: Bearer "[..]),
        ("auth-bearer-punct", &b"authorization: Bearer !x"[..]),
        ("auth-bearer-attached", &b"authorization: Bearerabc123"[..]),
        ("auth-bearer-colon", &b"authorization: Bearer: abc123"[..]),
        ("auth-bearer-end", &b"authorization: Bearer"[..]),
        ("token-bearer", &b"token: Bearer abc123"[..]),
        ("password-basic", &b"password: basic abc123"[..]),
        ("auth-digest", &b"authorization: Digest username=\"u\", response=\"deadbeef\", uri=\"/x\""[..]),
        ("auth-digest-nl", &b"authorization: Digest username=\"u\", response=\"deadbeef\"\nnext line token=zzz"[..]),
        ("auth-digest-noval", &b"authorization: Digest "[..]),
        ("auth-digest-attached", &b"authorization: Digestabc"[..]),
        ("digest-bare", &b"Digest username=\"u\""[..]),
        ("prefix-in-value", &b"token=sk-abc123"[..]),
        ("key-after-prefix-skip", &b"sk-abc token=zzz"[..]),
        ("newline-plain", &b"line1\nline2 token=abc\nline3"[..]),
        ("nul", &b"a\x00token=abc\x00b"[..]),
        ("utf8", &b"caf\xc3\xa9 token=abc \xe2\x82\xac"[..]),
        ("percent", &b"token=abc%20def"[..]),
        ("semicolon", &b"token=abc; other=1"[..]),
        ("comma", &b"token=abc,other"[..]),
        ("hash", &b"token=abc#frag"[..]),
        ("question", &b"token=abc?x"[..]),
        ("amp", &b"token=abc&x=1"[..]),
        ("bracket", &b"[token=abc]"[..]),
        ("secretary", &b"secretary=abc"[..]),
        ("passwords", &b"passwords=abc"[..]),
        ("authorizations", &b"authorizations: Bearer abc"[..]),
    ] {
        p(&format!("dl.redact-{}", l), &crate::debug_log::redact(s));
    }
    p("dl.trunc-short", &crate::debug_log::truncate(b"abc"));
    pi("dl.trunc-len500",
       crate::debug_log::truncate(&vec![b'a'; 500]).len() as i64);
    pi("dl.trunc-len501",
       crate::debug_log::truncate(&vec![b'a'; 501]).len() as i64);
    p("dl.trunc-tail501",
      &crate::debug_log::truncate(&vec![b'a'; 501])[495..514]);
    p("dl.trunc-max0",
      &crate::debug_log::truncate_max(b"abc", 0).unwrap());
    p("dl.trunc-max0-empty",
      &crate::debug_log::truncate_max(b"", 0).unwrap());
    p("dl.trunc-max3",
      &crate::debug_log::truncate_max(b"abcdef", 3).unwrap());
    match crate::debug_log::truncate_max(b"abc", -1) {
        Ok(v) => p("dl.trunc-neg", &v),
        Err(m) => p("dl.trunc-neg", &m),
    }
    match crate::debug_log::truncate_max(b"", -1) {
        Ok(v) => p("dl.trunc-neg-empty", &v),
        Err(m) => p("dl.trunc-neg-empty", &m),
    }
    for (l, h, n) in [
        ("hit", &b"Hello World"[..], &b"world"[..]),
        ("hit-upper-needle", &b"hello"[..], &b"HELLO"[..]),
        ("miss", &b"hello"[..], &b"z"[..]),
        ("empty-needle", &b"hello"[..], &b""[..]),
        ("empty-both", &b""[..], &b""[..]),
        ("empty-hay", &b""[..], &b"x"[..]),
        ("longer", &b"ab"[..], &b"abc"[..]),
        ("exact", &b"AbC"[..], &b"aBc"[..]),
        ("substr-end", &b"xxMicrosoft"[..], &b"microsoft"[..]),
        ("wsl", &b"5.15.0-microsoft-standard-WSL2"[..], &b"wsl"[..]),
        ("nonascii", &b"caf\xc3\x89"[..], &b"\xc3\xa9"[..]),
    ] {
        pb(&format!("dl.ci-{}", l), crate::debug_log::contains_ci(h, n));
    }
    let dl_ts = crate::debug_log::timestamp(&mut dl_host);
    p("dl.ts-masked", &dl_mask_digits(&dl_ts));
    pi("dl.ts-len", dl_ts.len() as i64);
    pb("dl.ts-exact", dl_ts == b"20270102-123456");
    let dl_ck = crate::debug_log::clock(&mut dl_host);
    p("dl.clock-masked", &dl_mask_digits(&dl_ck));
    pi("dl.clock-len", dl_ck.len() as i64);
    pb("dl.clock-exact", dl_ck == b"12:34:56.500");
    // state machine: off
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    pb("dl.off-unset-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    pb("dl.off-unset-path-none", crate::debug_log::path(&dl_state).is_none());
    crate::debug_log::log(&mut dl_host, &mut dl_state, b"before init off");
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"9.9");
    p("dl.off-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.off-enabled", crate::debug_log::enabled(&mut dl_host, &dl_state));
    pb("dl.off-path-none", crate::debug_log::path(&dl_state).is_none());
    crate::debug_log::log(&mut dl_host, &mut dl_state, b"after off");
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state,
        &[dl_s(b"--log-level"), dl_s(b"debug")], b"?");
    p("dl.off-idempotent-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.off-idempotent-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    crate::debug_log::ensure(&mut dl_host, &mut dl_state);
    pb("dl.off-ensure-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    pb("dl.off-no-dir", !dl_fake.borrow().dirs.iter()
        .any(|d| d == b"/tmp/xhj_rattle23_fix/data1"));
    // args-only on: no announce
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state,
        &[dl_s(b"--log-level"), dl_s(b"debug")], b"1.2.3");
    p("dl.args-on-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.args-on-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    let dl_path1 = crate::debug_log::path(&dl_state).unwrap_or_default();
    p("dl.args-on-path", &dl_mask_digits(&dl_path1));
    pb("dl.args-on-path-dir",
       dl_parent(&dl_path1) == b"/tmp/xhj_rattle23_fix/data1/opencode/log");
    pb("dl.args-on-path-pid", dl_path1.ends_with(b"-4242.log"));
    pb("dl.args-on-file-mode",
       dl_fake.borrow().open_modes.last() == Some(&0o600));
    pb("dl.args-on-dir-mode",
       dl_fake.borrow().mkdir_modes.iter().all(|m| *m == 0o755));
    dl_show_lines("dl.args-on", &dl_fake_read(&dl_fake, &dl_path1));
    pi("dl.args-on-lines",
       dl_lines(&dl_fake_read(&dl_fake, &dl_path1)).len() as i64);
    crate::debug_log::log(&mut dl_host, &mut dl_state,
        b"hello token=abc123 world");
    crate::debug_log::log(&mut dl_host, &mut dl_state, b"fmt x 42");
    crate::debug_log::log(&mut dl_host, &mut dl_state,
        b"multi\nline secret=zzz end");
    crate::debug_log::log(&mut dl_host, &mut dl_state,
        b"authorization: Digest username=\"u\", response=\"deadbeef\"\nafter digest");
    dl_show_lines("dl.args-on-all", &dl_fake_read(&dl_fake, &dl_path1));
    pi("dl.args-on-all-lines",
       dl_lines(&dl_fake_read(&dl_fake, &dl_path1)).len() as i64);
    pb("dl.args-on-exe-present",
       crate::debug_log::contains_ci(
           &dl_fake_read(&dl_fake, &dl_path1), b"dl-exe"));
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"x");
    p("dl.args-on-reinit-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.args-on-reinit-same-path",
       crate::debug_log::path(&dl_state).as_deref() == Some(dl_path1.as_slice()));
    pb("dl.args-on-enabled-env0",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    // env on: announce, default version
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"1");
    pb("dl.env-on-unset-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    pb("dl.env-on-unset-path-none", crate::debug_log::path(&dl_state).is_none());
    let dl_before = dl_fake.borrow().files.len();
    crate::debug_log::log(&mut dl_host, &mut dl_state, b"before init env on");
    pb("dl.env-on-log-before-noop", dl_fake.borrow().files.len() == dl_before);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"?");
    p("dl.env-on-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.env-on-enabled", crate::debug_log::enabled(&mut dl_host, &dl_state));
    let dl_cur = crate::debug_log::path(&dl_state).unwrap_or_default();
    dl_show_last3("dl.env-on", &dl_fake_read(&dl_fake, &dl_cur));
    // ensure from env only, deep dir
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_host.log_dir = dl_s(b"/tmp/xhj_rattle23_fix/deep/a/b/opencode/log");
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::ensure(&mut dl_host, &mut dl_state);
    p("dl.ensure-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.ensure-enabled", crate::debug_log::enabled(&mut dl_host, &dl_state));
    p("dl.ensure-path", &dl_mask_digits(
        &crate::debug_log::path(&dl_state).unwrap_or_default()));
    pb("dl.ensure-deep-dir", dl_fake.borrow().dirs.iter()
        .any(|d| d == b"/tmp/xhj_rattle23_fix/deep/a/b/opencode/log"));
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"0");
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::ensure(&mut dl_host, &mut dl_state);
    p("dl.ensure-off-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.ensure-off-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    // transport header variants
    dl_set_env(&dl_fake, b"OPENCODE_TRANSPORT", b"");
    dl_set_env(&dl_fake, b"OPENCODE_SQREQUEST", b"/tmp/sq req");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"yes");
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"v2");
    p("dl.transport-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    let dl_cur = crate::debug_log::path(&dl_state).unwrap_or_default();
    dl_show_last3("dl.transport-empty", &dl_fake_read(&dl_fake, &dl_cur));
    dl_set_env(&dl_fake, b"OPENCODE_TRANSPORT", b"ws");
    dl_set_env(&dl_fake, b"OPENCODE_SQREQUEST", b"");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"v3");
    p("dl.transport2-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    let dl_cur = crate::debug_log::path(&dl_state).unwrap_or_default();
    dl_show_last3("dl.transport-ws", &dl_fake_read(&dl_fake, &dl_cur));
    // open failure: ancestor is a file
    dl_fake.borrow_mut().files.push((
        dl_s(b"/tmp/xhj_rattle23_fix/blocker"), Vec::new()));
    dl_host.log_dir = dl_s(b"/tmp/xhj_rattle23_fix/blocker/opencode/log");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"1");
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"v4");
    p("dl.fail-ancestor-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.fail-ancestor-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    pb("dl.fail-ancestor-path-none", crate::debug_log::path(&dl_state).is_none());
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"?");
    p("dl.fail-ancestor-reinit-stderr",
      &dl_mask_digits(&dl_fake.borrow().stderr));
    crate::debug_log::ensure(&mut dl_host, &mut dl_state);
    pb("dl.fail-ancestor-ensure-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    crate::debug_log::log(&mut dl_host, &mut dl_state, b"after fail");
    // open failure: log dir itself is a file
    dl_fake.borrow_mut().dirs.push(dl_s(b"/tmp/xhj_rattle23_fix/data2"));
    dl_fake.borrow_mut().dirs.push(dl_s(b"/tmp/xhj_rattle23_fix/data2/opencode"));
    dl_fake.borrow_mut().files.push((
        dl_s(b"/tmp/xhj_rattle23_fix/data2/opencode/log"), Vec::new()));
    dl_host.log_dir = dl_s(b"/tmp/xhj_rattle23_fix/data2/opencode/log");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"?");
    p("dl.fail-logfile-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.fail-logfile-enabled",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    // append across reset
    dl_host.log_dir = dl_s(b"/tmp/xhj_rattle23_fix/data3/opencode/log");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"a");
    p("dl.append-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    let dl_pa = crate::debug_log::path(&dl_state).unwrap_or_default();
    crate::debug_log::log(&mut dl_host, &mut dl_state, b"first");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"b");
    p("dl.append2-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    pb("dl.append-first-present",
       crate::debug_log::contains_ci(
           &dl_fake_read(&dl_fake, &dl_pa), b" first\n"));
    let dl_cur = crate::debug_log::path(&dl_state).unwrap_or_default();
    dl_show_last3("dl.append", &dl_fake_read(&dl_fake, &dl_cur));
    pb("dl.append-enabled", crate::debug_log::enabled(&mut dl_host, &dl_state));
    // os_description env ladder (WSL unset until here)
    p("dl.os-unset", &dl_norm_line(
        &crate::debug_log::os_description(&mut dl_host)));
    pb("dl.os-exact",
       crate::debug_log::os_description(&mut dl_host)
           == b"os_type=Unix ostype=Linux osrelease=7.0.0-58-generic wsl=false");
    dl_set_env(&dl_fake, b"WSL_INTEROP", b"1");
    p("dl.os-interop", &dl_norm_line(
        &crate::debug_log::os_description(&mut dl_host)));
    dl_set_env(&dl_fake, b"WSL_DISTRO_NAME", b"Ubuntu");
    p("dl.os-distro", &dl_norm_line(
        &crate::debug_log::os_description(&mut dl_host)));
    dl_set_env(&dl_fake, b"WSL_DISTRO_NAME", b"");
    p("dl.os-distro-empty", &dl_norm_line(
        &crate::debug_log::os_description(&mut dl_host)));
    // final init with distro set: header os line
    dl_set_env(&dl_fake, b"WSL_DISTRO_NAME", b"Ubuntu");
    dl_host.log_dir = dl_s(b"/tmp/xhj_rattle23_fix/data4/opencode/log");
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    dl_fake.borrow_mut().stderr.clear();
    crate::debug_log::init(&mut dl_host, &mut dl_state, &[], b"v5");
    p("dl.final-stderr", &dl_mask_digits(&dl_fake.borrow().stderr));
    let dl_cur = crate::debug_log::path(&dl_state).unwrap_or_default();
    dl_show_last3("dl.final", &dl_fake_read(&dl_fake, &dl_cur));
    // reset idempotence
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    crate::debug_log::reset_for_test(&mut dl_host, &mut dl_state);
    pb("dl.reset-enabled-env1",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
    pb("dl.reset-path-none", crate::debug_log::path(&dl_state).is_none());
    dl_set_env(&dl_fake, b"OPENCODE_DEBUG_LOG", b"0");
    pb("dl.reset-enabled-env0",
       crate::debug_log::enabled(&mut dl_host, &dl_state));
}

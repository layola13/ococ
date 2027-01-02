// Differential scenario: deps (slice 25). Mirror of
// deps_oracle.inc, same labels in the same order.
// Assumes main declares pub mod deps, pub mod
// filename_util and pub mod which_util (deps needs the
// latter two), and provides p/pi/pb plus hex. The fake
// FS mirrors the oracle fixture tree under
// /tmp/xhj_rattle25_deps_fix with identical path
// strings: directories, plain/executable files and
// symlinks (stat follows links, dangling is absent).
// Sys env, the getenv script, gate answers/writes/runs
// and process outcomes are scripted in the fake to
// match the oracle side scenario for scenario; raise
// payloads carry the oracle Printexc form.

use std::cell::RefCell;
use std::rc::Rc;

const DEPS_FIX: &[u8] = b"/tmp/xhj_rattle25_deps_fix";

fn deps_s(bytes: &[u8]) -> Vec<u8> {
    Vec::from(bytes)
}

fn deps_cat(parts: &[&[u8]]) -> Vec<u8> {
    let mut out = Vec::new();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn deps_j(dir: &[u8], name: &[u8]) -> Vec<u8> {
    crate::filename_util::concat(dir, name)
}

#[derive(Clone, Drop)]
enum DepsFakeKind {
    Dir(i64),
    File(bool, Vec<u8>),
    Symlink(Vec<u8>),
}

#[derive(Drop)]
struct DepsFakeInner {
    entries: Vec<(Vec<u8>, DepsFakeKind)>,
    sys_env: Vec<(Vec<u8>, Vec<u8>)>,
    cwd: Vec<u8>,
    handles: Vec<(i64, Vec<u8>, Vec<u8>)>,
    next_handle: i64,
    getenv_pairs: Vec<(Vec<u8>, Vec<u8>)>,
    getenv_log: Vec<Vec<u8>>,
    getenv_mode: i64,
    getenv_calls: i64,
    getenv_raise: Option<Vec<u8>>,
    answers: Vec<Option<Vec<u8>>>,
    reads: i64,
    writes: Vec<Vec<u8>>,
    runs: Vec<Vec<Vec<u8>>>,
    run_code: i64,
    run_effect_path: Option<Vec<u8>>,
    read_raise: Option<Vec<u8>>,
    write_raise: Option<Vec<u8>>,
    run_raise: Option<Vec<u8>>,
    write_calls: i64,
}

type DepsFake = Rc<RefCell<DepsFakeInner>>;

fn deps_normalize(cwd: &[u8], path: &[u8]) -> Vec<u8> {
    let mut parts: Vec<Vec<u8>> = Vec::new();
    let mut push_parts = |parts: &mut Vec<Vec<u8>>, text: &[u8]| {
        for part in text.split(|&c| c == b'/') {
            match part {
                b"" | b"." => {}
                b".." => {
                    parts.pop();
                }
                part => parts.push(Vec::from(part)),
            }
        }
    };
    if path.is_empty() || path[0] != b'/' {
        push_parts(&mut parts, cwd);
    }
    push_parts(&mut parts, path);
    let mut out = vec![b'/'];
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.push(b'/');
        }
        out.extend_from_slice(part);
    }
    out
}

fn deps_lookup(fake: &DepsFake, path: &[u8]) -> Option<DepsFakeKind> {
    for (key, kind) in &fake.borrow().entries {
        if key.as_slice() == path {
            return Some(kind.clone());
        }
    }
    None
}

fn deps_resolve(fake: &DepsFake, path: &[u8]) -> Vec<u8> {
    let cwd = fake.borrow().cwd.clone();
    let mut current = deps_normalize(&cwd, path);
    for _ in 0..40 {
        match deps_lookup(fake, &current) {
            Some(DepsFakeKind::Symlink(target)) => {
                if !target.is_empty() && target[0] == b'/' {
                    current = deps_normalize(b"/", &target);
                } else {
                    let parent = match current.iter().rposition(|&c| c == b'/') {
                        Some(0) => Vec::from(&b"/"[..]),
                        Some(i) => Vec::from(&current[..i]),
                        None => Vec::from(&b"/"[..]),
                    };
                    current = deps_normalize(&parent, &target);
                }
            }
            _ => return current,
        }
    }
    current
}

fn deps_insert(fake: &DepsFake, path: Vec<u8>, kind: DepsFakeKind) {
    let mut inner = fake.borrow_mut();
    for entry in inner.entries.iter_mut() {
        if entry.0 == path {
            entry.1 = kind;
            return;
        }
    }
    inner.entries.push((path, kind));
}

fn deps_mkdir_p_fake(fake: &DepsFake, dir: &[u8]) {
    let cwd = fake.borrow().cwd.clone();
    let normalized = deps_normalize(&cwd, dir);
    let mut current = Vec::new();
    for part in normalized.split(|&c| c == b'/') {
        if part.is_empty() {
            continue;
        }
        current.push(b'/');
        current.extend_from_slice(part);
        if deps_lookup(fake, &current).is_none() {
            deps_insert(fake, current.clone(), DepsFakeKind::Dir(0o755));
        }
    }
}

fn deps_exec_fake(fake: &DepsFake, path: &[u8]) {
    let cwd = fake.borrow().cwd.clone();
    let normalized = deps_normalize(&cwd, path);
    if let Some(i) = normalized.iter().rposition(|&c| c == b'/') {
        if i > 0 {
            deps_mkdir_p_fake(fake, &normalized[..i]);
        }
    }
    deps_insert(
        fake,
        normalized,
        DepsFakeKind::File(true, deps_s(b"#!/bin/sh\nexit 0\n")),
    );
}

fn deps_plain_fake(fake: &DepsFake, path: &[u8]) {
    let cwd = fake.borrow().cwd.clone();
    let normalized = deps_normalize(&cwd, path);
    if let Some(i) = normalized.iter().rposition(|&c| c == b'/') {
        if i > 0 {
            deps_mkdir_p_fake(fake, &normalized[..i]);
        }
    }
    deps_insert(
        fake,
        normalized,
        DepsFakeKind::File(false, deps_s(b"#!/bin/sh\nexit 0\n")),
    );
}

fn deps_setenv(fake: &DepsFake, name: &[u8], value: &[u8]) {
    let mut inner = fake.borrow_mut();
    for entry in inner.sys_env.iter_mut() {
        if entry.0.as_slice() == name {
            entry.1 = deps_s(value);
            return;
        }
    }
    inner.sys_env.push((deps_s(name), deps_s(value)));
}

fn deps_po(label: &str, value: Option<Vec<u8>>) {
    match value {
        None => p(label, b"None"),
        Some(s) => p(label, &deps_cat(&[b"Some:", &s])),
    }
}

fn deps_po_res(label: &str, result: Result<Option<Vec<u8>>, Vec<u8>>) {
    match result {
        Ok(value) => deps_po(label, value),
        Err(e) => p(label, &deps_cat(&[b"err:", &e])),
    }
}

fn deps_pl(label: &str, xs: &[Vec<u8>]) {
    for x in xs {
        p(label, x);
    }
}

fn deps_dep_str(dep: &crate::deps::Dep) -> Vec<u8> {
    deps_cat(&[
        &dep.name,
        b"|",
        &dep.purpose,
        b"|",
        if dep.required { b"true" } else { b"false" },
    ])
}

fn deps_pdeps_res(
    label: &str,
    result: Result<Vec<crate::deps::Dep>, Vec<u8>>,
) {
    match result {
        Ok(deps) => {
            let strs: Vec<Vec<u8>> = deps.iter().map(deps_dep_str).collect();
            deps_pl(label, &strs);
        }
        Err(e) => p(label, &deps_cat(&[b"err:", &e])),
    }
}

fn deps_check_str(code: Option<i64>, message: &[u8]) -> Vec<u8> {
    let head = match code {
        None => deps_s(b"None"),
        Some(c) => deps_cat(&[b"Some:", format!("{}", c).as_bytes()]),
    };
    deps_cat(&[&head, b"|", message])
}

fn deps_mgr_str(manager: Option<crate::deps::Manager>) -> &'static [u8] {
    match manager {
        None => b"None",
        Some(crate::deps::Manager::Apt) => b"Apt",
        Some(crate::deps::Manager::Brew) => b"Brew",
        Some(crate::deps::Manager::Pacman) => b"Pacman",
        Some(crate::deps::Manager::Dnf) => b"Dnf",
    }
}

fn deps_query<'a>(
    path: Option<&[u8]>,
    bin: Option<&[u8]>,
    getenv: Option<
        &'a mut dyn FnMut(&[u8]) -> Result<Option<Vec<u8>>, Vec<u8>>,
    >,
) -> crate::deps::Query<'a> {
    crate::deps::Query {
        path: path.map(deps_s),
        bin: bin.map(deps_s),
        getenv,
    }
}

fn deps_find(
    host: &mut crate::deps::Host,
    getenv: &mut dyn FnMut(&[u8]) -> Result<Option<Vec<u8>>, Vec<u8>>,
    label: &str,
    path: Option<&[u8]>,
    bin: Option<&[u8]>,
    name: &[u8],
    use_getenv: bool,
) {
    let mut query = deps_query(
        path,
        bin,
        if use_getenv { Some(&mut *getenv) } else { None },
    );
    deps_po_res(label, crate::deps::find_tool(host, &mut query, name));
}

fn deps_marker_state(fake: &DepsFake, label: &str, state_dir: &[u8]) {
    let marker = crate::deps::marker_path(state_dir);
    let resolved = deps_resolve(fake, &marker);
    pb(
        &format!("{}.marker", label),
        deps_lookup(fake, &resolved).is_some(),
    );
}

fn deps_gate_case(
    fake: &DepsFake,
    host: &mut crate::deps::Host,
    getenv: &mut dyn FnMut(&[u8]) -> Result<Option<Vec<u8>>, Vec<u8>>,
    read_line: &mut dyn FnMut() -> Result<Option<Vec<u8>>, Vec<u8>>,
    write: &mut dyn FnMut(&[u8]) -> Result<(), Vec<u8>>,
    run_command: &mut dyn FnMut(&[Vec<u8>]) -> Result<i64, Vec<u8>>,
    label: &str,
    path: &[u8],
    state_dir: &[u8],
    interactive: bool,
    euid: i64,
    use_getenv: bool,
) {
    let mut query = deps_query(
        Some(path),
        None,
        if use_getenv { Some(&mut *getenv) } else { None },
    );
    match crate::deps::gate(
        host,
        &mut query,
        state_dir,
        interactive,
        &mut *read_line,
        &mut *write,
        &mut *run_command,
        euid,
    ) {
        Ok(result) => {
            p(label, &deps_check_str(result.exit_code, &result.message));
            pi(&format!("{}.reads", label), fake.borrow().reads);
            let writes = fake.borrow().writes.clone();
            for (i, w) in writes.iter().enumerate() {
                p(&format!("{}.write{}", label, i), w);
            }
            let runs = fake.borrow().runs.clone();
            match runs.first() {
                None => p(&format!("{}.run", label), b"None"),
                Some(argv) => {
                    let mut joined = Vec::new();
                    for (i, arg) in argv.iter().enumerate() {
                        if i > 0 {
                            joined.push(0x1f);
                        }
                        joined.extend_from_slice(arg);
                    }
                    p(&format!("{}.run", label), &joined);
                }
            }
            deps_marker_state(fake, label, state_dir);
        }
        Err(e) => {
            p(label, &deps_cat(&[b"err:", &e]));
            deps_marker_state(fake, label, state_dir);
        }
    }
}

fn deps_gate_preset(
    fake: &DepsFake,
    answers: Vec<Option<Vec<u8>>>,
    run_code: i64,
    run_effect_path: Option<Vec<u8>>,
) {
    let mut inner = fake.borrow_mut();
    inner.answers = answers;
    inner.reads = 0;
    inner.writes = Vec::new();
    inner.runs = Vec::new();
    inner.run_code = run_code;
    inner.run_effect_path = run_effect_path;
    inner.read_raise = None;
    inner.write_raise = None;
    inner.run_raise = None;
    inner.write_calls = 0;
    inner.getenv_mode = 0;
    inner.getenv_pairs = Vec::new();
    inner.getenv_raise = None;
}

fn deps_build_fixture(fake: &DepsFake) {
    let d1 = deps_j(DEPS_FIX, b"d1");
    let d2 = deps_j(DEPS_FIX, b"d2");
    let bin = deps_j(DEPS_FIX, b"bin");
    let bin2 = deps_j(DEPS_FIX, b"bin2");
    let scratch = deps_j(DEPS_FIX, b"scratch");
    for dir in [&d1, &d2, &bin, &scratch] {
        deps_mkdir_p_fake(fake, dir.as_slice());
    }
    deps_exec_fake(fake, &deps_j(&d1, b"sqlite3"));
    deps_exec_fake(fake, &deps_j(&d1, b"curl"));
    deps_exec_fake(fake, &deps_j(&d2, b"sqlite3"));
    deps_exec_fake(fake, &deps_j(&d2, b"git"));
    deps_plain_fake(fake, &deps_j(&d1, b"zstd"));
    deps_mkdir_p_fake(fake, &deps_j(&d1, b"gzip"));
    deps_exec_fake(fake, &deps_j(&bin, b"ffmpeg"));
    deps_exec_fake(fake, &deps_j(&bin, b"rg"));
    deps_insert(
        fake,
        deps_j(&d1, b"openssl"),
        DepsFakeKind::Symlink(deps_j(&d1, b"sqlite3")),
    );
    deps_insert(
        fake,
        deps_j(&d1, b"dangling"),
        DepsFakeKind::Symlink(deps_j(DEPS_FIX, b"nope")),
    );
    deps_insert(
        fake,
        deps_j(&d1, b"dirlink"),
        DepsFakeKind::Symlink(d2.clone()),
    );
    deps_exec_fake(fake, &deps_j(DEPS_FIX, b"override_ffmpeg"));
    deps_plain_fake(fake, &deps_j(DEPS_FIX, b"override_plain"));
    deps_mkdir_p_fake(fake, &deps_j(DEPS_FIX, b"override_dir"));
    deps_exec_fake(fake, &deps_j(DEPS_FIX, b"override_rg"));
    deps_exec_fake(fake, &deps_j(&scratch, b"localtool"));
    deps_exec_fake(fake, &deps_j(&bin2, b"ripgrep/2.0/rg"));
    deps_exec_fake(fake, &deps_j(&bin2, b"ripgrep/10.0/rg"));
    deps_plain_fake(fake, &deps_j(&bin2, b"ripgrep/1.0/rg"));
    deps_plain_fake(fake, &deps_j(&bin2, b"ripgrep/README"));
    deps_mkdir_p_fake(fake, &deps_j(&bin2, b"ripgrep/0.5/rg"));
    deps_plain_fake(fake, &deps_j(DEPS_FIX, b"binfile"));
    deps_plain_fake(fake, &deps_j(DEPS_FIX, b"bin3/ripgrep"));
    let all = deps_j(DEPS_FIX, b"all_tools");
    for tool in [
        b"sqlite3" as &[u8],
        b"curl",
        b"zstd",
        b"gzip",
        b"ffmpeg",
        b"git",
        b"openssl",
        b"rg",
        b"apt-get",
    ] {
        deps_exec_fake(fake, &deps_j(&all, tool));
    }
    let mgr = |fake: &DepsFake, name: &[u8], tools: &[&[u8]]| {
        let dir = deps_j(DEPS_FIX, name);
        deps_mkdir_p_fake(fake, &dir);
        for tool in tools {
            deps_exec_fake(fake, &deps_j(&dir, tool));
        }
    };
    mgr(fake, b"mgr_all", &[b"apt-get", b"brew", b"pacman", b"dnf"]);
    mgr(fake, b"mgr_bpd", &[b"brew", b"pacman", b"dnf"]);
    mgr(fake, b"mgr_pd", &[b"pacman", b"dnf"]);
    mgr(fake, b"mgr_d", &[b"dnf"]);
    mgr(fake, b"mgr_none", &[]);
    mgr(
        fake,
        b"mgr_sudo",
        &[b"apt-get", b"brew", b"pacman", b"dnf", b"sudo"],
    );
    deps_plain_fake(fake, &deps_j(DEPS_FIX, b"mgr_aptplain/apt-get"));
    deps_exec_fake(fake, &deps_j(DEPS_FIX, b"mgr_aptplain/brew"));
    mgr(fake, b"gate_missing", &[b"apt-get", b"sudo", b"curl"]);
    mgr(fake, b"gate_opt", &[b"sqlite3", b"apt-get", b"sudo"]);
    mgr(fake, b"gate_nosudo", &[b"apt-get"]);
    mgr(fake, b"gate_brew", &[b"brew"]);
    mgr(fake, b"gate_fix", &[b"apt-get", b"sudo"]);
}

fn deps_run() {
    let d1 = deps_j(DEPS_FIX, b"d1");
    let d2 = deps_j(DEPS_FIX, b"d2");
    let bin = deps_j(DEPS_FIX, b"bin");
    let bin2 = deps_j(DEPS_FIX, b"bin2");
    let all = deps_j(DEPS_FIX, b"all_tools");
    let scratch = deps_j(DEPS_FIX, b"scratch");
    let ff = deps_j(DEPS_FIX, b"override_ffmpeg");
    let rgov = deps_j(DEPS_FIX, b"override_rg");
    let fake: DepsFake = Rc::new(RefCell::new(DepsFakeInner {
        entries: Vec::new(),
        sys_env: Vec::new(),
        cwd: scratch.clone(),
        handles: Vec::new(),
        next_handle: 1,
        getenv_pairs: Vec::new(),
        getenv_log: Vec::new(),
        getenv_mode: 0,
        getenv_calls: 0,
        getenv_raise: None,
        answers: Vec::new(),
        reads: 0,
        writes: Vec::new(),
        runs: Vec::new(),
        run_code: 0,
        run_effect_path: None,
        read_raise: None,
        write_raise: None,
        run_raise: None,
        write_calls: 0,
    }));
    deps_build_fixture(&fake);
    deps_setenv(&fake, b"PATH", &scratch);
    deps_setenv(&fake, b"OPENCODE_FFMPEG_PATH", b"");
    deps_setenv(&fake, b"OPENCODE_RIPGREP_PATH", b"");

    let f = fake.clone();
    let mut deps_is_exec = move |path: &[u8]| {
        let resolved = deps_resolve(&f, path);
        match deps_lookup(&f, &resolved) {
            Some(DepsFakeKind::File(exec, _)) => exec,
            _ => false,
        }
    };
    let f = fake.clone();
    let mut deps_sys_getenv = move |name: &[u8]| {
        for (key, value) in &f.borrow().sys_env {
            if key.as_slice() == name {
                return Some(value.clone());
            }
        }
        None
    };
    let f = fake.clone();
    let mut deps_readdir = move |path: &[u8]| {
        let resolved = deps_resolve(&f, path);
        match deps_lookup(&f, &resolved) {
            Some(DepsFakeKind::Dir(_)) => {
                let prefix = deps_cat(&[&resolved, b"/"]);
                let mut names = Vec::new();
                for (key, _) in &f.borrow().entries {
                    if key.len() >= prefix.len()
                        && &key[..prefix.len()] == prefix.as_slice()
                    {
                        let rest = &key[prefix.len()..];
                        if !rest.contains(&b'/') {
                            names.push(Vec::from(rest));
                        }
                    }
                }
                names.reverse();
                Ok(names)
            }
            _ => Err(crate::deps::ReaddirError::SysError(deps_s(
                b"readdir",
            ))),
        }
    };
    let f = fake.clone();
    let mut deps_file_exists = move |path: &[u8]| {
        let resolved = deps_resolve(&f, path);
        deps_lookup(&f, &resolved).is_some()
    };
    let f = fake.clone();
    let mut deps_mkdir = move |path: &[u8], mode: i64| {
        let cwd = f.borrow().cwd.clone();
        let normalized = deps_normalize(&cwd, path);
        if deps_lookup(&f, &normalized).is_some() {
            return Err(crate::deps::MkdirError::Exists);
        }
        let parent = match normalized.iter().rposition(|&c| c == b'/') {
            Some(0) => deps_s(b"/"),
            Some(i) => Vec::from(&normalized[..i]),
            None => deps_s(b"/"),
        };
        let resolved_parent = deps_resolve(&f, &parent);
        match deps_lookup(&f, &resolved_parent) {
            Some(DepsFakeKind::Dir(_)) => {
                deps_insert(&f, normalized, DepsFakeKind::Dir(mode));
                Ok(())
            }
            _ => Err(crate::deps::MkdirError::Other(deps_s(b"mkdir"))),
        }
    };
    let f = fake.clone();
    let mut deps_open_out = move |path: &[u8]| {
        let resolved = deps_resolve(&f, path);
        match deps_lookup(&f, &resolved) {
            Some(DepsFakeKind::Dir(_)) => Err(deps_s(b"open_out")),
            Some(DepsFakeKind::File(exec, _)) => {
                deps_insert(
                    &f,
                    resolved.clone(),
                    DepsFakeKind::File(exec, Vec::new()),
                );
                let id = f.borrow().next_handle;
                f.borrow_mut().next_handle += 1;
                f.borrow_mut()
                    .handles
                    .push((id, resolved, Vec::new()));
                Ok(id)
            }
            _ => {
                let parent = match resolved.iter().rposition(|&c| c == b'/') {
                    Some(0) => deps_s(b"/"),
                    Some(i) => Vec::from(&resolved[..i]),
                    None => deps_s(b"/"),
                };
                let resolved_parent = deps_resolve(&f, &parent);
                match deps_lookup(&f, &resolved_parent) {
                    Some(DepsFakeKind::Dir(_)) => {
                        deps_insert(
                            &f,
                            resolved.clone(),
                            DepsFakeKind::File(false, Vec::new()),
                        );
                        let id = f.borrow().next_handle;
                        f.borrow_mut().next_handle += 1;
                        f.borrow_mut()
                            .handles
                            .push((id, resolved, Vec::new()));
                        Ok(id)
                    }
                    _ => Err(deps_s(b"open_out")),
                }
            }
        }
    };
    let f = fake.clone();
    let mut deps_output = move |handle: i64, bytes: &[u8]| {
        let mut inner = f.borrow_mut();
        for entry in inner.handles.iter_mut() {
            if entry.0 == handle {
                entry.2.extend_from_slice(bytes);
                return Ok(());
            }
        }
        Err(deps_s(b"output_string"))
    };
    let f = fake.clone();
    let mut deps_close = move |handle: i64| {
        let mut found = None;
        {
            let mut inner = f.borrow_mut();
            if let Some(i) = inner.handles.iter().position(|e| e.0 == handle) {
                found = Some(inner.handles.remove(i));
            }
        }
        match found {
            Some((_, path, buffer)) => {
                let exec = match deps_lookup(&f, &path) {
                    Some(DepsFakeKind::File(exec, _)) => exec,
                    _ => false,
                };
                deps_insert(&f, path, DepsFakeKind::File(exec, buffer));
                Ok(())
            }
            None => Err(deps_s(b"close_out")),
        }
    };
    let mut deps_exec = move |_prog: &[u8], argv: &[Vec<u8>]| {
        let argv_eq = |expected: &[&[u8]]| {
            argv.len() == expected.len()
                && argv
                    .iter()
                    .zip(expected.iter())
                    .all(|(a, b)| a.as_slice() == *b)
        };
        let outcome = if argv_eq(&[b"/bin/true"]) {
            crate::deps::ProcessOutcome::Exited(0)
        } else if argv_eq(&[b"/bin/false"]) {
            crate::deps::ProcessOutcome::Exited(1)
        } else if argv_eq(&[b"/bin/sh", b"-c", b"exit 42"]) {
            crate::deps::ProcessOutcome::Exited(42)
        } else if argv_eq(&[b"/bin/sh", b"-c", b"kill -TERM $$"]) {
            crate::deps::ProcessOutcome::Signaled
        } else if argv_eq(&[b"true"]) {
            crate::deps::ProcessOutcome::Exited(0)
        } else {
            crate::deps::ProcessOutcome::UnixError(deps_s(b"exec"))
        };
        Ok(outcome)
    };
    let mut host = crate::deps::Host {
        is_executable: &mut deps_is_exec,
        sys_getenv: &mut deps_sys_getenv,
        readdir: &mut deps_readdir,
        file_exists: &mut deps_file_exists,
        mkdir: &mut deps_mkdir,
        open_out: &mut deps_open_out,
        output_string: &mut deps_output,
        close_out: &mut deps_close,
        exec_inherit: &mut deps_exec,
    };

    let f = fake.clone();
    let ff_for_getenv = ff.clone();
    let mut deps_getenv = move |name: &[u8]| {
        let (mode, raise) = {
            let mut inner = f.borrow_mut();
            inner.getenv_log.push(deps_s(name));
            if inner.getenv_mode == 1 {
                inner.getenv_calls += 1;
            } else if (inner.getenv_mode == 2 || inner.getenv_mode == 3)
                && name == b"OPENCODE_FFMPEG_PATH"
            {
                inner.getenv_calls += 1;
            }
            (inner.getenv_mode, inner.getenv_raise.clone())
        };
        if let Some(message) = raise {
            return Err(message);
        }
        let calls = f.borrow().getenv_calls;
        match mode {
            1 => {
                if name == b"OPENCODE_FFMPEG_PATH" && calls >= 2 {
                    Ok(Some(ff_for_getenv.clone()))
                } else {
                    Ok(None)
                }
            }
            2 => {
                if name != b"OPENCODE_FFMPEG_PATH" {
                    Ok(None)
                } else if calls == 5 {
                    Ok(Some(ff_for_getenv.clone()))
                } else if calls == 12 {
                    Ok(Some(deps_j(DEPS_FIX, b"nope")))
                } else {
                    Ok(None)
                }
            }
            3 => {
                if name != b"OPENCODE_FFMPEG_PATH" {
                    Ok(None)
                } else if calls == 5 {
                    Ok(Some(deps_j(DEPS_FIX, b"nope")))
                } else if calls == 12 {
                    Ok(Some(ff_for_getenv.clone()))
                } else {
                    Ok(None)
                }
            }
            _ => {
                for (key, value) in &f.borrow().getenv_pairs {
                    if key.as_slice() == name {
                        return Ok(Some(value.clone()));
                    }
                }
                Ok(None)
            }
        }
    };
    let f = fake.clone();
    let mut deps_read = move || {
        let mut inner = f.borrow_mut();
        inner.reads += 1;
        if let Some(message) = inner.read_raise.clone() {
            return Err(message);
        }
        if inner.answers.is_empty() {
            Ok(None)
        } else {
            Ok(inner.answers.remove(0))
        }
    };
    let f = fake.clone();
    let mut deps_write = move |bytes: &[u8]| {
        let mut inner = f.borrow_mut();
        inner.write_calls += 1;
        if let Some(message) = inner.write_raise.clone() {
            return Err(message);
        }
        inner.writes.push(deps_s(bytes));
        Ok(())
    };
    let f = fake.clone();
    let mut deps_run_cmd = move |argv: &[Vec<u8>]| {
        let (code, effect, raise) = {
            let mut inner = f.borrow_mut();
            inner.runs.push(argv.to_vec());
            (
                inner.run_code,
                inner.run_effect_path.clone(),
                inner.run_raise.clone(),
            )
        };
        if let Some(message) = raise {
            return Err(message);
        }
        if let Some(path) = effect {
            for tool in [
                b"sqlite3" as &[u8],
                b"curl",
                b"zstd",
                b"gzip",
                b"ffmpeg",
                b"git",
                b"openssl",
                b"rg",
            ] {
                deps_exec_fake(&f, &deps_j(&path, tool));
            }
        }
        Ok(code)
    };

    let path12 = deps_cat(&[&d1, b":", &d2]);
    let path21 = deps_cat(&[&d2, b":", &d1]);
    // tables and pure functions
    deps_pdeps_res("deps.required", Ok(crate::deps::required_deps()));
    deps_pdeps_res("deps.optional", Ok(crate::deps::optional_deps()));
    for name in [b"rg" as &[u8], b"ffmpeg", b"RG", b"", b"sqlite3"] {
        deps_po(
            &format!("deps.env-override.{}", String::from_utf8_lossy(name)),
            crate::deps::env_override(name),
        );
    }
    for (manager, mn) in [
        (crate::deps::Manager::Apt, "apt"),
        (crate::deps::Manager::Brew, "brew"),
        (crate::deps::Manager::Pacman, "pacman"),
        (crate::deps::Manager::Dnf, "dnf"),
    ] {
        for name in [b"rg" as &[u8], b"sqlite3", b"curl"] {
            p(
                &format!(
                    "deps.package.{}.{}",
                    mn,
                    String::from_utf8_lossy(name)
                ),
                &crate::deps::package_name(manager, name),
            );
        }
    }
    for s in [b"" as &[u8], b".", b"/", b"a", b"a/", b"a//"] {
        p(
            &format!("deps.marker-path.{}", String::from_utf8_lossy(s)),
            &crate::deps::marker_path(s),
        );
    }
    let yes_cases: Vec<Option<Vec<u8>>> = vec![
        None,
        Some(deps_s(b"")),
        Some(deps_s(b"y")),
        Some(deps_s(b"Y")),
        Some(deps_s(b"yes")),
        Some(deps_s(b" Yes ")),
        Some(deps_s(b"\ty\r\n")),
        Some(vec![0x0c, b'y', 0x0c]),
        Some(vec![0x0b, b'y', 0x0b]),
        Some(deps_s(b"yeah")),
        Some(deps_s(b"n")),
        Some(vec![0xc2, 0xa0, b'y']),
    ];
    for (i, answer) in yes_cases.iter().enumerate() {
        pb(
            &format!("deps.yes.{}", i),
            crate::deps::yes_answer(answer.as_deref()),
        );
    }
    p("deps.mlm-empty", &crate::deps::missing_list_message(&[]));
    p(
        "deps.mlm-two",
        &crate::deps::missing_list_message(&[
            crate::deps::Dep {
                name: deps_s(b"sqlite3"),
                purpose: deps_s(b"db"),
                required: true,
            },
            crate::deps::Dep {
                name: deps_s(b"rg"),
                purpose: deps_s(b"grep"),
                required: false,
            },
        ]),
    );
    // find_tool battery
    deps_find(&mut host, &mut deps_getenv, "deps.find.sqlite-order", Some(&path12), None, b"sqlite3", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.sqlite-order-rev", Some(&path21), None, b"sqlite3", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.git", Some(&path12), None, b"git", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.zstd-plain", Some(&path12), None, b"zstd", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.gzip-dir", Some(&path12), None, b"gzip", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.openssl-link", Some(&path12), None, b"openssl", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.dangling", Some(&path12), None, b"dangling", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.dirlink", Some(&path12), None, b"dirlink", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.ffmpeg-nobin", Some(&path12), None, b"ffmpeg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.ffmpeg-bin", Some(&path12), Some(&bin), b"ffmpeg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.ffmpeg-empty-path-bin", Some(b""), Some(&bin), b"ffmpeg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.ffmpeg-empty-bin", Some(&path12), Some(b""), b"ffmpeg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.slash", Some(&d2), None, &deps_j(&d1, b"sqlite3"), false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.slash-nonexec", Some(&path12), None, &deps_j(&d1, b"zstd"), false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.empty-name", Some(&path12), None, b"", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.localtool-empty-path", Some(b""), None, b"localtool", false);
    deps_find(&mut host, &mut deps_getenv, "deps.find.dot-slash", Some(b""), None, b"./localtool", false);
    {
        let mut query = deps_query(Some(&path12), None, None);
        pb("deps.present.curl", crate::deps::present(&mut host, &mut query, b"curl").unwrap_or(false));
        pb("deps.present.zstd", crate::deps::present(&mut host, &mut query, b"zstd").unwrap_or(false));
        deps_po_res("deps.find-in-path.git", crate::deps::find_in_path(&mut host, &mut query, b"git"));
    }
    deps_find(&mut host, &mut deps_getenv, "deps.find.null-name", Some(&path12), None, b"a\x00b", false);
    // getenv defaulting against Sys env
    deps_setenv(&fake, b"PATH", &d2);
    deps_setenv(&fake, b"OPENCODE_FFMPEG_PATH", &ff);
    deps_setenv(&fake, b"OPENCODE_RIPGREP_PATH", &rgov);
    deps_find(&mut host, &mut deps_getenv, "deps.sys.path-pinned-override-ignored", Some(&path12), None, b"ffmpeg", false);
    fake.borrow_mut().getenv_pairs =
        vec![(deps_s(b"OPENCODE_FFMPEG_PATH"), ff.clone())];
    fake.borrow_mut().getenv_mode = 0;
    deps_find(&mut host, &mut deps_getenv, "deps.sys.custom-getenv-override", Some(&path12), None, b"ffmpeg", true);
    fake.borrow_mut().getenv_pairs = Vec::new();
    deps_find(&mut host, &mut deps_getenv, "deps.sys.custom-getenv-path-still-sys", None, None, b"git", true);
    deps_find(&mut host, &mut deps_getenv, "deps.sys.default-ffmpeg-override", None, None, b"ffmpeg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.sys.default-rg-override", None, None, b"rg", false);
    deps_setenv(&fake, b"OPENCODE_FFMPEG_PATH", b"");
    deps_setenv(&fake, b"OPENCODE_RIPGREP_PATH", b"");
    deps_setenv(&fake, b"PATH", &scratch);
    // ffmpeg authoritative override
    let ff_cases: Vec<(&str, Vec<u8>)> = vec![
        ("deps.ffmpeg.override-exec", ff.clone()),
        ("deps.ffmpeg.override-plain", deps_j(DEPS_FIX, b"override_plain")),
        ("deps.ffmpeg.override-dir", deps_j(DEPS_FIX, b"override_dir")),
        ("deps.ffmpeg.override-empty", Vec::new()),
        ("deps.ffmpeg.override-relative", deps_s(b"ffmpeg")),
    ];
    for (label, value) in &ff_cases {
        fake.borrow_mut().getenv_pairs =
            vec![(deps_s(b"OPENCODE_FFMPEG_PATH"), value.clone())];
        fake.borrow_mut().getenv_mode = 0;
        deps_find(&mut host, &mut deps_getenv, label, Some(&bin), None, b"ffmpeg", true);
    }
    fake.borrow_mut().getenv_mode = 1;
    fake.borrow_mut().getenv_calls = 0;
    deps_find(&mut host, &mut deps_getenv, "deps.ffmpeg.flip-none-then-exec", Some(b""), None, b"ffmpeg", true);
    pi("deps.ffmpeg.flip-calls", fake.borrow().getenv_calls);
    fake.borrow_mut().getenv_mode = 0;
    // rg override and downloaded
    fake.borrow_mut().getenv_pairs =
        vec![(deps_s(b"OPENCODE_RIPGREP_PATH"), rgov.clone())];
    deps_find(&mut host, &mut deps_getenv, "deps.rg.path-wins", Some(&bin), None, b"rg", true);
    deps_find(&mut host, &mut deps_getenv, "deps.rg.override-exec", Some(b""), None, b"rg", true);
    fake.borrow_mut().getenv_pairs = vec![(
        deps_s(b"OPENCODE_RIPGREP_PATH"),
        deps_j(DEPS_FIX, b"override_plain"),
    )];
    deps_find(&mut host, &mut deps_getenv, "deps.rg.override-plain", Some(b""), None, b"rg", true);
    deps_find(&mut host, &mut deps_getenv, "deps.rg.downloaded-sorted", Some(b""), Some(&bin2), b"rg", false);
    deps_exec_fake(&fake, &deps_j(&bin2, b"ripgrep/16.0.0/rg"));
    deps_find(&mut host, &mut deps_getenv, "deps.rg.downloaded-pinned", Some(b""), Some(&bin2), b"rg", false);
    deps_plain_fake(&fake, &deps_j(&bin2, b"ripgrep/16.0.0/rg"));
    deps_find(&mut host, &mut deps_getenv, "deps.rg.downloaded-pinned-plain", Some(b""), Some(&bin2), b"rg", false);
    fake.borrow_mut().getenv_pairs =
        vec![(deps_s(b"OPENCODE_RIPGREP_PATH"), deps_j(DEPS_FIX, b"nope"))];
    deps_find(&mut host, &mut deps_getenv, "deps.rg.override-bad-downloaded", Some(b""), Some(&bin2), b"rg", true);
    fake.borrow_mut().getenv_pairs =
        vec![(deps_s(b"OPENCODE_RIPGREP_PATH"), rgov.clone())];
    deps_find(&mut host, &mut deps_getenv, "deps.rg.override-wins-downloaded", Some(b""), Some(&bin2), b"rg", true);
    deps_find(&mut host, &mut deps_getenv, "deps.rg.downloaded-no-bin", Some(b""), Some(&deps_j(DEPS_FIX, b"nobin")), b"rg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.rg.downloaded-bin-file", Some(b""), Some(&deps_j(DEPS_FIX, b"binfile")), b"rg", false);
    deps_find(&mut host, &mut deps_getenv, "deps.rg.downloaded-root-file", Some(b""), Some(&deps_j(DEPS_FIX, b"bin3")), b"rg", false);
    deps_po_res("deps.downloaded-direct", crate::deps::downloaded_rg(&mut host, &bin2));
    deps_po_res("deps.downloaded-empty-bin", crate::deps::downloaded_rg(&mut host, b""));
    deps_po_res("deps.downloaded-null-bin", crate::deps::downloaded_rg(&mut host, b"/tmp/\x00bin"));
    // getenv consultation order
    let probe_cases: Vec<(&str, &[u8], Vec<u8>, Vec<(Vec<u8>, Vec<u8>)>)> =
        vec![
            ("deps.log.sqlite", b"sqlite3", path12.clone(), Vec::new()),
            ("deps.log.rg-missing", b"rg", Vec::new(), Vec::new()),
            (
                "deps.log.rg-found",
                b"rg",
                bin.clone(),
                vec![(deps_s(b"OPENCODE_RIPGREP_PATH"), rgov.clone())],
            ),
            ("deps.log.ffmpeg-missing", b"ffmpeg", Vec::new(), Vec::new()),
            (
                "deps.log.curl-missing",
                b"curl",
                Vec::new(),
                vec![(deps_s(b"OPENCODE_FFMPEG_PATH"), ff.clone())],
            ),
        ];
    for (label, name, path, pairs) in &probe_cases {
        fake.borrow_mut().getenv_log = Vec::new();
        fake.borrow_mut().getenv_pairs = pairs.clone();
        fake.borrow_mut().getenv_mode = 0;
        deps_find(&mut host, &mut deps_getenv, label, Some(path), None, name, true);
        let log = fake.borrow().getenv_log.clone();
        deps_pl(&format!("{}.getenv", label), &log);
    }
    // missing
    {
        let custom = vec![
            crate::deps::Dep { name: deps_s(b"git"), purpose: deps_s(b"g"), required: false },
            crate::deps::Dep { name: deps_s(b"zstd"), purpose: deps_s(b"z"), required: true },
            crate::deps::Dep { name: deps_s(b"git"), purpose: deps_s(b"g2"), required: false },
            crate::deps::Dep { name: deps_s(b"curl"), purpose: deps_s(b"c"), required: false },
        ];
        let mut query = deps_query(Some(&path12), None, None);
        deps_pdeps_res("deps.missing.custom", crate::deps::missing(&mut host, &mut query, &custom));
        deps_pdeps_res("deps.missing.empty", crate::deps::missing(&mut host, &mut query, &[]));
        let mut query = deps_query(Some(&path12), Some(&bin), None);
        deps_pdeps_res("deps.missing-all.bin", crate::deps::missing_all(&mut host, &mut query));
        let mut query = deps_query(Some(b""), None, None);
        deps_pdeps_res("deps.missing-all.empty", crate::deps::missing_all(&mut host, &mut query));
    }
    // managers, hints, argv
    for (label, dir) in [
        ("deps.detect.all", deps_j(DEPS_FIX, b"mgr_all")),
        ("deps.detect.bpd", deps_j(DEPS_FIX, b"mgr_bpd")),
        ("deps.detect.pd", deps_j(DEPS_FIX, b"mgr_pd")),
        ("deps.detect.dnf", deps_j(DEPS_FIX, b"mgr_d")),
        ("deps.detect.none", deps_j(DEPS_FIX, b"mgr_none")),
        ("deps.detect.apt-plain", deps_j(DEPS_FIX, b"mgr_aptplain")),
        ("deps.detect.empty-path", Vec::new()),
    ] {
        match crate::deps::detect_manager(&mut host, Some(&dir)) {
            Ok(manager) => p(label, deps_mgr_str(manager)),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
    }
    deps_setenv(&fake, b"PATH", &deps_j(DEPS_FIX, b"mgr_pd"));
    match crate::deps::detect_manager(&mut host, None) {
        Ok(manager) => p("deps.detect.sys-path", deps_mgr_str(manager)),
        Err(e) => p("deps.detect.sys-path", &deps_cat(&[b"err:", &e])),
    }
    deps_setenv(&fake, b"PATH", &scratch);
    for (label, dir, names) in [
        ("deps.hint.apt", deps_j(DEPS_FIX, b"mgr_all"), vec![deps_s(b"sqlite3"), deps_s(b"rg"), deps_s(b"curl")]),
        ("deps.hint.brew", deps_j(DEPS_FIX, b"mgr_bpd"), vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.hint.pacman", deps_j(DEPS_FIX, b"mgr_pd"), vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.hint.dnf", deps_j(DEPS_FIX, b"mgr_d"), vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.hint.none", deps_j(DEPS_FIX, b"mgr_none"), vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.hint.apt-empty", deps_j(DEPS_FIX, b"mgr_all"), Vec::new()),
        ("deps.hint.dup", deps_j(DEPS_FIX, b"mgr_all"), vec![deps_s(b"rg"), deps_s(b"rg")]),
    ] {
        match crate::deps::install_hint(&mut host, Some(&dir), &names) {
            Ok(hint) => p(label, &hint),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
    }
    for (label, dir, euid, manager, names) in [
        ("deps.argv.apt-root", deps_j(DEPS_FIX, b"mgr_sudo"), 0, crate::deps::Manager::Apt, vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.argv.apt-sudo", deps_j(DEPS_FIX, b"mgr_sudo"), 1000, crate::deps::Manager::Apt, vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.argv.apt-nosudo", deps_j(DEPS_FIX, b"mgr_all"), 1000, crate::deps::Manager::Apt, vec![deps_s(b"sqlite3")]),
        ("deps.argv.brew-nosudo", deps_j(DEPS_FIX, b"mgr_all"), 1000, crate::deps::Manager::Brew, vec![deps_s(b"sqlite3"), deps_s(b"rg")]),
        ("deps.argv.pacman-neg-euid", deps_j(DEPS_FIX, b"mgr_sudo"), -1, crate::deps::Manager::Pacman, vec![deps_s(b"curl")]),
        ("deps.argv.dnf-empty", deps_j(DEPS_FIX, b"mgr_sudo"), 0, crate::deps::Manager::Dnf, Vec::new()),
        ("deps.argv.apt-empty-nosudo", deps_j(DEPS_FIX, b"mgr_all"), 1000, crate::deps::Manager::Apt, Vec::new()),
    ] {
        match crate::deps::install_argv(&mut host, Some(&dir), euid, manager, &names) {
            Ok(None) => p(label, b"None"),
            Ok(Some(argv)) => deps_pl(label, &argv),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
    }
    // check
    let check_cases: Vec<(&str, Vec<u8>, Option<Vec<u8>>, bool)> = vec![
        ("deps.check.all", all.clone(), None, false),
        ("deps.check.optional", path12.clone(), None, false),
        ("deps.check.required-apt", deps_j(DEPS_FIX, b"mgr_all"), None, false),
        ("deps.check.required-none", deps_j(DEPS_FIX, b"mgr_none"), None, false),
        ("deps.check.required-brew", deps_j(DEPS_FIX, b"mgr_bpd"), None, false),
        ("deps.check.empty", Vec::new(), None, false),
        ("deps.check.sqlite-bin", Vec::new(), Some(d1.clone()), false),
        ("deps.check.overrides", d1.clone(), None, true),
        ("deps.check.hint-ignores-bin", deps_j(DEPS_FIX, b"mgr_none"), Some(deps_j(DEPS_FIX, b"mgr_all")), false),
    ];
    for (label, path, bin_opt, use_getenv) in &check_cases {
        if *use_getenv {
            fake.borrow_mut().getenv_pairs = vec![
                (deps_s(b"OPENCODE_FFMPEG_PATH"), ff.clone()),
                (deps_s(b"OPENCODE_RIPGREP_PATH"), rgov.clone()),
            ];
            fake.borrow_mut().getenv_mode = 0;
        }
        let mut query = deps_query(
            Some(path),
            bin_opt.as_deref(),
            if *use_getenv { Some(&mut deps_getenv) } else { None },
        );
        match crate::deps::check(&mut host, &mut query) {
            Ok((code, message)) => p(label, &deps_check_str(code, &message)),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
    }
    fake.borrow_mut().getenv_log = Vec::new();
    fake.borrow_mut().getenv_pairs = Vec::new();
    fake.borrow_mut().getenv_mode = 0;
    {
        let mut query =
            deps_query(Some(b""), None, Some(&mut deps_getenv));
        let _ = crate::deps::check(&mut host, &mut query);
    }
    pi("deps.check.getenv-calls", fake.borrow().getenv_log.len() as i64);
    // first_run_message
    for (label, path, bin_opt, hint) in [
        ("deps.frm.all", all.clone(), None, true),
        ("deps.frm.some", path12.clone(), Some(bin.clone()), true),
        ("deps.frm.some-nohint", path12.clone(), Some(bin.clone()), false),
        ("deps.frm.all-nohint", all.clone(), None, false),
        ("deps.frm.empty", Vec::new(), None, true),
    ] {
        let mut query = deps_query(Some(&path), bin_opt.as_deref(), None);
        match crate::deps::first_run_message(&mut host, &mut query, hint) {
            Ok(message) => p(label, &message),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
    }
    fake.borrow_mut().getenv_log = Vec::new();
    fake.borrow_mut().getenv_pairs = Vec::new();
    fake.borrow_mut().getenv_mode = 0;
    {
        let mut query =
            deps_query(Some(&path12), None, Some(&mut deps_getenv));
        let _ = crate::deps::first_run_message(&mut host, &mut query, true);
    }
    pi("deps.frm.getenv-calls", fake.borrow().getenv_log.len() as i64);
    for (label, mode) in [("deps.frm.flip-ok-bad", 2), ("deps.frm.flip-bad-ok", 3)] {
        fake.borrow_mut().getenv_mode = mode;
        fake.borrow_mut().getenv_calls = 0;
        let mut query =
            deps_query(Some(&all), None, Some(&mut deps_getenv));
        match crate::deps::first_run_message(&mut host, &mut query, true) {
            Ok(message) => p(label, &message),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
        pi(&format!("{}.ff-calls", label), fake.borrow().getenv_calls);
    }
    fake.borrow_mut().getenv_mode = 0;
    // first_run
    let state1 = deps_j(DEPS_FIX, b"state1/nested/deep");
    {
        let mut query = deps_query(Some(&all), None, None);
        deps_po_res("deps.first.fresh", crate::deps::first_run(&mut host, &mut query, &state1));
    }
    deps_marker_state(&fake, "deps.first.fresh", &state1);
    {
        let marker = crate::deps::marker_path(&state1);
        let resolved = deps_resolve(&fake, &marker);
        let contents = match deps_lookup(&fake, &resolved) {
            Some(DepsFakeKind::File(_, contents)) => contents,
            _ => deps_s(b"<absent>"),
        };
        p("deps.first.marker-contents", &contents);
        let perm = match deps_lookup(&fake, &state1) {
            Some(DepsFakeKind::Dir(mode)) => mode & 0o777,
            _ => -1,
        };
        pi("deps.first.state-perm", perm);
    }
    fake.borrow_mut().getenv_log = Vec::new();
    fake.borrow_mut().getenv_pairs = Vec::new();
    fake.borrow_mut().getenv_mode = 0;
    {
        let mut query =
            deps_query(Some(&all), None, Some(&mut deps_getenv));
        deps_po_res("deps.first.second", crate::deps::first_run(&mut host, &mut query, &state1));
    }
    pi("deps.first.second-getenv-calls", fake.borrow().getenv_log.len() as i64);
    let state_file = deps_j(DEPS_FIX, b"state_file");
    deps_plain_fake(&fake, &state_file);
    {
        let mut query = deps_query(Some(&all), None, None);
        deps_po_res("deps.first.state-file", crate::deps::first_run(&mut host, &mut query, &state_file));
        deps_po_res("deps.first.state-under-file", crate::deps::first_run(&mut host, &mut query, &deps_j(&state_file, b"sub")));
    }
    let state_marker_dir = deps_j(DEPS_FIX, b"state_marker_dir");
    deps_mkdir_p_fake(&fake, &crate::deps::marker_path(&state_marker_dir));
    {
        let mut query = deps_query(Some(&all), None, None);
        deps_po_res("deps.first.marker-dir", crate::deps::first_run(&mut host, &mut query, &state_marker_dir));
        deps_po_res("deps.first.state-empty", crate::deps::first_run(&mut host, &mut query, b""));
    }
    pb("deps.first.empty-marker", deps_lookup(&fake, &deps_j(&scratch, b"deps-checked")).is_some());
    fake.borrow_mut()
        .entries
        .retain(|(key, _)| key != &deps_j(&scratch, b"deps-checked"));
    {
        let mut query = deps_query(Some(&all), None, None);
        deps_po_res("deps.first.state-dot", crate::deps::first_run(&mut host, &mut query, b"."));
    }
    pb("deps.first.dot-marker", deps_lookup(&fake, &deps_j(&scratch, b"deps-checked")).is_some());
    fake.borrow_mut()
        .entries
        .retain(|(key, _)| key != &deps_j(&scratch, b"deps-checked"));
    let state_raise = deps_j(DEPS_FIX, b"state_raise");
    fake.borrow_mut().getenv_raise =
        Some(deps_s(b"Failure(\"boom-getenv\")"));
    {
        let mut query =
            deps_query(Some(&all), None, Some(&mut deps_getenv));
        deps_po_res("deps.first.getenv-raise", crate::deps::first_run(&mut host, &mut query, &state_raise));
    }
    fake.borrow_mut().getenv_raise = None;
    deps_marker_state(&fake, "deps.first.getenv-raise", &state_raise);
    // run_install
    deps_setenv(&fake, b"PATH", b"/usr/bin:/bin");
    for (label, argv) in [
        ("deps.run.empty", Vec::new()),
        ("deps.run.true", vec![deps_s(b"/bin/true")]),
        ("deps.run.false", vec![deps_s(b"/bin/false")]),
        ("deps.run.exit42", vec![deps_s(b"/bin/sh"), deps_s(b"-c"), deps_s(b"exit 42")]),
        ("deps.run.signal", vec![deps_s(b"/bin/sh"), deps_s(b"-c"), deps_s(b"kill -TERM $$")]),
        ("deps.run.missing-abs", vec![deps_s(b"/nope/x")]),
        ("deps.run.missing-bare", vec![deps_s(b"nope-tool-xyz")]),
        ("deps.run.bare-true", vec![deps_s(b"true")]),
        ("deps.run.empty-prog", vec![deps_s(b"")]),
        ("deps.run.null-arg", vec![deps_s(b"/bin/true"), deps_s(b"a\x00b")]),
        ("deps.run.null-prog", vec![deps_s(b"/bin/tr\x00ue")]),
    ] {
        match crate::deps::run_install(&mut host, &argv) {
            Ok(code) => pi(label, code),
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
    }
    deps_setenv(&fake, b"PATH", &scratch);
    // gate
    let gate_missing = deps_j(DEPS_FIX, b"gate_missing");
    let gate_opt = deps_j(DEPS_FIX, b"gate_opt");
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-yes0", &gate_missing, &deps_j(DEPS_FIX, b"gstate1"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"yes"))], 7, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-yes7", &gate_missing, &deps_j(DEPS_FIX, b"gstate2"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"n"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-no", &gate_missing, &deps_j(DEPS_FIX, b"gstate3"), true, 1000, false);
    deps_gate_preset(&fake, Vec::new(), 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-eof", &gate_missing, &deps_j(DEPS_FIX, b"gstate4"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-noninteractive", &gate_missing, &deps_j(DEPS_FIX, b"gstate5"), false, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.later-required", &gate_missing, &deps_j(DEPS_FIX, b"gstate1"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.later-noninteractive", &gate_missing, &deps_j(DEPS_FIX, b"gstate1"), false, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-optional", &gate_opt, &deps_j(DEPS_FIX, b"gstate6"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.later-optional", &gate_opt, &deps_j(DEPS_FIX, b"gstate6"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-all", &all, &deps_j(DEPS_FIX, b"gstate7"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-no-manager", &deps_j(DEPS_FIX, b"mgr_none"), &deps_j(DEPS_FIX, b"gstate8"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-nosudo", &deps_j(DEPS_FIX, b"gate_nosudo"), &deps_j(DEPS_FIX, b"gstate9"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-root", &deps_j(DEPS_FIX, b"gate_nosudo"), &deps_j(DEPS_FIX, b"gstate10"), true, 0, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.first-brew", &deps_j(DEPS_FIX, b"gate_brew"), &deps_j(DEPS_FIX, b"gstate11"), true, 1000, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, Some(deps_j(DEPS_FIX, b"gate_fix")));
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.gate.install-fixes", &deps_j(DEPS_FIX, b"gate_fix"), &deps_j(DEPS_FIX, b"gstate_fix"), true, 1000, false);
    for label in ["deps.gate.count-first", "deps.gate.count-later"] {
        deps_gate_preset(&fake, Vec::new(), 0, None);
        fake.borrow_mut().getenv_log = Vec::new();
        let mut query = deps_query(
            Some(&gate_missing),
            None,
            Some(&mut deps_getenv),
        );
        match crate::deps::gate(
            &mut host,
            &mut query,
            &deps_j(DEPS_FIX, b"gstate12"),
            false,
            &mut deps_read,
            &mut deps_write,
            &mut deps_run_cmd,
            0,
        ) {
            Ok(result) => {
                p(label, &deps_check_str(result.exit_code, &result.message))
            }
            Err(e) => p(label, &deps_cat(&[b"err:", &e])),
        }
        pi(
            &format!("{}.getenv-calls", label),
            fake.borrow().getenv_log.len() as i64,
        );
    }
    // exceptions
    fake.borrow_mut().getenv_raise = Some(deps_s(b"Failure(\"boom\")"));
    fake.borrow_mut().getenv_mode = 0;
    deps_find(&mut host, &mut deps_getenv, "deps.exc.getenv", Some(&path12), None, b"curl", true);
    fake.borrow_mut().getenv_raise = None;
    deps_gate_preset(&fake, Vec::new(), 0, None);
    fake.borrow_mut().read_raise =
        Some(deps_s(b"Failure(\"boom-read\")"));
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.exc.gate-read", &gate_missing, &deps_j(DEPS_FIX, b"gstate13"), true, 0, false);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    fake.borrow_mut().run_raise = Some(deps_s(b"Failure(\"boom-run\")"));
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.exc.gate-run", &gate_missing, &deps_j(DEPS_FIX, b"gstate14"), true, 0, false);
    deps_gate_preset(&fake, Vec::new(), 0, None);
    fake.borrow_mut().write_raise =
        Some(deps_s(b"Failure(\"boom-write\")"));
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.exc.gate-write", &gate_missing, &deps_j(DEPS_FIX, b"gstate15"), true, 0, false);
    pi("deps.exc.gate-write.calls", fake.borrow().write_calls);
    deps_gate_preset(&fake, vec![Some(deps_s(b"y"))], 0, None);
    fake.borrow_mut().getenv_raise =
        Some(deps_s(b"Failure(\"boom-gate-getenv\")"));
    deps_gate_case(&fake, &mut host, &mut deps_getenv, &mut deps_read, &mut deps_write, &mut deps_run_cmd, "deps.exc.gate-getenv", &gate_missing, &deps_j(DEPS_FIX, b"gstate16"), true, 0, true);
    fake.borrow_mut().getenv_raise = None;
}

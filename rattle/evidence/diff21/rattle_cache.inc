// Fake FS + fake git mirroring the oracle's real git
// fixture (/tmp/xhj_rattle21_fix, reset by run_diff21.sh).
// Git stderr texts are the oracle probe's captured bytes
// for this fixture layout (diff21/probe21.out).
#[derive(Clone, Drop)]
struct FakeFs {
    dirs: Rc<RefCell<Vec<Vec<u8>>>>,
    files: Rc<RefCell<Vec<(Vec<u8>, Vec<u8>)>>>,
    origins: Rc<RefCell<Vec<(Vec<u8>, Vec<u8>)>>>,
    origin_gone: Rc<Cell<bool>>,
    reset_gone: Rc<Cell<bool>>,
}

fn fake_add_dir(fs: &FakeFs, path: &[u8]) {
    if !fs.dirs.borrow().contains(&Vec::from(path)) {
        fs.dirs.borrow_mut().push(Vec::from(path));
    }
}

fn fake_host(fs: &FakeFs) -> repository_cache::Host {
    let git_fs = fs.clone();
    let exists_fs = fs.clone();
    let is_dir_fs = fs.clone();
    let readdir_fs = fs.clone();
    let unlink_fs = fs.clone();
    let rmdir_fs = fs.clone();
    let mkdir_fs = fs.clone();
    repository_cache::Host {
        git: Rc::new(move |args: &[Vec<u8>]| {
            let arg = |i: usize| args.get(i).map(|v| v.as_slice()).unwrap_or(b"");
            if arg(0) == b"-C" && arg(2) == b"config" {
                let found = git_fs
                    .origins
                    .borrow()
                    .iter()
                    .find(|(path, _)| path.as_slice() == arg(1))
                    .map(|(_, remote)| remote.clone());
                return Ok(match found {
                    Some(remote) => {
                        let mut out = remote;
                        out.push(b'\n');
                        (0, out, Vec::new())
                    }
                    None => (1, Vec::new(), Vec::new()),
                });
            }
            if arg(0) == b"clone" {
                let mut branch: Option<Vec<u8>> = None;
                let mut i = 2;
                if arg(i) == b"--branch" {
                    branch = Some(args[i + 1].clone());
                    i += 2;
                }
                let remote = args[i].clone();
                let local = args[i + 1].clone();
                if remote == b"/tmp/xhj_rattle21_fix/nope" {
                    let mut err =
                        Vec::from(&b"fatal: repository '"[..]);
                    err.extend_from_slice(&remote);
                    err.extend_from_slice(b"' does not exist\n");
                    return Ok((128, Vec::new(), err));
                }
                if branch.as_deref() == Some(&b"nope"[..]) {
                    return Ok((
                        128,
                        Vec::new(),
                        Vec::from(
                            &b"fatal: Remote branch nope not found in upstream origin\n"[..],
                        ),
                    ));
                }
                fake_add_dir(&git_fs, &local);
                let mut git_dir = local.clone();
                git_dir.extend_from_slice(b"/.git");
                fake_add_dir(&git_fs, &git_dir);
                let content: &[u8] =
                    if branch.as_deref() == Some(&b"feature/x"[..]) {
                        b"feature\n"
                    } else if remote == b"/tmp/xhj_rattle21_fix/other" {
                        b"other\n"
                    } else {
                        b"v1\n"
                    };
                let mut file = local.clone();
                file.extend_from_slice(b"/f.txt");
                {
                    let mut files = git_fs.files.borrow_mut();
                    files.retain(|(path, _)| *path != file);
                    files.push((file, Vec::from(content)));
                }
                {
                    let mut origins = git_fs.origins.borrow_mut();
                    origins.retain(|(path, _)| *path != local);
                    origins.push((local, remote));
                }
                return Ok((0, Vec::new(), Vec::new()));
            }
            if arg(0) == b"-C" && arg(2) == b"fetch" {
                if git_fs.origin_gone.get() {
                    return Ok((
                        128,
                        Vec::new(),
                        Vec::from(&b"hatch-git: no repository at /tmp/xhj_rattle21_fix/origin\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n"[..]),
                    ));
                }
                return Ok((0, Vec::new(), Vec::new()));
            }
            if arg(0) == b"-C" && arg(2) == b"reset" {
                if git_fs.reset_gone.get() {
                    return Ok((
                        128,
                        Vec::new(),
                        Vec::from(&b"warning: ignoring dangling symref refs/remotes/origin/HEAD\nwarning: ignoring dangling symref refs/remotes/origin/HEAD\nfatal: ambiguous argument 'origin/HEAD': unknown revision or path not in the working tree.\nUse '--' to separate paths from revisions, like this:\n'git <command> [<revision>...] -- [<file>...]'\n"[..]),
                    ));
                }
                let remote = git_fs
                    .origins
                    .borrow()
                    .iter()
                    .find(|(path, _)| path.as_slice() == arg(1))
                    .map(|(_, remote)| remote.clone())
                    .unwrap_or_default();
                let content: &[u8] =
                    if remote == b"/tmp/xhj_rattle21_fix/other" {
                        b"other\n"
                    } else {
                        b"v1\n"
                    };
                let mut file = Vec::from(arg(1));
                file.extend_from_slice(b"/f.txt");
                let mut files = git_fs.files.borrow_mut();
                files.retain(|(path, _)| *path != file);
                files.push((file, Vec::from(content)));
                return Ok((0, Vec::new(), Vec::new()));
            }
            Ok((1, Vec::new(), Vec::from(&b"unexpected git args"[..])))
        }),
        exists: Rc::new(move |path: &[u8]| {
            exists_fs.dirs.borrow().contains(&Vec::from(path))
                || exists_fs
                    .files
                    .borrow()
                    .iter()
                    .any(|(p, _)| p.as_slice() == path)
        }),
        is_dir: Rc::new(move |path: &[u8]| {
            is_dir_fs.dirs.borrow().contains(&Vec::from(path))
        }),
        readdir: Rc::new(move |path: &[u8]| {
            let mut prefix = Vec::from(path);
            prefix.push(b'/');
            let mut names: Vec<Vec<u8>> = Vec::new();
            let mut collect = |full: &[u8]| {
                if full.len() > prefix.len()
                    && &full[..prefix.len()] == prefix.as_slice()
                {
                    let rest = &full[prefix.len()..];
                    if !rest.contains(&b'/') {
                        names.push(Vec::from(rest));
                    }
                }
            };
            for dir in readdir_fs.dirs.borrow().iter() {
                collect(dir);
            }
            for (file, _) in readdir_fs.files.borrow().iter() {
                collect(file);
            }
            Ok(names)
        }),
        unlink: Rc::new(move |path: &[u8]| {
            let mut files = unlink_fs.files.borrow_mut();
            let before = files.len();
            files.retain(|(p, _)| p.as_slice() != path);
            if files.len() == before {
                Err(Vec::from(&b"no such file"[..]))
            } else {
                Ok(())
            }
        }),
        rmdir: Rc::new(move |path: &[u8]| {
            rmdir_fs
                .dirs
                .borrow_mut()
                .retain(|p| p.as_slice() != path);
            Ok(())
        }),
        mkdir: Rc::new(move |path: &[u8]| {
            if mkdir_fs.dirs.borrow().contains(&Vec::from(path)) {
                Err(repository_cache::MkdirError::Exists)
            } else {
                mkdir_fs.dirs.borrow_mut().push(Vec::from(path));
                Ok(())
            }
        }),
    }
}

fn cache_ref(
    remote: &[u8],
    host: &[u8],
    segments: &[&[u8]],
) -> repository::Reference {
    let segments: Vec<Vec<u8>> =
        segments.iter().map(|s| Vec::from(*s)).collect();
    let mut path = Vec::new();
    for (i, segment) in segments.iter().enumerate() {
        if i > 0 {
            path.push(b'/');
        }
        path.extend_from_slice(segment);
    }
    let mut label = Vec::from(host);
    label.push(b'/');
    label.extend_from_slice(&path);
    repository::Reference {
        host: Vec::from(host),
        path,
        repo: segments[segments.len() - 1].clone(),
        segments,
        remote: Vec::from(remote),
        label,
        protocol: None,
    }
}

fn cache_run() {
    println!("day-ms {:.0}", repository_cache::DAY_MS);
    for error in [
        repository_cache::Error::InvalidBranch(Vec::from(&b"ib"[..])),
        repository_cache::Error::CloneFailed(Vec::from(&b"cf"[..])),
        repository_cache::Error::FetchFailed(Vec::from(&b"ff"[..])),
    ] {
        p("errmsg", &repository_cache::error_message(&error));
    }
    let fs = FakeFs {
        dirs: Rc::new(RefCell::new(vec![
            Vec::from(&b"/tmp/xhj_rattle21_fix"[..]),
            Vec::from(&b"/tmp/xhj_rattle21_fix/repos"[..]),
        ])),
        files: Rc::new(RefCell::new(Vec::new())),
        origins: Rc::new(RefCell::new(Vec::new())),
        origin_gone: Rc::new(Cell::new(false)),
        reset_gone: Rc::new(Cell::new(false)),
    };
    let host = fake_host(&fs);
    let cache = repository_cache::make_cache();
    let kv: Rc<RefCell<Vec<(Vec<u8>, Json)>>> =
        Rc::new(RefCell::new(Vec::new()));
    let kv_log: Rc<RefCell<Vec<String>>> = Rc::new(RefCell::new(Vec::new()));
    let now: Rc<Cell<f64>> = Rc::new(Cell::new(1_000_000.0));
    let repos: &[u8] = b"/tmp/xhj_rattle21_fix/repos";
    let origin: &[u8] = b"/tmp/xhj_rattle21_fix/origin";
    let reference = cache_ref(origin, b"example.com", &[b"a", b"b"]);
    let local: &[u8] = b"/tmp/xhj_rattle21_fix/repos/example.com/a/b";

    // step closure via macro-like inline fn is awkward with
    // many captures; use a struct-free repeated block helper
    // through a closure capturing clones.
    let step = {
        let fs = fs.clone();
        let host = host.clone();
        let cache = cache.clone();
        let kv = kv.clone();
        let kv_log = kv_log.clone();
        let now = now.clone();
        move |label: &str,
              branch: Option<&[u8]>,
              refresh: repository_cache::Refresh,
              reference: &repository::Reference| {
            kv_log.borrow_mut().clear();
            let kv_get_store = kv.clone();
            let kv_get_log = kv_log.clone();
            let mut kv_get = move |key: &[u8]| -> Option<Json> {
                kv_get_log
                    .borrow_mut()
                    .push(format!("get {}", hex(key)));
                kv_get_store
                    .borrow()
                    .iter()
                    .find(|(k, _)| k.as_slice() == key)
                    .map(|(_, v)| v.clone())
            };
            let kv_set_store = kv.clone();
            let kv_set_log = kv_log.clone();
            let mut kv_set = move |key: &[u8], value: Json| {
                kv_set_log.borrow_mut().push(format!(
                    "set {} {}",
                    hex(key),
                    hex(&json::to_string(&value))
                ));
                let mut store = kv_set_store.borrow_mut();
                store.retain(|(k, _)| k.as_slice() != key);
                store.insert(0, (Vec::from(key), value));
            };
            let now_cell = now.clone();
            let mut now_ms = move || now_cell.get();
            let result = repository_cache::ensure(
                &cache,
                &host,
                repos,
                &mut kv_get,
                &mut kv_set,
                branch,
                refresh,
                &mut now_ms,
                reference,
            );
            match result {
                Ok(outcome) => {
                    let mut file = outcome.local_path.clone();
                    file.extend_from_slice(b"/f.txt");
                    let content = fs
                        .files
                        .borrow()
                        .iter()
                        .find(|(path, _)| *path == file)
                        .map(|(_, content)| hex(content))
                        .unwrap_or_else(|| "-".to_string());
                    println!(
                        "{} ok {} {} content={}",
                        label,
                        match outcome.status {
                            repository_cache::Status::Cloned => "cloned",
                            repository_cache::Status::Refreshed => "refreshed",
                            repository_cache::Status::Cached => "cached",
                        },
                        hex(&outcome.local_path),
                        content
                    );
                }
                Err(repository_cache::EnsureError::Cache(error)) => {
                    println!(
                        "{} err {} {}",
                        label,
                        match error {
                            repository_cache::Error::InvalidBranch(_) => {
                                "invalid-branch"
                            }
                            repository_cache::Error::CloneFailed(_) => {
                                "clone-failed"
                            }
                            repository_cache::Error::FetchFailed(_) => {
                                "fetch-failed"
                            }
                        },
                        hex(&repository_cache::error_message(&error))
                    );
                }
                Err(repository_cache::EnsureError::Host(message)) => {
                    println!("{} host-err {}", label, hex(&message));
                }
            }
            for line in kv_log.borrow().iter() {
                println!("{} kv {}", label, line);
            }
        }
    };
    use repository_cache::Refresh::{Daily, Forced, Never};
    step("c-invalid", Some(b"-x"), Daily, &reference);
    println!(
        "c-invalid exists={}",
        fs.dirs.borrow().contains(&Vec::from(local))
    );
    step("c-clone", None, Daily, &reference);
    now.set(1_001_000.0);
    step("c-cached", None, Daily, &reference);
    now.set(1_000_000.0 + repository_cache::DAY_MS);
    step("c-due-exact", None, Daily, &reference);
    now.set(now.get() + repository_cache::DAY_MS - 1.0);
    step("c-notdue", None, Daily, &reference);
    step("c-never", None, Never, &reference);
    now.set(2_000_000.0);
    step("c-forced", None, Forced, &reference);
    step("c-branch", Some(b"feature/x"), Daily, &reference);
    step("c-branch-cached", Some(b"feature/x"), Daily, &reference);
    let mut key = Vec::from(&b"repository-cache:"[..]);
    key.extend_from_slice(local);
    let set_kv = |value: Json| {
        let mut store = kv.borrow_mut();
        store.retain(|(k, _)| *k != key);
        store.insert(0, (key.clone(), value));
    };
    now.set(10_000_000.0);
    set_kv(Json::Object(vec![(
        Vec::from(&b"refreshedAt"[..]),
        Json::Number(Vec::from(&b"0"[..])),
    )]));
    step("c-legacy", None, Daily, &reference);
    set_kv(Json::Object(vec![(
        Vec::from(&b"attemptedAt"[..]),
        Json::String(Vec::from(&b"0"[..])),
    )]));
    step("c-kv-string", None, Daily, &reference);
    set_kv(Json::Object(vec![(
        Vec::from(&b"attemptedAt"[..]),
        Json::Number(Vec::from(&b"abc"[..])),
    )]));
    step("c-kv-nan-text", None, Daily, &reference);
    set_kv(Json::Object(vec![(
        Vec::from(&b"attemptedAt"[..]),
        Json::Number(Vec::from(&b"1e3"[..])),
    )]));
    step("c-kv-exp", None, Daily, &reference);
    set_kv(Json::Object(vec![(
        Vec::from(&b"attemptedAt"[..]),
        Json::Number(Vec::from(&b"99999999999"[..])),
    )]));
    step("c-kv-future", None, Daily, &reference);
    set_kv(Json::String(Vec::from(&b"junk"[..])));
    step("c-kv-nonobject", None, Daily, &reference);
    now.set(1_234_567.5);
    step("c-round-half", None, Forced, &reference);
    now.set(1_234_568.5);
    step("c-round-half2", None, Forced, &reference);
    let other = cache_ref(
        b"/tmp/xhj_rattle21_fix/other",
        b"example.com",
        &[b"a", b"b"],
    );
    now.set(20_000_000.0);
    step("c-mismatch", None, Daily, &other);
    step("c-mismatch-back", None, Daily, &reference);
    let missing = cache_ref(
        b"/tmp/xhj_rattle21_fix/nope",
        b"example.com",
        &[b"x", b"y"],
    );
    step("c-clone-fail", None, Daily, &missing);
    println!(
        "c-clone-fail exists={} parent={}",
        fs.dirs
            .borrow()
            .contains(&Vec::from(&b"/tmp/xhj_rattle21_fix/repos/example.com/x/y"[..])),
        fs.dirs
            .borrow()
            .contains(&Vec::from(&b"/tmp/xhj_rattle21_fix/repos/example.com/x"[..]))
    );
    fake_add_dir(&fs, b"/tmp/xhj_rattle21_fix/repos/example.com/s/t");
    fake_add_dir(&fs, b"/tmp/xhj_rattle21_fix/repos/example.com/s/t/sub");
    fs.files.borrow_mut().push((
        Vec::from(&b"/tmp/xhj_rattle21_fix/repos/example.com/s/t/sub/keep.txt"[..]),
        Vec::from(&b"keep"[..]),
    ));
    let missing2 = cache_ref(
        b"/tmp/xhj_rattle21_fix/nope",
        b"example.com",
        &[b"s", b"t"],
    );
    step("c-clone-fail-stale", None, Daily, &missing2);
    println!(
        "c-clone-fail-stale exists={}",
        fs.dirs
            .borrow()
            .contains(&Vec::from(&b"/tmp/xhj_rattle21_fix/repos/example.com/s/t"[..]))
    );
    fake_add_dir(&fs, b"/tmp/xhj_rattle21_fix/repos/example.com/g/h");
    fs.files.borrow_mut().push((
        Vec::from(&b"/tmp/xhj_rattle21_fix/repos/example.com/g/h/.git"[..]),
        Vec::from(&b"gitdir: /nowhere\n"[..]),
    ));
    let gf = cache_ref(origin, b"example.com", &[b"g", b"h"]);
    step("c-gitfile", None, Daily, &gf);
    fs.origin_gone.set(true);
    now.set(30_000_000.0);
    step("c-fetch-fail", None, Forced, &reference);
    fs.origin_gone.set(false);
    step("c-fetch-back", None, Forced, &reference);
    fs.reset_gone.set(true);
    step("c-reset-fail", None, Forced, &reference);
    fs.reset_gone.set(false);
    step("c-reset-back", None, Forced, &reference);
    step("c-branch-missing", Some(b"nope"), Daily, &reference);
}

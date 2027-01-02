fn repo_show(label: &str, reference: &Option<repository::Reference>) {
    match reference {
        None => println!("{} None", label),
        Some(r) => println!(
            "{} host={} path={} seg={} repo={} remote={} label={} proto={} remote?={} file?={} id={}",
            label,
            hex(&r.host),
            hex(&r.path),
            r.segments.iter().map(|s| hex(s)).collect::<Vec<_>>().join(","),
            hex(&r.repo),
            hex(&r.remote),
            hex(&r.label),
            match &r.protocol {
                None => "-".to_string(),
                Some(s) => hex(s),
            },
            repository::is_remote(r),
            repository::is_file(r),
            hex(&repository::cache_identity(r))
        ),
    }
}

fn repo_run() {
    let base: Rc<RefCell<Option<Vec<u8>>>> =
        Rc::new(RefCell::new(Some(Vec::new())));
    let getenv_base = base.clone();
    let mut getenv = move |name: &[u8]| -> Option<Vec<u8>> {
        assert_eq!(name, b"OPENCODE_REPO_CLONE_GITHUB_BASE_URL");
        getenv_base.borrow().clone()
    };
    let inputs: Vec<&[u8]> = vec![
        b"", b"   ", b"owner/repo", b"owner/repo.git", b" owner / repo ",
        b"github:owner/repo", b"github:owner", b"github:a/b/c",
        b"github:ow ner/repo", b"github:owner/re po", b"git+owner/repo",
        b"owner/repo#frag", b"owner/repo/", b"owner/repo///", b"owner",
        b"a/b/c", b"github.com/owner/repo", b"example.com/a/b/c",
        b"localhost/a/b", b"example.com:8080/a/b", b"-bad.com/a/b",
        b"exa mple.com/a/b", b"example.com/../b", b"example.com/./b",
        b"example.com/a:b", b"example.com/a\\b", b"EXAMPLE.COM/Owner/Repo",
        b"git@github.com:owner/repo.git", b"git@example.com:a/b/c",
        b"example.com:a/b", b"user@host.xz:path/to/repo.git/",
        b"a/b:c/d", b":a/b", b"host:", b"ho st:a/b", b"@host:a/b",
        b"https://github.com/owner/repo", b"https://github.com/owner/repo.git",
        b"https://example.com/a/b", b"http://user:pass@example.com/a/b.git",
        b"ssh://git@example.com/a/b", b"git://example.com/a/b",
        b"https://EXAMPLE.com/A/B", b"https://example.com",
        b"https://example.com/", b"https://example.com/a",
        b"https://exa%6dple.com/a%20b/c%2Fd", b"https://example.com/%2e%2e/b",
        b"file:///tmp/repo", b"file://host/tmp/repo", b"file:relative/path",
        b"file:/", b"file://", b"file:///C:/repos/x.git",
        b"file:///tmp/a%20b/c%5Cd", b"FILE:///tmp/repo",
        b"ftp://example.com/a/b", b"https://github.com/owner/repo#x",
        b"git+https://example.com/a/b", b"owner/repo.git.git",
        b".git", b"a/.git", b"github:.git/x", b"github:x/.git",
        b"https://github.com/a/b/c", b"https://github.com/a",
        b"owner//repo", b"//owner/repo", b"owner/repo/.git",
    ];
    for (i, input) in inputs.iter().enumerate() {
        repo_show(
            &format!("parse{}", i),
            &repository::parse(&mut getenv, input),
        );
    }
    for (i, value) in [
        &b"https://mirror.example/gh"[..],
        b"https://mirror.example/gh/",
        b"x",
    ]
    .iter()
    .enumerate()
    {
        *base.borrow_mut() = Some(Vec::from(*value));
        repo_show(
            &format!("ghbase{}", i),
            &repository::parse(&mut getenv, b"owner/repo"),
        );
        repo_show(
            &format!("ghbase-url{}", i),
            &repository::parse(&mut getenv, b"https://github.com/owner/repo"),
        );
    }
    *base.borrow_mut() = Some(Vec::new());
    for (i, input) in [
        &b"owner/repo"[..],
        b"file:///tmp/x",
        b"nope",
        b"",
        b"a/b/c",
    ]
    .iter()
    .enumerate()
    {
        match repository::parse_remote(&mut getenv, input) {
            Ok(r) => repo_show(&format!("remote{}", i), &Some(r)),
            Err(repository::Error::InvalidReference(a, b)) => {
                println!("remote{} invalid {} {}", i, hex(&a), hex(&b))
            }
            Err(repository::Error::UnsupportedLocal(a, b)) => {
                println!("remote{} local {} {}", i, hex(&a), hex(&b))
            }
            Err(repository::Error::InvalidBranch(a, b)) => {
                println!("remote{} branch {} {}", i, hex(&a), hex(&b))
            }
        }
    }
    for (i, branch) in [
        &b"main"[..],
        b"feature/x-1.2_y",
        b"",
        b"-x",
        b"a..b",
        b"a b",
        b"a:b",
        b"a\\b",
        b"a~b",
        b".",
        b"..",
        b"a.",
        b"/a",
        b"a/",
        b"a//b",
        b"caf\xc3\xa9",
        b"a\x7fb",
    ]
    .iter()
    .enumerate()
    {
        match repository::validate_branch(branch) {
            Ok(()) => println!("branch{} ok", i),
            Err(repository::Error::InvalidBranch(a, b)) => {
                println!("branch{} err {} {}", i, hex(&a), hex(&b))
            }
            Err(_) => println!("branch{} other-err", i),
        }
    }
    let all_bytes: Vec<u8> = (0..=255u8).collect();
    p("encode-all", &repository::encode_uri_component(&all_bytes));
    let refs = [
        repository::parse(&mut getenv, b"owner/repo"),
        repository::parse(&mut getenv, b"example.com:8080/a/b"),
        repository::parse(&mut getenv, b"file:///tmp/repo"),
    ];
    for (i, r) in refs.iter().enumerate() {
        match r {
            None => println!("cache{} None", i),
            Some(r) => {
                for (j, branch) in [
                    None,
                    Some(&b""[..]),
                    Some(b"main"),
                    Some(b"feature/x y"),
                ]
                .iter()
                .enumerate()
                {
                    p(
                        &format!("cache{}-{}", i, j),
                        &repository::cache_path(b"/repos", r, *branch),
                    );
                }
                p(
                    &format!("cache{}-root", i),
                    &repository::cache_path(b"", r, None),
                );
                p(
                    &format!("cache{}-slash", i),
                    &repository::cache_path(b"/repos/", r, None),
                );
            }
        }
    }
    let a = repository::parse(&mut getenv, b"owner/repo");
    let b = repository::parse(&mut getenv, b"https://github.com/owner/repo.git");
    let c = repository::parse(&mut getenv, b"owner/other");
    let d = repository::parse(&mut getenv, b"example.com/owner/repo");
    let same = |x: &Option<repository::Reference>,
                y: &Option<repository::Reference>| match (x, y) {
        (Some(x), Some(y)) => repository::same(x, y),
        _ => false,
    };
    println!("same {} {} {}", same(&a, &b), same(&a, &c), same(&a, &d));
}

// Differential scenario: file_access (slice 25).
// Mirror of file_access_oracle.inc, line for line.
// Assumes main declares pub mod file_access and
// pub mod filename_util (which it needs) and provides
// p/pi/pb/hex. The fake host mirrors the oracle side:
// type_following/exists are the same scripted fakes with
// the same call log strings; the FsHost tables below
// reproduce lstat/realpath/readlink answers for the
// oracle's real /tmp/fa-diff25 fixture tree (dirs,
// files, symlink escape/chain/dangling/loop, including
// through-link existing paths), plus "/" and "/tmp",
// with every other path answering Ok(None) -- the
// oracle's caught Unix_error.

use std::cell::RefCell;
use std::rc::Rc;

use crate::file_access::{
    always, contains, dirname, external_boundary,
    external_directory_request, is_absolute, join, key, normalize_absolute,
    parent, project_root, real_prefix, real_prefix_depth, relative, resolve,
    resolve_lexical, resolve_path, split, windows_path, Context,
    ExternalDirectory, FsHost, Kind, StatKind, Target,
};

#[derive(Drop)]
struct FaFake {
    log: Vec<Vec<u8>>,
    markers: Vec<Vec<u8>>,
    type_result: Option<Kind>,
    raise_type: Option<Vec<u8>>,
    raise_exists: Option<Vec<u8>>,
}

type FaFakeRc = Rc<RefCell<FaFake>>;

fn fa_new_fake() -> FaFakeRc {
    Rc::new(RefCell::new(FaFake {
        log: Vec::new(),
        markers: Vec::new(),
        type_result: None,
        raise_type: None,
        raise_exists: None,
    }))
}

fn fa_reset(
    fake: &FaFakeRc,
    markers: Vec<Vec<u8>>,
    type_result: Option<Kind>,
    raise_type: Option<Vec<u8>>,
    raise_exists: Option<Vec<u8>>,
) {
    let mut inner = fake.borrow_mut();
    inner.log = Vec::new();
    inner.markers = markers;
    inner.type_result = type_result;
    inner.raise_type = raise_type;
    inner.raise_exists = raise_exists;
}

fn fa_flush(fake: &FaFakeRc, label: &str) {
    let entries: Vec<Vec<u8>> = fake.borrow_mut().log.drain(..).collect();
    for entry in &entries {
        p(&format!("{}.log", label), entry);
    }
}

fn fa_opt(value: &Option<Vec<u8>>) -> Vec<u8> {
    match value {
        None => Vec::from(b"none" as &[u8]),
        Some(s) => {
            let mut out = Vec::from(b"some:" as &[u8]);
            out.extend_from_slice(s);
            out
        }
    }
}

fn fa_show_list(label: &str, xs: &[Vec<u8>]) {
    pi(&format!("{}.len", label), xs.len() as i64);
    for s in xs {
        p(&format!("{}.item", label), s);
    }
}

fn fa_show_ext(label: &str, e: &ExternalDirectory) {
    p(&format!("{}.action", label), &e.action);
    p(&format!("{}.directory", label), &e.directory);
    p(&format!("{}.resource", label), &e.resource);
    p(&format!("{}.save", label), &fa_opt(&e.save));
}

fn fa_show_target(label: &str, t: &Target) {
    p(&format!("{}.absolute", label), &t.absolute);
    p(&format!("{}.resource", label), &t.resource);
    let mut meta = t.environment_id.clone();
    meta.push(b'|');
    meta.extend_from_slice(&fa_opt(&t.machine));
    p(&format!("{}.meta", label), &meta);
    match &t.external_directory {
        None => p(&format!("{}.external", label), b"none"),
        Some(e) => fa_show_ext(&format!("{}.external", label), e),
    }
}

// Fake Unix probes for the oracle fixture tree.
fn fa_lstat(path: &[u8]) -> Option<StatKind> {
    match path {
        b"/" => Some(StatKind::Directory),
        b"/tmp" => Some(StatKind::Directory),
        b"/tmp/fa-diff25" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/proj" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/proj/sub" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/outside" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/outside/deep" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/proj/file.txt" => Some(StatKind::File),
        b"/tmp/fa-diff25/outside/out.txt" => Some(StatKind::File),
        b"/tmp/fa-diff25/proj/link_out" => Some(StatKind::Link),
        b"/tmp/fa-diff25/out_link" => Some(StatKind::Link),
        b"/tmp/fa-diff25/proj/dangling" => Some(StatKind::Link),
        b"/tmp/fa-diff25/proj/dangling_rel" => Some(StatKind::Link),
        b"/tmp/fa-diff25/loop1" => Some(StatKind::Link),
        b"/tmp/fa-diff25/loop2" => Some(StatKind::Link),
        b"/tmp/fa-diff25/selfloop" => Some(StatKind::Link),
        b"/tmp/fa-diff25/proj/chain" => Some(StatKind::Link),
        b"/tmp/fa-diff25/proj/file_link" => Some(StatKind::Link),
        // Existing paths through a symlink component:
        // lstat resolves intermediate links.
        b"/tmp/fa-diff25/proj/link_out/out.txt" => Some(StatKind::File),
        b"/tmp/fa-diff25/proj/link_out/deep" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/out_link/sub" => Some(StatKind::Directory),
        b"/tmp/fa-diff25/proj/chain/deep" => Some(StatKind::Directory),
        _ => None,
    }
}

fn fa_realpath(path: &[u8]) -> Option<Vec<u8>> {
    match path {
        b"/" => Some(Vec::from(b"/" as &[u8])),
        b"/tmp" => Some(Vec::from(b"/tmp" as &[u8])),
        b"/tmp/fa-diff25" => Some(Vec::from(b"/tmp/fa-diff25" as &[u8])),
        b"/tmp/fa-diff25/proj" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/sub" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj/sub" as &[u8]))
        }
        b"/tmp/fa-diff25/outside" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside" as &[u8]))
        }
        b"/tmp/fa-diff25/outside/deep" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside/deep" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/file.txt" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj/file.txt" as &[u8]))
        }
        b"/tmp/fa-diff25/outside/out.txt" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside/out.txt" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/link_out" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside" as &[u8]))
        }
        b"/tmp/fa-diff25/out_link" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/chain" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/file_link" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj/file.txt" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/link_out/out.txt" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside/out.txt" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/link_out/deep" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside/deep" as &[u8]))
        }
        b"/tmp/fa-diff25/out_link/sub" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj/sub" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/chain/deep" => {
            Some(Vec::from(b"/tmp/fa-diff25/outside/deep" as &[u8]))
        }
        // dangling / dangling_rel / loop1 / loop2 /
        // selfloop: realpath fails (Unix_error).
        _ => None,
    }
}

fn fa_readlink(path: &[u8]) -> Option<Vec<u8>> {
    match path {
        b"/tmp/fa-diff25/proj/link_out" => {
            Some(Vec::from(b"../outside" as &[u8]))
        }
        b"/tmp/fa-diff25/out_link" => {
            Some(Vec::from(b"/tmp/fa-diff25/proj" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/dangling" => {
            Some(Vec::from(b"/tmp/fa-diff25/nope-target" as &[u8]))
        }
        b"/tmp/fa-diff25/proj/dangling_rel" => {
            Some(Vec::from(b"../gone/x" as &[u8]))
        }
        b"/tmp/fa-diff25/loop1" => Some(Vec::from(b"loop2" as &[u8])),
        b"/tmp/fa-diff25/loop2" => Some(Vec::from(b"loop1" as &[u8])),
        b"/tmp/fa-diff25/selfloop" => Some(Vec::from(b"selfloop" as &[u8])),
        b"/tmp/fa-diff25/proj/chain" => Some(Vec::from(b"link_out" as &[u8])),
        b"/tmp/fa-diff25/proj/file_link" => {
            Some(Vec::from(b"file.txt" as &[u8]))
        }
        _ => None,
    }
}

fn fa_fs_host() -> FsHost {
    FsHost {
        lstat: Rc::new(|path: &[u8]| Ok(fa_lstat(path))),
        realpath: Rc::new(|path: &[u8]| Ok(fa_realpath(path))),
        readlink: Rc::new(|path: &[u8]| Ok(fa_readlink(path))),
    }
}

fn fa_ctx(
    fake: &FaFakeRc,
    ready: bool,
    directory: &[u8],
    project_directory: &[u8],
) -> Context {
    let type_fake = fake.clone();
    let exists_fake = fake.clone();
    Context {
        directory: Vec::from(directory),
        project_directory: Vec::from(project_directory),
        home: Vec::from(b"/fa-home-xyz/u" as &[u8]),
        environment_id: Vec::from(b"env1" as &[u8]),
        type_following: Rc::new(move |path: &[u8]| {
            let mut inner = type_fake.borrow_mut();
            let mut entry = Vec::from(b"type " as &[u8]);
            entry.extend_from_slice(path);
            inner.log.push(entry);
            match &inner.raise_type {
                Some(m) => Err(m.clone()),
                None => Ok(inner.type_result),
            }
        }),
        exists: Rc::new(move |path: &[u8]| {
            let mut inner = exists_fake.borrow_mut();
            let mut entry = Vec::from(b"exists " as &[u8]);
            entry.extend_from_slice(path);
            inner.log.push(entry);
            match &inner.raise_exists {
                Some(m) => Err(m.clone()),
                None => Ok(inner.markers.iter().any(|m| m.as_slice() == path)),
            }
        }),
        ready,
        fs: fa_fs_host(),
    }
}

fn fa_target(
    absolute: &[u8],
    machine: Option<Vec<u8>>,
    extd: Option<ExternalDirectory>,
) -> Target {
    Target {
        absolute: Vec::from(absolute),
        resource: Vec::from(b"r" as &[u8]),
        external_directory: extd,
        environment_id: Vec::from(b"env9" as &[u8]),
        machine,
    }
}

fn fa_ext(
    action: &[u8],
    save: Option<Vec<u8>>,
    resource: &[u8],
) -> ExternalDirectory {
    ExternalDirectory {
        action: Vec::from(action),
        directory: Vec::from(b"/d" as &[u8]),
        resource: Vec::from(resource),
        save,
    }
}

fn fa_some(bytes: &[u8]) -> Option<Vec<u8>> {
    Some(Vec::from(bytes))
}

fn fa_failure(label: &str, message: &[u8]) {
    let mut out = Vec::from(b"failure:" as &[u8]);
    out.extend_from_slice(message);
    p(label, &out);
}

fn file_access_run() {
    let fake = fa_new_fake();
    let base: &[u8] = &b"/tmp/fa-diff25"[..];
    let proj: &[u8] = &b"/tmp/fa-diff25/proj"[..];
    // lexical helpers
    for s in [
        &b""[..],
        &b"/"[..],
        &b"a//b/"[..],
        &b"."[..],
        &b"/a/./b"[..],
    ] {
        fa_show_list("fa.split", &split(s));
    }
    for s in [
        &b""[..],
        &b"a/b"[..],
        &b"//a///b//"[..],
        &b"/a/./b/../c"[..],
        &b"/../.."[..],
        &b"/a/../../b"[..],
        &b"/.../..a/a.."[..],
        &b"/a\\b/c"[..],
        &b"a/./../b"[..],
        &b"/\x00x/y"[..],
    ] {
        p("fa.normalize", &normalize_absolute(s));
    }
    for s in [&b""[..], &b"/"[..], &b"a"[..], &b"\\a"[..]] {
        pb("fa.is_absolute", is_absolute(s));
    }
    for (d, i) in [
        (&b"/a/b"[..], &b"c"[..]),
        (&b"/a/b"[..], &b"/c"[..]),
        (&b"a/b"[..], &b"c"[..]),
        (&b""[..], &b"c"[..]),
        (&b"/a/b"[..], &b""[..]),
        (&b"/a/b"[..], &b".."[..]),
        (&b"/"[..], &b"a"[..]),
        (&b"/a"[..], &b"//b//c"[..]),
    ] {
        p("fa.lexical", &resolve_lexical(d, i));
    }
    for s in [
        &b""[..],
        &b"a"[..],
        &b"a/b"[..],
        &b"/"[..],
        &b"/a/"[..],
        &b"/a/b/../c"[..],
    ] {
        p("fa.dirname", &dirname(s));
    }
    for (d, n) in [
        (&b"/a"[..], &b"b"[..]),
        (&b"/a"[..], &b""[..]),
        (&b""[..], &b"b"[..]),
        (&b"/a"[..], &b"/b"[..]),
        (&b"/a"[..], &b".."[..]),
        (&b"/"[..], &b"*"[..]),
        (&b""[..], &b"*"[..]),
        (&b"/a/b"[..], &b"../c"[..]),
    ] {
        p("fa.join", &join(d, n));
    }
    for (a, b) in [
        (&b"/a/b"[..], &b"/a/b"[..]),
        (&b"/a/b"[..], &b"/a/b/c"[..]),
        (&b"/a/b/c"[..], &b"/a"[..]),
        (&b"/a/b"[..], &b"/c/d"[..]),
        (&b"/"[..], &b"/a"[..]),
        (&b"/a"[..], &b"/"[..]),
        (&b"/a/bc"[..], &b"/a/b"[..]),
        (&b"/A/b"[..], &b"/a/b"[..]),
    ] {
        p("fa.relative", &relative(a, b));
    }
    for (a, b) in [
        (&b"/a/b"[..], &b"/a/b"[..]),
        (&b"/a/b"[..], &b"/a/b/c"[..]),
        (&b"/a/b"[..], &b"/a/bc"[..]),
        (&b"/a"[..], &b"/a/.."[..]),
        (&b"/"[..], &b"/a"[..]),
        (&b"/a"[..], &b"/"[..]),
        (&b"/a"[..], &b"/a/..foo"[..]),
        (&b"/A"[..], &b"/a/b"[..]),
        (&b""[..], &b"/a"[..]),
        (&b"/a"[..], &b""[..]),
    ] {
        pb("fa.contains", contains(a, b));
    }
    for s in [
        &b"/cygdrive/c/foo"[..],
        &b"/cygdrive/c"[..],
        &b"/cygdrive/C:/foo"[..],
        &b"/cygdrive/c:\\foo"[..],
        &b"/cygdrive/cc/foo"[..],
        &b"/cygdrive/1/foo"[..],
        &b"/cygdrive/"[..],
        &b"/cygdrive/c:"[..],
        &b"/cygdrive/c:x"[..],
        &b"/mnt/d/x"[..],
        &b"/mnt/dd/x"[..],
        &b"/c/x"[..],
        &b"/c"[..],
        &b"/c:"[..],
        &b"/c:\\x"[..],
        &b"/cc/x"[..],
        &b"/"[..],
        &b"c:/x"[..],
        &b"/CYGDRIVE/c/x"[..],
        &b"/z"[..],
    ] {
        p("fa.windows", &windows_path(true, s));
    }
    for s in [&b"/cygdrive/c/foo"[..], &b"/c/x"[..]] {
        p("fa.windows_nowin", &windows_path(false, s));
    }
    for (win32, home, dir, input) in [
        (false, &b"/home/u"[..], &b"/work"[..], &b"~"[..]),
        (false, &b"/home/u"[..], &b"/work"[..], &b"~/x"[..]),
        (false, &b"/home/u"[..], &b"/work"[..], &b"~/../x"[..]),
        (false, &b"relhome"[..], &b"/work"[..], &b"~"[..]),
        (false, &b"relhome"[..], &b"/work"[..], &b"~/x"[..]),
        (false, &b""[..], &b"/work"[..], &b"~"[..]),
        (false, &b""[..], &b"/work"[..], &b"~/x"[..]),
        (false, &b"/home/u"[..], &b"/work"[..], &b"~user/x"[..]),
        (false, &b"/home/u"[..], &b"/work"[..], &b"~\\x"[..]),
        (true, &b"/home/u"[..], &b"/work"[..], &b"~\\x"[..]),
        (true, &b"/home/u"[..], &b"/work"[..], &b"/cygdrive/c/foo"[..]),
        (true, &b"/home/u"[..], &b"/work"[..], &b"/c/foo"[..]),
        (false, &b"/home/u"[..], &b"/work"[..], &b""[..]),
        (true, &b"C:/Users/u"[..], &b"/work"[..], &b"~/x"[..]),
    ] {
        p("fa.resolve_path", &resolve_path(win32, home, dir, input));
    }
    // external_directory_request / key / always / parent
    let show_req = |label: &str, targets: &[Target]| {
        match external_directory_request(targets) {
            None => p(label, b"none"),
            Some(req) => {
                let mut action_resources = req.action.clone();
                for resource in &req.resources {
                    action_resources.push(b'|');
                    action_resources.extend_from_slice(resource);
                }
                p(
                    &format!("{}.action_resources", label),
                    &action_resources,
                );
                let save = match &req.save {
                    None => Vec::from(b"none" as &[u8]),
                    Some(xs) => {
                        let mut out = Vec::from(b"some:" as &[u8]);
                        for (i, x) in xs.iter().enumerate() {
                            if i > 0 {
                                out.push(b'|');
                            }
                            out.extend_from_slice(x);
                        }
                        out
                    }
                };
                p(&format!("{}.save", label), &save);
            }
        }
    };
    show_req("fa.req_empty", &[]);
    show_req("fa.req_noext", &[fa_target(b"/a/b/c", None, None)]);
    show_req(
        "fa.req_one_save",
        &[fa_target(
            b"/a/b/c",
            None,
            Some(fa_ext(b"external_directory", fa_some(b"/s/*"), b"/r/*")),
        )],
    );
    show_req(
        "fa.req_one_nosave",
        &[fa_target(
            b"/a/b/c",
            None,
            Some(fa_ext(b"external_directory", None, b"/r")),
        )],
    );
    show_req(
        "fa.req_dup_first_save",
        &[
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(
                    b"external_directory",
                    fa_some(b"/first/*"),
                    b"/r/*",
                )),
            ),
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(b"external_directory", None, b"/r/*")),
            ),
        ],
    );
    show_req(
        "fa.req_dup_first_nosave",
        &[
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(b"external_directory", None, b"/r/*")),
            ),
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(
                    b"external_directory",
                    fa_some(b"/second/*"),
                    b"/r/*",
                )),
            ),
        ],
    );
    show_req(
        "fa.req_mixed",
        &[
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(b"external_directory", fa_some(b"/a/*"), b"/a/*")),
            ),
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(b"external_directory", None, b"/b")),
            ),
            fa_target(
                b"/a/b/c",
                None,
                Some(fa_ext(b"external_directory", fa_some(b"/c/*"), b"/c/*")),
            ),
        ],
    );
    show_req(
        "fa.req_bogus_empty_save",
        &[fa_target(
            b"/a/b/c",
            None,
            Some(fa_ext(b"bogus", fa_some(b""), b"/r")),
        )],
    );
    p("fa.key", &key(b"env1", b"/a/b"));
    p("fa.key", &key(b"", b"/a"));
    p("fa.key", &key(b"a:b", b"/x"));
    p("fa.key", &key(b"\xc3\xa9\xe2\x82\xac", b"/x"));
    p("fa.key", &key(b"e", b""));
    p("fa.always", &always(&fa_target(b"/a/b/c", None, None)));
    p(
        "fa.always",
        &always(&fa_target(b"/a/b/c", fa_some(b"m1"), None)),
    );
    p(
        "fa.always",
        &always(&fa_target(b"/a/b/c", fa_some(b""), None)),
    );
    for absolute in [
        b"/a/b/c" as &[u8],
        b"/",
        b"a/b",
        b"",
        b"/a/../b/c/",
    ] {
        let (d, e) = parent(&fa_target(absolute, None, None));
        let mut out = d;
        out.push(b'|');
        out.extend_from_slice(&e);
        p("fa.parent", &out);
    }
    // project_root
    let pr = |label: &str, dir: &[u8], markers: Vec<Vec<u8>>| {
        fa_reset(&fake, markers, None, None, None);
        let ctx = fa_ctx(&fake, true, proj, proj);
        match project_root(&ctx.exists, dir) {
            Ok(found) => p(label, &fa_opt(&found)),
            Err(m) => fa_failure(label, &m),
        }
        fa_flush(&fake, label);
    };
    pr("fa.pr_git_self", b"/a/b/c", vec![Vec::from(b"/a/b/c/.git" as &[u8])]);
    pr("fa.pr_hg_ancestor", b"/a/b/c", vec![Vec::from(b"/a/.hg" as &[u8])]);
    pr("fa.pr_none", b"/a/b", Vec::new());
    pr("fa.pr_root_marker", b"/a", vec![Vec::from(b"/.git" as &[u8])]);
    pr("fa.pr_relative", b"a/b", vec![Vec::from(b"/a/.git" as &[u8])]);
    fa_reset(&fake, Vec::new(), None, None, fa_some(b"boom-exists"));
    {
        let ctx = fa_ctx(&fake, true, proj, proj);
        match project_root(&ctx.exists, b"/a/b") {
            Ok(found) => p("fa.pr_raise", &fa_opt(&found)),
            Err(m) => fa_failure("fa.pr_raise", &m),
        }
    }
    fa_flush(&fake, "fa.pr_raise");
    // external_boundary
    let eb = |label: &str,
              ready: bool,
              markers: Vec<Vec<u8>>,
              type_result: Option<Kind>,
              raise_type: Option<Vec<u8>>,
              raise_exists: Option<Vec<u8>>,
              absolute: &[u8],
              kind: Option<Kind>| {
        fa_reset(&fake, markers, type_result, raise_type, raise_exists);
        let ctx = fa_ctx(&fake, ready, proj, proj);
        match external_boundary(&ctx, absolute, kind) {
            Ok(e) => fa_show_ext(label, &e),
            Err(m) => fa_failure(label, &m),
        }
        fa_flush(&fake, label);
    };
    eb(
        "fa.eb_kind_dir",
        true,
        vec![Vec::from(b"/ext/.git" as &[u8])],
        None,
        None,
        None,
        b"/ext/dir",
        Some(Kind::Directory),
    );
    eb(
        "fa.eb_kind_file_no_root",
        true,
        Vec::new(),
        None,
        None,
        None,
        b"/ext/file.txt",
        Some(Kind::File),
    );
    eb(
        "fa.eb_type_dir",
        true,
        vec![Vec::from(b"/ext/.hg" as &[u8])],
        Some(Kind::Directory),
        None,
        None,
        b"/ext/dir",
        None,
    );
    eb(
        "fa.eb_type_none_ready",
        true,
        Vec::new(),
        None,
        None,
        None,
        b"/ext/ghost",
        None,
    );
    eb(
        "fa.eb_cold_none",
        false,
        Vec::new(),
        None,
        None,
        None,
        b"/ext/ghost",
        None,
    );
    eb(
        "fa.eb_cold_file",
        false,
        Vec::new(),
        None,
        None,
        None,
        b"/ext/file.txt",
        Some(Kind::File),
    );
    eb(
        "fa.eb_cold_dir",
        false,
        Vec::new(),
        None,
        None,
        None,
        b"/ext/dir",
        Some(Kind::Directory),
    );
    eb(
        "fa.eb_unnorm_dir",
        true,
        Vec::new(),
        None,
        None,
        None,
        b"/a/../b",
        Some(Kind::Directory),
    );
    eb(
        "fa.eb_unnorm_cold",
        false,
        Vec::new(),
        None,
        None,
        None,
        b"/a/../b",
        None,
    );
    eb(
        "fa.eb_root_file",
        true,
        vec![Vec::from(b"/.git" as &[u8])],
        None,
        None,
        None,
        b"/",
        Some(Kind::File),
    );
    eb(
        "fa.eb_empty_dir",
        true,
        Vec::new(),
        None,
        None,
        None,
        b"",
        Some(Kind::Directory),
    );
    eb(
        "fa.eb_raise_type",
        true,
        Vec::new(),
        None,
        fa_some(b"boom-type"),
        None,
        b"/ext/x",
        None,
    );
    eb(
        "fa.eb_raise_exists",
        true,
        Vec::new(),
        None,
        None,
        fa_some(b"boom-exists"),
        b"/ext/x",
        Some(Kind::File),
    );
    // real_prefix
    let fs = fa_fs_host();
    let mut long_path = Vec::from(b"/tmp/fa-diff25/proj/" as &[u8]);
    for _ in 0..260 {
        long_path.push(b'x');
    }
    let real_cases: Vec<Vec<u8>> = vec![
        Vec::from(b"/tmp/fa-diff25/proj/file.txt" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/nope/deeper" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/link_out/deep" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/link_out/nope/x" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/out_link/sub" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/chain/deep" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/file_link/suffix" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/dangling" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/dangling/suffix" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/dangling_rel/suffix" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/loop1" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/loop1/suffix" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/selfloop" as &[u8]),
        Vec::from(b"/" as &[u8]),
        Vec::from(b"" as &[u8]),
        Vec::from(b"a/b" as &[u8]),
        Vec::from(b"/tmp/fa-diff25/proj/link_out/../file.txt" as &[u8]),
        Vec::from(b"/fa-nonexistent-xyz/a/b" as &[u8]),
        Vec::from(b"/tmp/a\x00b" as &[u8]),
        long_path,
    ];
    for path in &real_cases {
        match real_prefix(&fs, path) {
            Ok(found) => p("fa.real_prefix", &found),
            Err(m) => fa_failure("fa.real_prefix", &m),
        }
    }
    for depth in [38i64, 39, 40, 41, -5] {
        pi("fa.real_depth", depth);
        match real_prefix_depth(&fs, depth, b"/tmp/fa-diff25/loop1") {
            Ok(found) => p("fa.real_depth_loop", &found),
            Err(m) => fa_failure("fa.real_depth_loop", &m),
        }
    }
    match real_prefix_depth(&fs, 100, b"/tmp/fa-diff25/proj/dangling") {
        Ok(found) => p("fa.real_depth_dangling", &found),
        Err(m) => fa_failure("fa.real_depth_dangling", &m),
    }
    // resolve
    let rs = |label: &str,
              ready: bool,
              markers: Vec<Vec<u8>>,
              raise_type: Option<Vec<u8>>,
              raise_exists: Option<Vec<u8>>,
              kind: Option<Kind>,
              working_directory: Option<&[u8]>,
              directory: &[u8],
              project_directory: &[u8],
              input: &[u8]| {
        fa_reset(&fake, markers, None, raise_type, raise_exists);
        let ctx = fa_ctx(&fake, ready, directory, project_directory);
        match resolve(&ctx, kind, working_directory, input) {
            Ok(t) => fa_show_target(label, &t),
            Err(m) => fa_failure(label, &m),
        }
        fa_flush(&fake, label);
    };
    rs(
        "fa.rs_internal_rel",
        true,
        Vec::new(),
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"sub/file.txt",
    );
    rs(
        "fa.rs_internal_self",
        true,
        Vec::new(),
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"",
    );
    rs(
        "fa.rs_worktree_only",
        true,
        Vec::new(),
        None,
        None,
        None,
        None,
        b"/tmp/fa-diff25/proj/sub",
        proj,
        b"/tmp/fa-diff25/proj/other",
    );
    rs(
        "fa.rs_escape",
        true,
        vec![Vec::from(b"/tmp/fa-diff25/outside/.git" as &[u8])],
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"../outside/out.txt",
    );
    rs(
        "fa.rs_external_kind_dir",
        true,
        vec![Vec::from(b"/tmp/fa-diff25/outside/deep/.git" as &[u8])],
        None,
        None,
        Some(Kind::Directory),
        None,
        proj,
        proj,
        b"/tmp/fa-diff25/outside/deep",
    );
    rs(
        "fa.rs_external_cold",
        false,
        Vec::new(),
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"/tmp/fa-diff25/outside/out.txt",
    );
    rs(
        "fa.rs_symlink_escape",
        true,
        vec![Vec::from(b"/tmp/fa-diff25/outside/.git" as &[u8])],
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"link_out/out.txt",
    );
    rs(
        "fa.rs_outside_link_in",
        true,
        vec![Vec::from(b"/tmp/fa-diff25/out_link/.git" as &[u8])],
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"/tmp/fa-diff25/out_link/sub",
    );
    rs(
        "fa.rs_dangling",
        true,
        vec![Vec::from(b"/tmp/fa-diff25/.git" as &[u8])],
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"dangling",
    );
    rs(
        "fa.rs_loop_inside",
        true,
        Vec::new(),
        None,
        None,
        None,
        None,
        base,
        base,
        b"loop1",
    );
    rs(
        "fa.rs_home_tilde",
        true,
        vec![Vec::from(b"/fa-home-xyz/u/.git" as &[u8])],
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"~/x",
    );
    rs(
        "fa.rs_windows_literal",
        true,
        vec![Vec::from(b"/cygdrive/c/.git" as &[u8])],
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"/cygdrive/c/foo",
    );
    rs(
        "fa.rs_working_override",
        true,
        Vec::new(),
        None,
        None,
        None,
        Some(&b"/tmp/fa-diff25/outside"[..]),
        proj,
        proj,
        b"out.txt",
    );
    rs(
        "fa.rs_worktree_root_excluded",
        true,
        vec![Vec::from(b"/fa-nonexistent-xyz/.git" as &[u8])],
        None,
        None,
        None,
        None,
        b"/fa-nonexistent-xyz/a",
        b"/",
        b"/fa-nonexistent-xyz/b",
    );
    rs(
        "fa.rs_project_relative",
        true,
        Vec::new(),
        None,
        None,
        None,
        None,
        b"/fa-nonexistent-xyz/a",
        b"fa-nonexistent-xyz",
        b"/fa-nonexistent-xyz/b",
    );
    rs(
        "fa.rs_internal_raise",
        true,
        Vec::new(),
        fa_some(b"boom-type"),
        fa_some(b"boom-exists"),
        None,
        None,
        proj,
        proj,
        b"sub/file.txt",
    );
    rs(
        "fa.rs_external_raise_type",
        true,
        Vec::new(),
        fa_some(b"boom-type"),
        None,
        None,
        None,
        proj,
        proj,
        b"/tmp/fa-diff25/outside/out.txt",
    );
    rs(
        "fa.rs_nul_input",
        true,
        Vec::new(),
        None,
        None,
        None,
        None,
        proj,
        proj,
        b"a\x00b",
    );
}

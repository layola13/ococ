// Slice 30 differential driver (Rattle side):
// skill_discovery. Scenario-for-scenario mirror of
// slice30_skill_discovery_oracle.inc (probe scenarios plus
// counterexamples). Expects the driver root to declare
// pub mod config_discovery; pub mod filename_util;
// pub mod global_paths; pub mod json;
// pub mod skill_discovery; before this file. Prints hex so
// non-UTF8 bytes are exact. The Host below is an in-memory
// FS + scripted http/fetch implementing the contract in
// src/skill_discovery.rt; sleep durations are not printed
// (probe timing pins the formula), the staging token is
// fixed (4242-7) and normalized in tree listings like the
// oracle's pid-random token.

use std::cell::RefCell;
use std::rc::Rc;

use crate::skill_discovery::{
    Collected, FetchResult, FileKind, FsError, Host, ProcessStatus, PullCache,
};

fn s30_hex(s: &[u8]) -> String {
    let mut out = String::new();
    for c in s {
        out.push_str(&format!("{:02x}", c));
    }
    out
}

fn s30_p(label: &str, s: &[u8]) {
    println!("{} {}", label, s30_hex(s));
}
fn s30_pb(label: &str, b: bool) {
    s30_p(label, if b { b"true" } else { b"false" });
}
fn s30_po(label: &str, value: &Option<Vec<u8>>) {
    match value {
        None => s30_p(label, b"<none>"),
        Some(s) => s30_p(label, s),
    }
}

fn s30_cat(parts: &[&[u8]]) -> Vec<u8> {
    let mut out = Vec::new();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

#[derive(Clone, Drop)]
enum S30Node {
    Dir,
    File(Vec<u8>),
    Link(Vec<u8>),
}

#[derive(Clone, Drop)]
enum S30Resp {
    Resp(i64, Vec<u8>),
    None,
    Raise(Vec<u8>),
    RaiseSys(Vec<u8>),
}

#[derive(Drop)]
struct S30State {
    fs: Vec<(Vec<u8>, S30Node)>,
    fetch_queue: Vec<S30Resp>,
    fetch_calls: Vec<Vec<u8>>,
    http_queue: Vec<Result<Collected, Vec<u8>>>,
    http_calls: Vec<Vec<u8>>,
    home: Vec<u8>,
    cwd: Vec<u8>,
}

const S30_ROOT: &[u8] = b"/tmp/s30diff";

impl S30State {
    fn get(&self, path: &[u8]) -> Option<&S30Node> {
        self.fs
            .iter()
            .find(|(p, _)| p.as_slice() == path)
            .map(|(_, node)| node)
    }
    fn put(&mut self, path: Vec<u8>, node: S30Node) {
        if let Some(slot) = self.fs.iter_mut().find(|(p, _)| *p == path) {
            slot.1 = node;
        } else {
            self.fs.push((path, node));
        }
    }
    fn remove(&mut self, path: &[u8]) {
        self.fs.retain(|(p, _)| p.as_slice() != path);
    }
    // Error suffix for a missing path: Not a directory when
    // an ancestor is a file, else No such file or directory.
    fn missing_suffix(&self, path: &[u8]) -> &'static [u8] {
        let mut ancestor = crate::filename_util::dirname(path);
        loop {
            match self.get(&ancestor) {
                Some(S30Node::File(_)) => return b"Not a directory",
                Some(_) => return b"No such file or directory",
                None => {
                    if ancestor == b"/" || ancestor == b"." {
                        return b"No such file or directory";
                    }
                    ancestor = crate::filename_util::dirname(&ancestor);
                }
            }
        }
    }
    fn parent_is_dir(&self, path: &[u8]) -> bool {
        let parent = crate::filename_util::dirname(path);
        if parent == b"/" || parent == b"." {
            return true;
        }
        match self.get(&parent) {
            Some(S30Node::Dir) => true,
            Some(S30Node::Link(target)) => {
                matches!(self.get(target), Some(S30Node::Dir))
            }
            _ => false,
        }
    }
    fn children(&self, path: &[u8]) -> Vec<Vec<u8>> {
        let prefix = if path == b"/" {
            Vec::from(&b"/"[..])
        } else {
            s30_cat(&[path, b"/"])
        };
        let mut names = Vec::new();
        for (p, _) in &self.fs {
            if p.starts_with(&prefix) {
                let rest = &p[prefix.len()..];
                if !rest.is_empty() && !rest.contains(&b'/') {
                    names.push(Vec::from(rest));
                }
            }
        }
        names
    }
    fn setup_write(&mut self, path: &[u8], body: &[u8]) {
        let mut ancestors = Vec::new();
        let mut dir = crate::filename_util::dirname(path);
        while dir != b"/" && dir != b"." {
            ancestors.push(dir.clone());
            dir = crate::filename_util::dirname(&dir);
        }
        for ancestor in ancestors.iter().rev() {
            if self.get(ancestor).is_none() {
                self.put(ancestor.clone(), S30Node::Dir);
            }
        }
        self.put(Vec::from(path), S30Node::File(Vec::from(body)));
    }
    fn setup_dir(&mut self, path: &[u8]) {
        self.setup_write(&s30_cat(&[path, b"/.keep"]), b"");
        self.remove(&s30_cat(&[path, b"/.keep"]));
    }
}

fn s30_sys(path: &[u8], suffix: &[u8]) -> FsError {
    FsError::Sys(s30_cat(&[path, b": ", suffix]))
}

fn s30_host(state: &Rc<RefCell<S30State>>) -> Host {
    let st = state.clone();
    let current_paths = Box::new(move || {
        let home = st.borrow().home.clone();
        let data = s30_cat(&[&home, b"/.local/share/opencode"]);
        let cache = s30_cat(&[&home, b"/.cache/opencode"]);
        Ok(crate::global_paths::Paths {
            home: home.clone(),
            data: data.clone(),
            cache: cache.clone(),
            config: s30_cat(&[&home, b"/.config/opencode"]),
            state: s30_cat(&[&home, b"/.local/state/opencode"]),
            tmp: Vec::from(&b"/tmp/opencode"[..]),
            bin: s30_cat(&[&cache, b"/bin"]),
            log: s30_cat(&[&data, b"/log"]),
            repos: s30_cat(&[&data, b"/repos"]),
            db: s30_cat(&[&data, b"/opencode.db"]),
        })
    });
    let st = state.clone();
    let http_request = Box::new(move |request: &crate::skill_discovery::HttpRequest| {
        let mut state = st.borrow_mut();
        let headers = request
            .headers
            .iter()
            .map(|(k, v)| s30_cat(&[k, b":", v]))
            .collect::<Vec<_>>()
            .join(&b","[..]);
        let argv = (request.curl_argv)(b"CFG").join(&b" "[..]);
        let call = s30_cat(&[
            &request.method,
            b" ",
            &request.url,
            b" headers=",
            &headers,
            b" body=",
            request.body.as_deref().unwrap_or(b"<none>"),
            b" redirects=",
            request.redirects.to_string().as_bytes(),
            b" argv=",
            &argv,
        ]);
        state.http_calls.push(call);
        if state.http_queue.is_empty() {
            Err(Vec::from(&b"unscripted"[..]))
        } else {
            state.http_queue.remove(0)
        }
    });
    let st = state.clone();
    let cwd = Box::new(move || Ok(st.borrow().cwd.clone()));
    let st = state.clone();
    let exists_raw = Box::new(move |path: &[u8]| {
        let state = st.borrow();
        Ok(path == b"/" || path == b"." || state.get(path).is_some())
    });
    let st = state.clone();
    let read_file_raw = Box::new(move |path: &[u8]| {
        let state = st.borrow();
        let mut current = Vec::from(path);
        for _ in 0..40 {
            match state.get(&current) {
                Some(S30Node::File(body)) => return Ok(body.clone()),
                Some(S30Node::Dir) => {
                    return Err(s30_sys(path, b"Is a directory"));
                }
                Some(S30Node::Link(target)) => current = target.clone(),
                None => {
                    let suffix = state.missing_suffix(&current);
                    return Err(s30_sys(path, suffix));
                }
            }
        }
        Err(s30_sys(path, b"Too many levels of symbolic links"))
    });
    let st = state.clone();
    let write_file_raw = Box::new(move |path: &[u8], body: &[u8]| {
        s30_write_raw(&mut st.borrow_mut(), path, body, false)
    });
    let st = state.clone();
    let append_file = Box::new(move |path: &[u8], body: &[u8]| {
        s30_write_raw(&mut st.borrow_mut(), path, body, true)
    });
    let st = state.clone();
    let mkdir = Box::new(move |path: &[u8]| {
        let mut state = st.borrow_mut();
        if state.get(path).is_some() {
            return Err(FsError::Unix(Vec::from(&b"File exists"[..])));
        }
        if !state.parent_is_dir(path) {
            let suffix = state.missing_suffix(path);
            return Err(FsError::Unix(Vec::from(suffix)));
        }
        state.put(Vec::from(path), S30Node::Dir);
        Ok(())
    });
    let st = state.clone();
    let lstat_kind = Box::new(move |path: &[u8]| {
        let state = st.borrow();
        match state.get(path) {
            Some(S30Node::Dir) => Ok(FileKind::Dir),
            Some(S30Node::File(_)) => Ok(FileKind::File),
            Some(S30Node::Link(_)) => Ok(FileKind::Link),
            None => Err(FsError::Unix(Vec::from(state.missing_suffix(path)))),
        }
    });
    let st = state.clone();
    let readdir = Box::new(move |path: &[u8]| {
        let state = st.borrow();
        match state.get(path) {
            Some(S30Node::Dir) => Ok(state.children(path)),
            Some(_) => Err(s30_sys(path, b"Not a directory")),
            None => {
                let suffix = state.missing_suffix(path);
                Err(s30_sys(path, suffix))
            }
        }
    });
    let st = state.clone();
    let rmdir = Box::new(move |path: &[u8]| {
        let mut state = st.borrow_mut();
        match state.get(path) {
            Some(S30Node::Dir) => {
                if state.children(path).is_empty() {
                    state.remove(path);
                    Ok(())
                } else {
                    Err(FsError::Unix(Vec::from(&b"Directory not empty"[..])))
                }
            }
            Some(_) => Err(FsError::Unix(Vec::from(&b"Not a directory"[..]))),
            None => Err(FsError::Unix(Vec::from(state.missing_suffix(path)))),
        }
    });
    let st = state.clone();
    let unlink = Box::new(move |path: &[u8]| {
        let mut state = st.borrow_mut();
        match state.get(path) {
            Some(S30Node::Dir) => {
                Err(FsError::Unix(Vec::from(&b"Is a directory"[..])))
            }
            Some(_) => {
                state.remove(path);
                Ok(())
            }
            None => Err(FsError::Unix(Vec::from(state.missing_suffix(path)))),
        }
    });
    let st = state.clone();
    let rename = Box::new(move |src: &[u8], dst: &[u8]| {
        let mut state = st.borrow_mut();
        let src_node = match state.get(src) {
            Some(node) => node.clone(),
            None => {
                return Err(FsError::Unix(Vec::from(
                    state.missing_suffix(src),
                )));
            }
        };
        if !state.parent_is_dir(dst) {
            let suffix = state.missing_suffix(dst);
            return Err(FsError::Unix(Vec::from(suffix)));
        }
        if let Some(dst_node) = state.get(dst).cloned() {
            match (&src_node, &dst_node) {
                (S30Node::Dir, S30Node::Dir) => {
                    if !state.children(dst).is_empty() {
                        return Err(FsError::Unix(Vec::from(
                            &b"Directory not empty"[..],
                        )));
                    }
                    state.remove(dst);
                }
                (S30Node::Dir, _) => {
                    return Err(FsError::Unix(Vec::from(
                        &b"Not a directory"[..],
                    )));
                }
                (_, S30Node::Dir) => {
                    return Err(FsError::Unix(Vec::from(
                        &b"Is a directory"[..],
                    )));
                }
                _ => state.remove(dst),
            }
        }
        let prefix = s30_cat(&[src, b"/"]);
        let moving: Vec<(Vec<u8>, S30Node)> = state
            .fs
            .iter()
            .filter(|(p, _)| p.as_slice() == src || p.starts_with(&prefix))
            .cloned()
            .collect();
        state
            .fs
            .retain(|(p, _)| !(p.as_slice() == src || p.starts_with(&prefix)));
        for (p, node) in moving {
            let renamed = s30_cat(&[dst, &p[src.len()..]]);
            state.put(renamed, node);
        }
        Ok(())
    });
    Host {
        current_paths,
        http_request,
        sleepf: Box::new(|_| Ok(())),
        random_float: Box::new(|_| 0.25),
        random_int: Box::new(|_| 7),
        getpid: Box::new(|| 4242),
        cwd,
        exists_raw,
        read_file_raw,
        write_file_raw,
        append_file,
        mkdir,
        lstat_kind,
        readdir,
        rmdir,
        unlink,
        rename,
    }
}

fn s30_write_raw(
    state: &mut S30State,
    path: &[u8],
    body: &[u8],
    append: bool,
) -> Result<(), FsError> {
    match state.get(path).cloned() {
        Some(S30Node::Dir) => Err(s30_sys(path, b"Is a directory")),
        Some(S30Node::Link(target)) => s30_write_raw(state, &target, body, append),
        Some(S30Node::File(existing)) => {
            let content = if append {
                s30_cat(&[&existing, body])
            } else {
                Vec::from(body)
            };
            state.put(Vec::from(path), S30Node::File(content));
            Ok(())
        }
        None => {
            if !state.parent_is_dir(path) {
                let suffix = state.missing_suffix(path);
                return Err(s30_sys(path, suffix));
            }
            state.put(Vec::from(path), S30Node::File(Vec::from(body)));
            Ok(())
        }
    }
}

fn s30_reset(state: &Rc<RefCell<S30State>>) {
    let mut state = state.borrow_mut();
    state.fs = vec![(Vec::from(S30_ROOT), S30Node::Dir)];
    state.fetch_queue = Vec::new();
    state.fetch_calls = Vec::new();
    state.http_queue = Vec::new();
    state.http_calls = Vec::new();
    state.home = s30_cat(&[S30_ROOT, b"/home"]);
    state.cwd = Vec::from(S30_ROOT);
}

fn s30_norm_token(s: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < s.len() {
        if i + 5 <= s.len() && (&s[i..i + 5] == b".tmp-" || &s[i..i + 5] == b".old-")
        {
            out.extend_from_slice(&s[i..i + 5]);
            out.extend_from_slice(b"TOKEN");
            i += 5;
            while i < s.len() && (s[i].is_ascii_digit() || s[i] == b'-') {
                i += 1;
            }
        } else {
            out.push(s[i]);
            i += 1;
        }
    }
    out
}

fn s30_tree(state: &Rc<RefCell<S30State>>) -> Vec<u8> {
    let state = state.borrow();
    let mut entries = Vec::new();
    for (path, node) in &state.fs {
        if path.as_slice() != S30_ROOT
            && !path.starts_with(&s30_cat(&[S30_ROOT, b"/"]))
            && path.as_slice() != b"relcache"
            && !path.starts_with(b"relcache/")
        {
            continue;
        }
        // Relative cache entries live under work/ in the
        // oracle tree (cwd is /tmp/s30diff/work there).
        let rel = if path.as_slice() == S30_ROOT {
            Vec::from(&b"."[..])
        } else if path.starts_with(S30_ROOT) {
            s30_cat(&[b".", &path[S30_ROOT.len()..]])
        } else {
            s30_cat(&[b"./work/", path])
        };
        match node {
            S30Node::Dir => entries.push(s30_cat(&[b"D ", &rel])),
            S30Node::Link(target) => {
                entries.push(s30_cat(&[b"L ", &rel, b"->", target]))
            }
            S30Node::File(body) => entries.push(s30_cat(&[
                b"F ",
                &rel,
                b"=",
                s30_hex(body).as_bytes(),
            ])),
        }
    }
    entries.sort();
    s30_norm_token(&entries.join(&b";"[..]))
}

fn s30_log(state: &Rc<RefCell<S30State>>) -> Vec<u8> {
    let state = state.borrow();
    let path = s30_cat(&[
        &state.home,
        b"/.local/share/opencode/log/opencode.log",
    ]);
    match state.get(&path) {
        Some(S30Node::File(body)) => body.clone(),
        _ => Vec::from(&b"<none>"[..]),
    }
}

fn s30_state(state: &Rc<RefCell<S30State>>) -> Vec<u8> {
    let (calls, http) = {
        let state = state.borrow();
        (
            state.fetch_calls.join(&b","[..]),
            state.http_calls.join(&b";"[..]),
        )
    };
    s30_cat(&[
        b";calls=[",
        &calls,
        b"];http=[",
        &http,
        b"];tree=",
        &s30_tree(state),
        b";log=",
        &s30_log(state),
    ])
}

fn s30_raise(payload: &[u8]) -> Vec<u8> {
    s30_cat(&[b"raise:", payload])
}

fn s30_result_text(result: Result<Vec<u8>, Vec<u8>>) -> Vec<u8> {
    match result {
        Ok(text) => text,
        Err(payload) => s30_raise(&payload),
    }
}

fn s30_fetch_closure(
    state: &Rc<RefCell<S30State>>,
) -> impl FnMut(&[u8], &[(Vec<u8>, Vec<u8>)]) -> FetchResult + Drop {
    let st = state.clone();
    move |url: &[u8], headers: &[(Vec<u8>, Vec<u8>)]| {
        let mut state = st.borrow_mut();
        let header_text = headers
            .iter()
            .map(|(k, v)| s30_cat(&[k, b":", v]))
            .collect::<Vec<_>>()
            .join(&b","[..]);
        state
            .fetch_calls
            .push(s30_cat(&[url, b" [", &header_text, b"]"]));
        if state.fetch_queue.is_empty() {
            return Ok(None);
        }
        match state.fetch_queue.remove(0) {
            S30Resp::Resp(status, body) => Ok(Some((status, body))),
            S30Resp::None => Ok(None),
            S30Resp::Raise(msg) => Err(s30_cat(&[b"Failure:", &msg])),
            S30Resp::RaiseSys(msg) => Err(s30_cat(&[b"Sys_error:", &msg])),
        }
    }
}

fn s30_pull(
    state: &Rc<RefCell<S30State>>,
    host: &mut Host,
    label: &str,
    cache: &[u8],
    url: &[u8],
    script: Vec<S30Resp>,
) {
    {
        let mut state = state.borrow_mut();
        state.fetch_queue = script;
        state.fetch_calls = Vec::new();
        state.http_calls = Vec::new();
    }
    let mut fetch = s30_fetch_closure(state);
    let result = crate::skill_discovery::pull(host, Some(&mut fetch), Some(cache), url)
        .map(|dirs| s30_cat(&[b"dirs=[", &dirs.join(&b","[..]), b"]"]));
    let payload = s30_cat(&[&s30_result_text(result), &s30_state(state)]);
    s30_p(label, &payload);
}

fn s30_src(cache: &[u8], base: &[u8]) -> Vec<u8> {
    s30_cat(&[
        cache,
        b"/skills/",
        &crate::skill_discovery::sha1_hex(base),
    ])
}

fn s30_idx(skills: &[u8]) -> S30Resp {
    S30Resp::Resp(
        200,
        s30_cat(&[b"{\"skills\":[", skills, b"]}"]),
    )
}

fn slice30_skill_discovery_run() {
    let state = Rc::new(RefCell::new(S30State {
        fs: Vec::new(),
        fetch_queue: Vec::new(),
        fetch_calls: Vec::new(),
        http_queue: Vec::new(),
        http_calls: Vec::new(),
        home: Vec::new(),
        cwd: Vec::new(),
    }));
    let mut host = s30_host(&state);
    s30_reset(&state);
    // sha1_hex (MD5), origin, encode tables
    let sha_cases: Vec<Vec<u8>> = vec![
        Vec::new(),
        Vec::from(&b"abc"[..]),
        Vec::from(&b"https://example.com/skills/"[..]),
        vec![b'a'; 55],
        vec![b'a'; 56],
        vec![b'a'; 64],
        vec![b'b'; 119],
        vec![0, 0xff, 0xfe],
    ];
    for (i, s) in sha_cases.iter().enumerate() {
        s30_p(
            &format!("sha{}", i),
            &crate::skill_discovery::sha1_hex(s),
        );
    }
    let origin_cases: Vec<&[u8]> = vec![
        b"https://Example.COM:8443/a/b?x#y",
        b"http://user:pass@Host/a",
        b"http://a@b@c/",
        b"ftp://h",
        b"https:///path",
        b"https://",
        b"https:/one",
        b"https:noslash",
        b"nocolon",
        b": //h/",
        b"://h/",
        b"a+b-c.d://H/",
        b"HTTP://H%41/",
        b"http://h:80:90/",
        b"http://[::1]:8080/x",
        b"http://h?query",
        b"http://h#frag",
        b"http://h/@at",
        b"http://@/x",
        b"http://h\\@evil/",
        b"",
        b"/",
        b"http://h:80@evil/",
        b"http://h\x00x/",
        b"http://\xc3\xa9/",
        b"a://h//double",
        b"http://h./",
        b"http://.h/",
    ];
    for (i, u) in origin_cases.iter().enumerate() {
        s30_po(
            &format!("origin{}", i),
            &crate::skill_discovery::origin(u),
        );
    }
    let enc_cases: Vec<&[u8]> = vec![
        b"abcXYZ019-_.~!*'()",
        b"a b",
        b"a/b?c#d",
        b"\xc3\xa9",
        b"\x00\xff",
        b"\"<>\\^`{|}",
        b"",
        b"@:;=",
        b"a+b",
        b"%20",
    ];
    for (i, u) in enc_cases.iter().enumerate() {
        s30_p(
            &format!("enc{}", i),
            &crate::skill_discovery::encode_uri_component(u),
        );
    }
    // Instructions safety tables
    let seg_cases: Vec<&[u8]> = vec![
        b"foo", b"", b".", b"..", b"a/b", b"a\\b", b"a\x00b", b"...",
        b".hidden", b"a b", b"%2e%2e", b"SKILL.md",
    ];
    for (i, u) in seg_cases.iter().enumerate() {
        s30_pb(
            &format!("seg{}", i),
            crate::skill_discovery::is_safe_segment(u),
        );
    }
    let rel_cases: Vec<&[u8]> = vec![
        b"SKILL.md", b"a/b.txt", b"", b".", b"..", b"a/./b", b"a/../b",
        b"a//b", b"/abs", b"a/", b"/", b"a\\b", b"a?b", b"a#b", b"a\x00b",
        b"a:b", b"C:/x", b"C:x", b"a:b/c", b"%2e%2e/x", b"%2E/x",
        b"a%2fb", b"a%20b", b"%zz", b"%2", b"%", b"a%", b"100%.txt",
        b"a+b/c-d_e.f", b"1:2", b"+a:b", b".a/b", b"a/.b",
    ];
    for (i, u) in rel_cases.iter().enumerate() {
        s30_pb(
            &format!("rel{}", i),
            crate::skill_discovery::is_safe_relative_path(u),
        );
    }
    let contains_cases: Vec<(&[u8], &[u8])> = vec![
        (b"/a/b", b"/a/b"),
        (b"/a/b", b"/a/b/c"),
        (b"/a/b", b"/a/bc"),
        (b"/a/b/", b"/a/b/c"),
        (b"/a/./b", b"/a/b/c"),
        (b"/a/x/../b", b"/a/b"),
        (b"/", b"/a"),
        (b"/", b"/"),
        (b"rel", b"rel/sub"),
        (b"rel", b"other"),
        (b"/a/b", b"/a"),
        (b"", b"x"),
        (b"/a//b", b"/a/b/c"),
    ];
    for (i, (parent, child)) in contains_cases.iter().enumerate() {
        let value =
            crate::skill_discovery::contains_directory(&mut host, parent, child)
                .unwrap_or(false);
        s30_pb(&format!("contains{}", i), value);
    }
    // decode_index table
    let idx_cases: Vec<&[u8]> = vec![
        br#"{"skills":[{"name":"a","files":["SKILL.md"]}]}"#,
        br#"{"skills":[{"name":"a","version":"1","files":[]}]}"#,
        br#"{"skills":[]}"#,
        br#"{}"#,
        br#"{"skills":{}}"#,
        br#"[]"#,
        br#"{"#,
        br#"{"skills":[]} x"#,
        br#"{"skills":[{"name":"a","version":null,"files":[]}]}"#,
        br#"{"skills":[{"name":"a","version":1,"files":[]}]}"#,
        br#"{"skills":[{"name":"a"}]}"#,
        br#"{"skills":[{"files":[]}]}"#,
        br#"{"skills":[{"name":"a","files":[1]}]}"#,
        br#"{"skills":["a"]}"#,
        br#"{"skills":[{"name":"a","files":[],"x":1}],"y":2}"#,
        br#"{"skills":[{"name":"first","name":"second","files":[]}]}"#,
        br#"{"skills":[],"skills":[{"name":"a","files":[]}]}"#,
        br#"{"skills":[{"name":"a","version":"1","version":2,"files":[]}]}"#,
        br#"{"skills":[{"name":"","files":[]}]}"#,
        b"{/*c*/\"skills\":[]}",
        b"{\"skills\":[{\"name\":\"\xc3\xa9\",\"files\":[\"\xc3\xa9.md\"]}]}",
        br#"{"skills":[{"name":"a","version":"","files":["SKILL.md","SKILL.md"]}]}"#,
        br#"{"skills":null}"#,
        br#"{"skills":[null]}"#,
        br#"{"skills":[{"name":"a","version":true,"files":[]}]}"#,
        br#"{"skills":[{"name":"a","files":"SKILL.md"}]}"#,
        br#"{"skills":[{"name":"a","files":[null]}]}"#,
        br#"{"skills":[{"name":"\u0061","files":["SKILL.md"]}]}"#,
        br#"{"skills":[{"name":"a","files":[]},{"name":"b","version":"2","files":["b.md"]}]}"#,
        b"",
        b"null",
        br#"{"skills":[{"name":"a","files":[],}]}"#,
    ];
    for (i, body) in idx_cases.iter().enumerate() {
        match crate::skill_discovery::decode_index(body) {
            None => s30_p(&format!("idx{}", i), b"<none>"),
            Some(skills) => {
                let parts: Vec<Vec<u8>> = skills
                    .iter()
                    .map(|s| {
                        s30_cat(&[
                            &s.name,
                            b"|",
                            s.version.as_deref().unwrap_or(b"<none>"),
                            b"|",
                            &s.files.join(&b","[..]),
                        ])
                    })
                    .collect();
                s30_p(&format!("idx{}", i), &parts.join(&b";"[..]));
            }
        }
    }
    // exit_code / split_head
    let exit_cases = vec![
        ProcessStatus::Exited(0),
        ProcessStatus::Exited(3),
        ProcessStatus::Signaled(9),
        ProcessStatus::Stopped(19),
        ProcessStatus::Exited(255),
    ];
    for (i, status) in exit_cases.iter().enumerate() {
        s30_p(
            &format!("exit{}", i),
            crate::skill_discovery::exit_code(*status)
                .to_string()
                .as_bytes(),
        );
    }
    let mut head_cases: Vec<Vec<u8>> = vec![
        Vec::from(&b"HTTP/1.1 200 OK\r\nContent-Type: Text\r\nX-A:  1 \r\n\r\nBODY"[..]),
        Vec::from(&b"HTTP/1.1 404 NF\n\nnf"[..]),
        Vec::from(&b"garbage"[..]),
        Vec::new(),
        Vec::from(&b"HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 NF\n\nnf"[..]),
        Vec::from(&b"HTTP/1.1 200 Connection established\r\n\r\nHTTP/1.1 201 C\r\n\r\nmade"[..]),
        Vec::from(&b"HTTP/1.1 201 Connection established\r\n\r\nrest"[..]),
    ];
    head_cases.push(s30_cat(&[
        b"HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nX-A: 1\r\n\r\n",
        &vec![b'B'; 100],
    ]));
    for raw in [
        &b"HTTP/1.1 abc X\r\n\r\nB"[..],
        b"HTTP/1.1 +200 X\r\n\r\nB",
        b"HTTP/1.1 0xc8 X\r\n\r\nB",
        b"HTTP/1.1 2_00 X\r\n\r\nB",
        b"HTTP/1.1 200_ X\r\n\r\nB",
        b"HTTP/1.1 _200 X\r\n\r\nB",
        b"HTTP/1.1 0x_c8 X\r\n\r\nB",
        b"HTTP/1.1 0o310 X\r\n\r\nB",
        b"HTTP/1.1 0x7fffffffffffffff X\r\n\r\nB",
        b"HTTP/1.1 4611686018427387904 X\r\n\r\nB",
        b"HTTP/1.1  200 X\r\n\r\nB",
        b"HTTP/1.1\t200 X\r\n\r\nB",
        b"HTTP/1.1 200\r\nNoColon\r\nA:B:C\r\n: v\r\n\r\nB",
        b"\r\n\r\nB",
        b"HTTP/1.1 200 OK\nX: y\r\n\r\nB",
        b"HTTP/1.1 200 OK\r\n\r\n\r\nB",
    ] {
        head_cases.push(Vec::from(raw));
    }
    head_cases.push(s30_cat(&[
        b"HTTP/1.1 199 Early\r\n\r\n",
        &vec![b'E'; 80],
    ]));
    head_cases.push(s30_cat(&[
        b"HTTP/1.1 200 CONNECTION ESTABLISHED\r\n\r\n",
        &vec![b'C'; 80],
    ]));
    for (i, raw) in head_cases.iter().enumerate() {
        let result = crate::skill_discovery::split_head(raw).map(|found| {
            match found {
                None => Vec::from(&b"<none>"[..]),
                Some((code, headers, body)) => {
                    let header_text = headers
                        .iter()
                        .map(|(k, v)| s30_cat(&[k, b":", v]))
                        .collect::<Vec<_>>()
                        .join(&b","[..]);
                    s30_cat(&[
                        code.to_string().as_bytes(),
                        b"|",
                        &header_text,
                        b"|",
                        &body,
                    ])
                }
            }
        });
        s30_p(&format!("head{}", i), &s30_result_text(result));
    }
    // fetch_ok
    let fetch_ok_cases: Vec<(&str, Vec<S30Resp>)> = vec![
        (
            "fok.retry",
            vec![
                S30Resp::Resp(500, Vec::from(&b"e"[..])),
                S30Resp::Resp(404, Vec::from(&b"e"[..])),
                S30Resp::Resp(200, Vec::from(&b"ok"[..])),
            ],
        ),
        (
            "fok.exhaust",
            vec![
                S30Resp::None,
                S30Resp::None,
                S30Resp::None,
                S30Resp::Resp(200, Vec::from(&b"late"[..])),
            ],
        ),
        (
            "fok.199",
            vec![
                S30Resp::Resp(199, Vec::from(&b"b"[..])),
                S30Resp::Resp(200, Vec::from(&b"ok"[..])),
            ],
        ),
        ("fok.300", vec![S30Resp::Resp(300, Vec::from(&b"b"[..]))]),
        ("fok.299", vec![S30Resp::Resp(299, Vec::from(&b"b"[..]))]),
        (
            "fok.raise",
            vec![
                S30Resp::Resp(500, Vec::from(&b"e"[..])),
                S30Resp::Raise(Vec::from(&b"boom"[..])),
            ],
        ),
        ("fok.empty-body", vec![S30Resp::Resp(204, Vec::new())]),
    ];
    for (label, script) in fetch_ok_cases {
        {
            let mut state = state.borrow_mut();
            state.fetch_queue = script;
            state.fetch_calls = Vec::new();
        }
        let mut fetch = s30_fetch_closure(&state);
        let result = crate::skill_discovery::fetch_ok(
            &mut host,
            &mut fetch,
            b"u",
            &[(Vec::from(&b"A"[..]), Vec::from(&b"b"[..]))],
        )
        .map(|body| body.unwrap_or_else(|| Vec::from(&b"<none>"[..])));
        let calls = state.borrow().fetch_calls.len();
        let payload = s30_cat(&[
            &s30_result_text(result),
            b";calls=",
            calls.to_string().as_bytes(),
        ]);
        s30_p(label, &payload);
    }
    // http_fetch
    let http_cases: Vec<(&str, Result<Collected, Vec<u8>>)> = vec![
        (
            "http.ok",
            Ok(Collected {
                raw: Vec::from(&b"HTTP/1.1 200 OK\r\n\r\nBODY"[..]),
                status: ProcessStatus::Exited(0),
            }),
        ),
        (
            "http.exit3",
            Ok(Collected {
                raw: Vec::from(&b"HTTP/1.1 200 OK\r\n\r\nBODY"[..]),
                status: ProcessStatus::Exited(3),
            }),
        ),
        (
            "http.signal",
            Ok(Collected {
                raw: Vec::from(&b"HTTP/1.1 200 OK\r\n\r\nBODY"[..]),
                status: ProcessStatus::Signaled(9),
            }),
        ),
        ("http.error", Err(Vec::from(&b"spawn failed"[..]))),
        (
            "http.100crash",
            Ok(Collected {
                raw: Vec::from(
                    &b"HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 NF\n\nnf"[..],
                ),
                status: ProcessStatus::Exited(0),
            }),
        ),
    ];
    for (label, scripted) in http_cases {
        {
            let mut state = state.borrow_mut();
            state.http_queue = vec![scripted];
            state.http_calls = Vec::new();
        }
        let result = crate::skill_discovery::http_fetch(
            &mut host,
            b"https://h/x y",
            &[(Vec::from(&b"A"[..]), Vec::from(&b"b"[..]))],
        )
        .map(|found| match found {
            None => Vec::from(&b"<none>"[..]),
            Some((status, body)) => {
                s30_cat(&[status.to_string().as_bytes(), b":", &body])
            }
        });
        let call = state.borrow().http_calls.join(&b";"[..]);
        let payload =
            s30_cat(&[&s30_result_text(result), b";call=", &call]);
        s30_p(label, &payload);
    }
    // FS helpers
    s30_reset(&state);
    s30_pb(
        "fs.exists-missing",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/nope")
            .unwrap_or(false),
    );
    state
        .borrow_mut()
        .setup_write(b"/tmp/s30diff/a/b.txt", b"hello");
    s30_pb(
        "fs.exists-file",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/a/b.txt")
            .unwrap_or(false),
    );
    s30_pb(
        "fs.exists-dir",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/a")
            .unwrap_or(false),
    );
    s30_pb(
        "fs.exists-under-file",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/a/b.txt/sub")
            .unwrap_or(false),
    );
    s30_po(
        "fs.read-ok",
        &crate::skill_discovery::read_file_opt(&mut host, b"/tmp/s30diff/a/b.txt")
            .unwrap_or(None),
    );
    s30_po(
        "fs.read-missing",
        &crate::skill_discovery::read_file_opt(&mut host, b"/tmp/s30diff/nope")
            .unwrap_or(None),
    );
    s30_po(
        "fs.read-dir",
        &crate::skill_discovery::read_file_opt(&mut host, b"/tmp/s30diff/a")
            .unwrap_or(None),
    );
    let _ = crate::skill_discovery::write_file(
        &mut host,
        b"/tmp/s30diff/x/y/z.txt",
        b"deep",
    );
    s30_po(
        "fs.write-deep",
        &crate::skill_discovery::read_file_opt(
            &mut host,
            b"/tmp/s30diff/x/y/z.txt",
        )
        .unwrap_or(None),
    );
    let _ = crate::skill_discovery::write_file(
        &mut host,
        b"/tmp/s30diff/x/y/z.txt",
        b"over",
    );
    s30_po(
        "fs.write-over",
        &crate::skill_discovery::read_file_opt(
            &mut host,
            b"/tmp/s30diff/x/y/z.txt",
        )
        .unwrap_or(None),
    );
    let write_err = |result: Result<(), FsError>| match result {
        Ok(()) => Vec::from(&b"ok"[..]),
        Err(FsError::Sys(msg)) => s30_raise(&s30_cat(&[b"Sys_error:", &msg])),
        Err(FsError::Unix(msg)) => {
            s30_raise(&s30_cat(&[b"Unix_error:", &msg]))
        }
        Err(FsError::EndOfFile) => s30_raise(b"End_of_file"),
        Err(FsError::Other(msg)) => s30_raise(&msg),
    };
    s30_p(
        "fs.write-under-file",
        &write_err(crate::skill_discovery::write_file(
            &mut host,
            b"/tmp/s30diff/a/b.txt/sub",
            b"x",
        )),
    );
    s30_p(
        "fs.write-onto-dir",
        &write_err(crate::skill_discovery::write_file(
            &mut host,
            b"/tmp/s30diff/a",
            b"x",
        )),
    );
    {
        let mut state = state.borrow_mut();
        state.put(
            Vec::from(&b"/tmp/s30diff/link.txt"[..]),
            S30Node::Link(Vec::from(&b"/tmp/s30diff/a/b.txt"[..])),
        );
        state.put(
            Vec::from(&b"/tmp/s30diff/linkdir"[..]),
            S30Node::Link(Vec::from(&b"/tmp/s30diff/a"[..])),
        );
    }
    s30_po(
        "fs.read-link",
        &crate::skill_discovery::read_file_opt(&mut host, b"/tmp/s30diff/link.txt")
            .unwrap_or(None),
    );
    let _ = crate::skill_discovery::remove_tree(&mut host, b"/tmp/s30diff/link.txt");
    s30_pb(
        "fs.remove-linkfile-target",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/a/b.txt")
            .unwrap_or(false),
    );
    let _ = crate::skill_discovery::remove_tree(&mut host, b"/tmp/s30diff/linkdir");
    s30_pb(
        "fs.remove-linkdir-target",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/a/b.txt")
            .unwrap_or(false),
    );
    let _ = crate::skill_discovery::remove_tree(&mut host, b"/tmp/s30diff/missing");
    let _ = crate::skill_discovery::remove_tree(&mut host, b"/tmp/s30diff/x");
    s30_pb(
        "fs.remove-tree",
        crate::skill_discovery::exists(&mut host, b"/tmp/s30diff/x")
            .unwrap_or(false),
    );
    let _ = crate::skill_discovery::remove_tree(&mut host, b"/tmp/s30diff/a/b.txt");
    s30_p("fs.tree", &s30_tree(&state));
    // log_error
    s30_reset(&state);
    crate::skill_discovery::log_error(&mut host, b"first");
    crate::skill_discovery::log_error(&mut host, b"second \x00bin");
    s30_p(
        "log.basic",
        &s30_cat(&[&s30_log(&state), b";tree=", &s30_tree(&state)]),
    );
    s30_reset(&state);
    state.borrow_mut().setup_write(
        b"/tmp/s30diff/home/.local/share/opencode/log",
        b"blocker",
    );
    crate::skill_discovery::log_error(&mut host, b"swallowed");
    s30_p(
        "log.blocked",
        &s30_cat(&[&s30_log(&state), b";tree=", &s30_tree(&state)]),
    );
    // download direct
    s30_reset(&state);
    let mut download_case = |host: &mut Host,
                             label: &str,
                             dest: &[u8],
                             script: Vec<S30Resp>| {
        {
            let mut state = state.borrow_mut();
            state.fetch_queue = script;
            state.fetch_calls = Vec::new();
            state.http_calls = Vec::new();
        }
        let mut fetch = s30_fetch_closure(&state);
        let result = crate::skill_discovery::download(
            host,
            &mut fetch,
            b"https://h/f",
            dest,
        )
        .map(|ok| Vec::from(if ok { &b"true"[..] } else { &b"false"[..] }));
        let payload = s30_cat(&[&s30_result_text(result), &s30_state(&state)]);
        s30_p(label, &payload);
    };
    download_case(
        &mut host,
        "dl.ok",
        b"/tmp/s30diff/d/f.txt",
        vec![S30Resp::Resp(200, Vec::from(&b"DATA"[..]))],
    );
    download_case(&mut host, "dl.exists", b"/tmp/s30diff/d/f.txt", vec![]);
    state.borrow_mut().setup_dir(b"/tmp/s30diff/d/adir");
    download_case(&mut host, "dl.dest-dir", b"/tmp/s30diff/d/adir", vec![]);
    download_case(
        &mut host,
        "dl.fetch-fail",
        b"/tmp/s30diff/d/g.txt",
        vec![S30Resp::None, S30Resp::None, S30Resp::None],
    );
    state
        .borrow_mut()
        .setup_write(b"/tmp/s30diff/d/blocker", b"x");
    download_case(
        &mut host,
        "dl.write-fail",
        b"/tmp/s30diff/d/blocker/f.txt",
        vec![S30Resp::Resp(200, Vec::from(&b"DATA"[..]))],
    );
    download_case(
        &mut host,
        "dl.raise",
        b"/tmp/s30diff/d/h.txt",
        vec![S30Resp::Raise(Vec::from(&b"boom"[..]))],
    );
    // pull scenarios
    let base: &[u8] = b"https://Example.com/skills";
    let cache: &[u8] = b"/tmp/s30diff/cache";
    let resp = |body: &[u8]| S30Resp::Resp(200, Vec::from(body));
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.basic",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","ref/a.txt"]}"#),
            resp(b"FOO"),
            resp(b"A"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.trailing",
        cache,
        b"https://Example.com/skills/",
        vec![s30_idx(br#"{"name":"foo","files":["foo.md"]}"#), resp(b"FOO")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.index-fail",
        cache,
        base,
        vec![
            S30Resp::Resp(500, Vec::from(&b"e"[..])),
            S30Resp::Resp(500, Vec::from(&b"e"[..])),
            S30Resp::Resp(500, Vec::from(&b"e"[..])),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.index-bad",
        cache,
        base,
        vec![resp(b"nope")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.index-raise",
        cache,
        base,
        vec![S30Resp::Raise(Vec::from(&b"boom"[..]))],
    );
    s30_reset(&state);
    s30_pull(&state, &mut host, "pull.bad-origin", cache, b"notaurl", vec![]);
    s30_reset(&state);
    s30_pull(&state, &mut host, "pull.empty-url", cache, b"", vec![]);
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.scheme-only",
        cache,
        b"https://",
        vec![],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.unsafe-name",
        cache,
        base,
        vec![s30_idx(br#"{"name":"../evil","files":["SKILL.md"]}"#)],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.dot-name",
        cache,
        base,
        vec![s30_idx(br#"{"name":"..","files":["SKILL.md"]}"#)],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.no-manifest",
        cache,
        base,
        vec![s30_idx(br#"{"name":"foo","files":["a.txt"]}"#)],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.sub-manifest",
        cache,
        base,
        vec![s30_idx(br#"{"name":"foo","files":["sub/SKILL.md"]}"#)],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.unsafe-file",
        cache,
        base,
        vec![s30_idx(br#"{"name":"foo","files":["SKILL.md","../evil"]}"#)],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.abs-file",
        cache,
        base,
        vec![s30_idx(
            br#"{"name":"foo","files":["SKILL.md","https://evil.com/x"]}"#,
        )],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.pct-traversal",
        cache,
        base,
        vec![s30_idx(
            br#"{"name":"foo","files":["SKILL.md","%2e%2e/evil"]}"#,
        )],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.pct-ok",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","a%20b.txt"]}"#),
            resp(b"FOO"),
            resp(b"SP"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.manifest-fail",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","a.txt"]}"#),
            S30Resp::Resp(404, Vec::from(&b"nf"[..])),
            S30Resp::Resp(404, Vec::from(&b"nf"[..])),
            S30Resp::Resp(404, Vec::from(&b"nf"[..])),
            resp(b"A"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.partial-fail",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","a.txt"]}"#),
            resp(b"FOO"),
            S30Resp::None,
            S30Resp::None,
            S30Resp::None,
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.name-space",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"my skill","files":["SKILL.md"]}"#),
            resp(b"FOO"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.name-at",
        cache,
        base,
        vec![s30_idx(br#"{"name":"a@b","files":["a@b.md"]}"#), resp(b"FOO")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.dup-files",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","SKILL.md"]}"#),
            resp(b"FOO"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.two-skills",
        cache,
        base,
        vec![
            s30_idx(
                br#"{"name":"foo","files":["SKILL.md"]},{"name":"bar","files":["bar.md"]}"#,
            ),
            resp(b"FOO"),
            resp(b"BAR"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.empty-index",
        cache,
        base,
        vec![s30_idx(b"")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.query-base",
        cache,
        b"https://h/s?x=1",
        vec![s30_idx(br#"{"name":"foo","files":["SKILL.md"]}"#), resp(b"FOO")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.userinfo-base",
        cache,
        b"https://user@h:8443/s",
        vec![s30_idx(br#"{"name":"foo","files":["SKILL.md"]}"#), resp(b"FOO")],
    );
    // in-place fill
    s30_reset(&state);
    let root = s30_cat(&[&s30_src(cache, b"https://Example.com/skills/"), b"/foo"]);
    state
        .borrow_mut()
        .setup_write(&s30_cat(&[&root, b"/SKILL.md"]), b"OLD");
    state
        .borrow_mut()
        .setup_write(&s30_cat(&[&root, b"/stale.txt"]), b"STALE");
    s30_pull(
        &state,
        &mut host,
        "pull.fill",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","a.txt"]}"#),
            resp(b"A"),
        ],
    );
    s30_reset(&state);
    state
        .borrow_mut()
        .setup_dir(&s30_cat(&[&root, b"/SKILL.md"]));
    s30_pull(
        &state,
        &mut host,
        "pull.manifest-dir",
        cache,
        base,
        vec![s30_idx(br#"{"name":"foo","files":["SKILL.md"]}"#)],
    );
    s30_reset(&state);
    state
        .borrow_mut()
        .setup_write(&s30_cat(&[&root, b"/ref"]), b"blocker");
    s30_pull(
        &state,
        &mut host,
        "pull.write-fail",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","ref/a.txt"]}"#),
            resp(b"FOO"),
            resp(b"A"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "pull.raise-inplace",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","a.txt"]}"#),
            resp(b"FOO"),
            S30Resp::Raise(Vec::from(&b"boom"[..])),
        ],
    );
    // relative cache path
    s30_reset(&state);
    state.borrow_mut().setup_dir(b"/tmp/s30diff/work");
    state.borrow_mut().cwd = Vec::from(&b"/tmp/s30diff/work"[..]);
    s30_pull(
        &state,
        &mut host,
        "pull.relative-cache",
        b"relcache",
        base,
        vec![s30_idx(br#"{"name":"foo","files":["SKILL.md"]}"#), resp(b"FOO")],
    );
    // versioned sequence
    s30_reset(&state);
    let vidx = |version: &[u8]| {
        s30_idx(&s30_cat(&[
            b"{\"name\":\"foo\",\"version\":\"",
            version,
            b"\",\"files\":[\"SKILL.md\",\"a.txt\"]}",
        ]))
    };
    s30_pull(
        &state,
        &mut host,
        "ver.first",
        cache,
        base,
        vec![vidx(b"1"), resp(b"V1"), resp(b"A1")],
    );
    state.borrow_mut().remove(&s30_cat(&[&root, b"/a.txt"]));
    state
        .borrow_mut()
        .setup_write(&s30_cat(&[&root, b"/stale.txt"]), b"STALE");
    s30_pull(
        &state,
        &mut host,
        "ver.same",
        cache,
        base,
        vec![vidx(b"1"), resp(b"A1NEW")],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.change",
        cache,
        base,
        vec![vidx(b"2"), resp(b"V2"), resp(b"A2")],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.change-fail",
        cache,
        base,
        vec![
            vidx(b"3"),
            resp(b"V3"),
            S30Resp::None,
            S30Resp::None,
            S30Resp::None,
        ],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.change-ok",
        cache,
        base,
        vec![vidx(b"3"), resp(b"V3"), resp(b"A3")],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.dropped",
        cache,
        base,
        vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md","a.txt","b.txt"]}"#),
            resp(b"B"),
        ],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.newline-mismatch",
        cache,
        base,
        vec![vidx(b"3\\n"), resp(b"V3n"), resp(b"A3n")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "ver.fresh-fail",
        cache,
        base,
        vec![
            vidx(b"1"),
            resp(b"V1"),
            S30Resp::None,
            S30Resp::None,
            S30Resp::None,
        ],
    );
    s30_reset(&state);
    state.borrow_mut().setup_write(&root, b"iamfile");
    s30_pull(
        &state,
        &mut host,
        "ver.root-file",
        cache,
        base,
        vec![vidx(b"1"), resp(b"V1"), resp(b"A1")],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "ver.setup",
        cache,
        base,
        vec![vidx(b"1"), resp(b"V1"), resp(b"A1")],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.staging-write-fail",
        cache,
        base,
        vec![
            s30_idx(
                br#"{"name":"foo","version":"2","files":["SKILL.md","ref","ref/a.txt"]}"#,
            ),
            resp(b"V2"),
            resp(b"REF"),
            resp(b"A2"),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "ver.setup2",
        cache,
        base,
        vec![vidx(b"1"), resp(b"V1"), resp(b"A1")],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.raise-failure",
        cache,
        base,
        vec![
            vidx(b"2"),
            resp(b"V2"),
            S30Resp::Raise(Vec::from(&b"boom"[..])),
        ],
    );
    s30_reset(&state);
    s30_pull(
        &state,
        &mut host,
        "ver.setup3",
        cache,
        base,
        vec![vidx(b"1"), resp(b"V1"), resp(b"A1")],
    );
    s30_pull(
        &state,
        &mut host,
        "ver.raise-sys",
        cache,
        base,
        vec![
            vidx(b"2"),
            resp(b"V2"),
            S30Resp::RaiseSys(Vec::from(&b"disk gone"[..])),
        ],
    );
    // default fetch + explicit cache; explicit fetch + default cache
    s30_reset(&state);
    {
        let mut state = state.borrow_mut();
        state.http_queue = vec![
            Ok(Collected {
                raw: s30_cat(&[
                    b"HTTP/1.1 200 OK\r\n\r\n",
                    br#"{"skills":[{"name":"foo","files":["SKILL.md"]}]}"#,
                ]),
                status: ProcessStatus::Exited(0),
            }),
            Ok(Collected {
                raw: Vec::from(&b"HTTP/1.1 200 OK\r\n\r\nFOO"[..]),
                status: ProcessStatus::Exited(0),
            }),
        ];
        state.http_calls = Vec::new();
        state.fetch_calls = Vec::new();
    }
    let result = crate::skill_discovery::pull(&mut host, None, Some(cache), base)
        .map(|dirs| s30_cat(&[b"dirs=[", &dirs.join(&b","[..]), b"]"]));
    let payload = s30_cat(&[&s30_result_text(result), &s30_state(&state)]);
    s30_p("pull.default-fetch", &payload);
    s30_reset(&state);
    {
        let mut state = state.borrow_mut();
        state.fetch_queue = vec![
            s30_idx(br#"{"name":"foo","files":["SKILL.md"]}"#),
            resp(b"FOO"),
        ];
        state.fetch_calls = Vec::new();
        state.http_calls = Vec::new();
    }
    let mut fetch = s30_fetch_closure(&state);
    let result =
        crate::skill_discovery::pull(&mut host, Some(&mut fetch), None, base)
            .map(|dirs| s30_cat(&[b"dirs=[", &dirs.join(&b","[..]), b"]"]));
    let payload = s30_cat(&[&s30_result_text(result), &s30_state(&state)]);
    s30_p("pull.default-cache", &payload);
    // pull_memoized
    s30_reset(&state);
    let mut memo_state = PullCache::new();
    let http_ok = |body: &[u8]| {
        Ok(Collected {
            raw: s30_cat(&[b"HTTP/1.1 200 OK\r\n\r\n", body]),
            status: ProcessStatus::Exited(0),
        })
    };
    {
        let mut state = state.borrow_mut();
        state.http_queue = vec![
            http_ok(br#"{"skills":[{"name":"memo","files":["SKILL.md"]}]}"#),
            http_ok(b"MEMO"),
        ];
        state.http_calls = Vec::new();
        state.fetch_calls = Vec::new();
    }
    let mut memo = |host: &mut Host, label: &str, url: &[u8]| {
        let result = crate::skill_discovery::pull_memoized(host, &mut memo_state, url)
            .map(|dirs| s30_cat(&[b"dirs=[", &dirs.join(&b","[..]), b"]"]));
        let payload = s30_cat(&[&s30_result_text(result), &s30_state(&state)]);
        s30_p(label, &payload);
    };
    memo(&mut host, "memo.first", b"https://memo.example/s");
    memo(&mut host, "memo.second", b"https://memo.example/s");
    memo(&mut host, "memo.slash-variant", b"https://memo.example/s/");
    {
        let mut state = state.borrow_mut();
        state.http_queue = vec![
            Err(Vec::from(&b"x"[..])),
            Err(Vec::from(&b"x"[..])),
            Err(Vec::from(&b"x"[..])),
            http_ok(br#"{"skills":[]}"#),
        ];
    }
    memo(&mut host, "memo.empty1", b"https://empty.example/s");
    memo(&mut host, "memo.empty2", b"https://empty.example/s");
    {
        let mut state = state.borrow_mut();
        state.http_queue = vec![
            Ok(Collected {
                raw: Vec::from(
                    &b"HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\n\r\n{}"[..],
                ),
                status: ProcessStatus::Exited(0),
            }),
            http_ok(br#"{"skills":[{"name":"memo","files":["SKILL.md"]}]}"#),
        ];
    }
    memo(&mut host, "memo.raise", b"https://raise.example/s");
    memo(&mut host, "memo.after-raise", b"https://raise.example/s");
    memo(&mut host, "memo.cached", b"https://raise.example/s");
}

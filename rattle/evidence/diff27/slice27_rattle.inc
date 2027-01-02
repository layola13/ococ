// Slice 27 differential driver (Rattle side): mirror of
// slice27_oracle.inc scenario for scenario.
use std::cell::RefCell;
use std::rc::Rc;

use crate::auth_models::{Connection, Status};
use crate::config_update::{FsError, Host, UnixKind, UpdateLock};
use crate::credential::{Entry, Value};
use crate::identity_wire::{
    ConfigEntry, ConnectIntegration, Info, McpServer, Method, OauthSetting,
    ProviderRef, Service,
};
use crate::json::Json;

fn parse(s: &[u8]) -> Json {
    match json::parse(s) {
        Ok(j) => j,
        Err(e) => panic!("parse: {}", String::from_utf8_lossy(&json::error_to_string(&e))),
    }
}

fn po(label: &str, value: Option<Vec<u8>>) {
    match value {
        None => p(label, b"<none>"),
        Some(s) => p(label, &s),
    }
}

fn je(label: &str, text: &[u8], path: &[&[u8]], value: Json) {
    let path: Vec<Vec<u8>> = path.iter().map(|s| Vec::from(*s)).collect();
    po(label, jsonc_edit::modify(text, &path, &value));
}

fn jr(label: &str, text: &[u8], path: &[&[u8]]) {
    let path: Vec<Vec<u8>> = path.iter().map(|s| Vec::from(*s)).collect();
    po(label, jsonc_edit::remove(text, &path));
}

fn cu(label: &str, text: &[u8], patch: &[u8]) {
    match config_update::apply_patch(text, &parse(patch)) {
        Ok(s) => p(label, &s),
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p(label, &out);
        }
    }
}

fn ce(label: &str, text: &[u8], path: &[&[u8]], value: Option<Json>) {
    let path: Vec<Vec<u8>> = path.iter().map(|s| Vec::from(*s)).collect();
    match config_update::edit(text, &path, value.as_ref()) {
        Ok(s) => p(label, &s),
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p(label, &out);
        }
    }
}

fn num(s: &[u8]) -> Json {
    Json::Number(Vec::from(s))
}

fn js(s: &[u8]) -> Json {
    Json::String(Vec::from(s))
}

// Fake FS mirroring the oracle fixture trees.
#[derive(Clone, Drop)]
enum Node {
    File(Vec<u8>),
    Dir,
}

type FakeFs = Rc<RefCell<Vec<(Vec<u8>, Node)>>>;

fn fs_get(fs: &FakeFs, path: &[u8]) -> Option<Node> {
    fs.borrow()
        .iter()
        .find(|(p, _)| p.as_slice() == path)
        .map(|(_, n)| n.clone())
}

fn fs_put(fs: &FakeFs, path: &[u8], node: Node) {
    let mut fs = fs.borrow_mut();
    if let Some(slot) = fs.iter_mut().find(|(p, _)| p.as_slice() == path) {
        slot.1 = node;
    } else {
        fs.push((Vec::from(path), node));
    }
}

fn fs_remove_tree(fs: &FakeFs, prefix: &[u8]) {
    fs.borrow_mut().retain(|(p, _)| {
        !(p.as_slice() == prefix
            || (p.len() > prefix.len()
                && &p[..prefix.len()] == prefix
                && p[prefix.len()] == b'/'))
    });
}

fn parent_of(path: &[u8]) -> Vec<u8> {
    crate::filename_util::dirname(path)
}

fn make_host(fs: &FakeFs) -> Host {
    let f1 = fs.clone();
    let f2 = fs.clone();
    let f3 = fs.clone();
    let f4 = fs.clone();
    let f5 = fs.clone();
    let f6 = fs.clone();
    Host {
        stat_is_file: Box::new(move |path: &[u8]| {
            matches!(fs_get(&f1, path), Some(Node::File(_)))
        }),
        read_file: Box::new(move |path: &[u8]| match fs_get(&f2, path) {
            Some(Node::File(content)) => Ok(content),
            Some(Node::Dir) => {
                let mut msg = Vec::from(path);
                msg.extend_from_slice(b": Is a directory");
                Err(FsError::Sys(msg))
            }
            None => {
                let mut msg = Vec::from(path);
                msg.extend_from_slice(b": No such file or directory");
                Err(FsError::Sys(msg))
            }
        }),
        file_exists: Box::new(move |path: &[u8]| fs_get(&f3, path).is_some()),
        exists: Box::new(move |path: &[u8]| {
            path == b"/" || path == b"/tmp" || fs_get(&f4, path).is_some()
        }),
        mkdir: Box::new(move |path: &[u8]| {
            if fs_get(&f5, path).is_some() {
                return Err(FsError::Unix {
                    kind: UnixKind::Other,
                    message: b"File exists".to_vec(),
                });
            }
            let parent = parent_of(path);
            if parent == b"/" || parent == b"/tmp" || fs_get(&f5, &parent).is_some() {
                fs_put(&f5, path, Node::Dir);
                Ok(())
            } else {
                Err(FsError::Unix {
                    kind: UnixKind::Other,
                    message: b"No such file or directory".to_vec(),
                })
            }
        }),
        write_file: Box::new(move |path: &[u8], content: &[u8]| {
            match fs_get(&f6, path) {
                Some(Node::Dir) => {
                    let mut msg = Vec::from(path);
                    msg.extend_from_slice(b": Is a directory");
                    Err(FsError::Sys(msg))
                }
                _ => {
                    let parent = parent_of(path);
                    match fs_get(&f6, &parent) {
                        Some(Node::Dir) => {
                            fs_put(&f6, path, Node::File(Vec::from(content)));
                            Ok(())
                        }
                        Some(Node::File(_)) => {
                            let mut msg = Vec::from(path);
                            msg.extend_from_slice(b": Not a directory");
                            Err(FsError::Sys(msg))
                        }
                        None => {
                            if parent == b"/tmp" {
                                fs_put(&f6, path, Node::File(Vec::from(content)));
                                Ok(())
                            } else {
                                let mut msg = Vec::from(path);
                                msg.extend_from_slice(b": No such file or directory");
                                Err(FsError::Sys(msg))
                            }
                        }
                    }
                }
            }
        }),
        current_config_dir: Box::new(|| b"/tmp/xhj_rattle27_cfg".to_vec()),
    }
}

fn fs_read(fs: &FakeFs, path: &[u8]) -> Vec<u8> {
    match fs_get(fs, path) {
        Some(Node::File(content)) => content,
        _ => panic!("fs_read missing"),
    }
}

fn oidc_json(name: &[u8]) -> Vec<u8> {
    let mut out = b"{\"type\":\"oidc\",\"name\":\"".to_vec();
    out.extend_from_slice(name);
    out.extend_from_slice(b"\",\"issuer\":\"https://iss.example/\",\"client_id\":\"cid\",\"scope\":\"openid email\",\"token\":\"id\",\"callback_port\":8400}");
    out
}

fn show_info(info: &Info) -> Vec<u8> {
    match info {
        Info::Oidc(o) => format!(
            "oidc:{}|{}|{}|{}|{}|{}|{}",
            String::from_utf8_lossy(&o.name),
            String::from_utf8_lossy(&o.issuer),
            String::from_utf8_lossy(&o.client_id),
            o.client_secret
                .as_ref()
                .map(|s| String::from_utf8_lossy(s).into_owned())
                .unwrap_or_else(|| "-".to_string()),
            o.scope
                .as_ref()
                .map(|s| String::from_utf8_lossy(s).into_owned())
                .unwrap_or_else(|| "-".to_string()),
            match o.token {
                Some(identity_wire::TokenKind::Id) => "id",
                Some(identity_wire::TokenKind::Access) => "access",
                None => "-",
            },
            o.callback_port
                .map(|n| n.to_string())
                .unwrap_or_else(|| "-".to_string())
        )
        .into_bytes(),
        Info::Command(c) => {
            let mut out = b"cmd:".to_vec();
            out.extend_from_slice(&c.command_name);
            out.push(b':');
            for (i, arg) in c.argv.iter().enumerate() {
                if i > 0 {
                    out.push(b',');
                }
                out.extend_from_slice(arg);
            }
            out
        }
    }
}

fn show_method(method: &Method<Vec<u8>>) -> Vec<u8> {
    match method {
        Method::KeyMethod { label, .. } => {
            let mut out = b"key:".to_vec();
            out.extend_from_slice(label.as_deref().unwrap_or(b"-"));
            out
        }
        Method::OAuthMethod { id, label, .. } => {
            let mut out = b"oauth:".to_vec();
            out.extend_from_slice(id);
            out.push(b':');
            out.extend_from_slice(label);
            out
        }
        Method::CommandMethod { id, label, command } => {
            let mut out = b"cmd:".to_vec();
            out.extend_from_slice(id);
            out.push(b':');
            out.extend_from_slice(label);
            out.push(b':');
            for (i, arg) in command.iter().enumerate() {
                if i > 0 {
                    out.push(b',');
                }
                out.extend_from_slice(arg);
            }
            out
        }
        Method::ExternalMethod { id, label, .. } => {
            let mut out = b"ext:".to_vec();
            out.extend_from_slice(id);
            out.push(b':');
            out.extend_from_slice(label);
            out
        }
        Method::EnvMethod { names } => {
            let mut out = b"env:".to_vec();
            for (i, name) in names.iter().enumerate() {
                if i > 0 {
                    out.push(b',');
                }
                out.extend_from_slice(name);
            }
            out
        }
    }
}

fn show_conn(conn: &Connection) -> Vec<u8> {
    match conn {
        Connection::CredentialConnection {
            id,
            label,
            method_name,
            status,
            identity,
        } => {
            let mut out = b"cred:".to_vec();
            out.extend_from_slice(id);
            out.push(b'|');
            out.extend_from_slice(label);
            out.push(b'|');
            out.extend_from_slice(method_name);
            out.push(b'|');
            out.extend_from_slice(
                status.as_ref().map(|s| s.message.as_slice()).unwrap_or(b"-"),
            );
            out.push(b'|');
            out.extend_from_slice(identity.as_deref().unwrap_or(b"-"));
            out
        }
        Connection::EnvConnection { name, .. } => {
            let mut out = b"env:".to_vec();
            out.extend_from_slice(name);
            out
        }
    }
}

fn join(parts: &[Vec<u8>], sep: &[u8]) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.extend_from_slice(sep);
        }
        out.extend_from_slice(part);
    }
    out
}

fn slice27_run() {
    // ---- jsonc_edit ----
    je("je01", b"{}", &[b"a"], num(b"1"));
    je("je02", b"{ /* c */ }", &[b"a"], js(b"x"));
    je("je03", b"{\n  \"a\": 1\n}\n", &[b"b"], Json::Bool(true));
    je("je04", b"{\n  \"a\": 1,\n}\n", &[b"b"], Json::Null);
    je("je05", b"{\"a\":1,\"a\":2}", &[b"a"], num(b"9"));
    je(
        "je06",
        b"{\"a\":{\"b\":1}}",
        &[b"a", b"c"],
        Json::Array(vec![
            num(b"1"),
            Json::Object(vec![(b"x".to_vec(), Json::Bool(false))]),
        ]),
    );
    je("je07", b"{\"a\":5}", &[b"a", b"b", b"c"], js(b"v"));
    je("je08", b"{}", &[b"a", b"b"], Json::Object(Vec::new()));
    je("je09", b"{\"z\":0}", &[b"a", b"b"], Json::Array(Vec::new()));
    je("je10", b"{\"z\":0,}", &[b"a", b"b"], num(b"3"));
    je("je11", b"[1,2]", &[b"a"], num(b"1"));
    je("je12", b"", &[b"a"], num(b"1"));
    je("je13", b"not json", &[b"a"], num(b"1"));
    je("je14", b"{\"a\":1}", &[], num(b"1"));
    je("je15", b"// hi\n{\"a\": /* mid */ 1} // tail", &[b"a"], js(b"s"));
    je("je16", b"{\"a\\nb\":1}", &[b"a\nb"], num(b"2"));
    je("je17", b"{\"a\\\\b\":1}", &[b"a\\b"], num(b"2"));
    je("je18", b"{\"\\u0061\":1}", &[b"a"], num(b"2"));
    je("je19", b"{\"a\":[1,{\"b\":2}],\"c\":3}", &[b"c"], num(b"4"));
    je("je20", b"{\"a\":\"}not end\",\"b\":1}", &[b"b"], num(b"2"));
    je("je21", b"{\"a\":1", &[b"b"], num(b"2"));
    je("je22", b"{\"a\" 1}", &[b"a"], num(b"2"));
    je("je23", b"{a:1}", &[b"a"], num(b"2"));
    je(
        "je24",
        b"{\"a\":1,}",
        &[b"a"],
        Json::Object(vec![(b"k".to_vec(), Json::Array(vec![Json::Array(Vec::new())]))]),
    );
    je("je25", b"  {\"a\":1}  ", &[b"b"], num(b"2"));
    je("je26", b"{\"a\":{\"b\":{\"c\":1}}}", &[b"a", b"b", b"d"], js(b"deep"));
    je("je27", b"{\"a\":[{\"b\":1}]}", &[b"a", b"b"], num(b"2"));
    jr("jr01", b"{\n  \"a\": 1,\n  \"b\": 2\n}\n", &[b"a"]);
    jr("jr02", b"{\n  \"a\": 1,\n  \"b\": 2\n}\n", &[b"b"]);
    jr("jr03", b"{\"a\":1,\"b\":2}", &[b"a"]);
    jr("jr04", b"{\"a\":1,\"b\":2}", &[b"b"]);
    jr("jr05", b"{\"a\":1}", &[b"a"]);
    jr("jr06", b"{\n  \"a\": 1\n}\n", &[b"a"]);
    jr("jr07", b"{\"a\":1,\"a\":2,\"b\":3}", &[b"a"]);
    jr("jr08", b"{\"a\":1}", &[b"zz"]);
    jr("jr09", b"[1]", &[b"a"]);
    jr("jr10", b"{\"a\":5}", &[b"a", b"b"]);
    jr("jr11", b"{\"a\":{\"b\":1,\"c\":2}}", &[b"a", b"b"]);
    jr("jr12", b"{\"a\":1} ", &[]);
    jr("jr13", b"{\n  // keep\n  \"a\": 1,\n  \"b\": 2\n}", &[b"a"]);
    jr("jr14", b"{\"a\":1,\"b\":2,}", &[b"b"]);
    jr("jr15", b"{\"a\":1,\"b\":2,}", &[b"a"]);
    jr("jr16", b"not json", &[b"a"]);
    jr("jr17", b"{\"a\":1,\"b\":2} garbage", &[b"a"]);
    jr("jr18", b"{\r\n  \"a\": 1,\r\n  \"b\": 2\r\n}", &[b"a"]);
    jr("jr19", b"{\"a\" : 1 , \"b\" : 2}", &[b"a"]);
    jr("jr20", b"{\"a\":[1,2],\"b\":3}", &[b"a"]);

    // ---- config_update pure ----
    ce("ce01", b"[1]", &[b"a", b"b"], Some(js(b"v")));
    ce("ce02", b"[1]", &[b"a"], None);
    ce("ce03", b"{bad", &[b"a"], Some(num(b"1")));
    ce("ce04", b"\"str\"", &[], Some(num(b"1")));
    ce(
        "ce05",
        b"null",
        &[b"a"],
        Some(Json::Object(vec![(b"x".to_vec(), num(b"1"))])),
    );
    cu("cu01", b"{}", b"{\"shell\":\"/bin/zsh\"}");
    cu("cu02", b"{\"shell\":\"/bin/sh\",\"x\":1}", b"{\"shell\":null}");
    cu("cu03", b"{}", b"{\"shell\":null}");
    cu("cu04", b"{}", b"{\"agents\":{\"build\":{\"model\":\"p/m\"}}}");
    cu(
        "cu05",
        b"{\"agents\":{\"build\":{\"model\":\"p/m\",\"variant\":\"v\"}}}",
        b"{\"agents\":{\"build\":{\"model\":null}}}",
    );
    cu(
        "cu06",
        b"{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"ov\",\"keep\":1}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m#fast\"}}}",
    );
    cu(
        "cu07",
        b"{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"ov\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m\"}}}",
    );
    cu(
        "cu08",
        b"{\"mode\":{\"build\":{\"model\":\"old\"}},\"agent\":{\"build\":{\"model\":\"old2\",\"variant\":\"v2\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m#\"}}}",
    );
    cu(
        "cu09",
        b"{\"mode\":{\"build\":{\"model\":\"old\"}},\"agent\":{\"build\":{\"model\":\"old2\"}}}",
        b"{\"agents\":{\"build\":{\"model\":null}}}",
    );
    cu("cu10", b"{\"small_model\":\"p/small\"}", b"{\"agents\":{\"title\":{\"model\":null}}}");
    cu(
        "cu11",
        b"{\"small_model\":\"p/small\",\"agent\":{\"title\":{\"model\":\"old\"}}}",
        b"{\"agents\":{\"title\":{\"model\":null}}}",
    );
    cu(
        "cu12",
        b"{\"agents\":{\"title\":{}},\"small_model\":\"p/small\"}",
        b"{\"agents\":{\"title\":{\"model\":null}}}",
    );
    cu(
        "cu13",
        b"{\"agents\":{\"build\":{}},\"agent\":{\"build\":{\"model\":\"old\"}}}",
        b"{\"agents\":{\"build\":{\"model\":null}}}",
    );
    cu("cu14", b"{}", b"{\"experimental\":{\"mcp_apps\":true,\"env_secrets\":false}}");
    cu(
        "cu15",
        b"{\"experimental\":{\"mcp_apps\":true,\"other\":1}}",
        b"{\"experimental\":{\"mcp_apps\":null}}",
    );
    cu("cu16", b"{}", b"{\"agents\":{\"a\":{\"model\":42},\"b\":{\"other\":1},\"c\":\"x\"}}");
    cu("cu17", b"{bad json", b"{\"shell\":\"x\"}");
    cu("cu18", b"[1,2]", b"{\"shell\":\"x\"}");
    cu("cu19", b"[1,2]", b"{\"agents\":{\"a\":{\"model\":null}}}");
    cu(
        "cu20",
        b"{\"agents\":{\"a\":{\"model\":\"m\"},\"a\":{\"model\":\"m2\"}}}",
        b"{\"agents\":{\"a\":{\"model\":null}}}",
    );
    cu("cu21", b"{\"shell\":\"a\",\"shell\":\"b\"}", b"{\"shell\":null}");
    cu("cu22", b"{}", b"{\"shell\":\"a\",\"shell\":\"b\"}");
    cu(
        "cu23",
        b"{\"agent\":{\"build\":{\"variant\":\"v\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m\"}}}",
    );
    cu(
        "cu24",
        b"{\"agents\":{\"build\":{\"model\":\"m\",\"keep\":true}}}",
        b"{\"agents\":{\"build\":{\"model\":null}}}",
    );
    cu("cu25", b"{}", b"{\"experimental\":\"x\",\"shell\":\"s\"}");
    cu("cu26", b"{}", b"[]");
    cu(
        "cu27",
        b"{\"mode\":{\"build\":\"notobj\"},\"agent\":{\"build\":{\"model\":\"old\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m#v\"}}}",
    );
    cu(
        "cu28",
        b"{\"agents\":{\"build\":\"notobj\"},\"agent\":{\"build\":{\"model\":\"old\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m\"}}}",
    );

    // ---- config_update.update over fake FS ----
    let fs: FakeFs = Rc::new(RefCell::new(Vec::new()));
    let mut host = make_host(&fs);
    let mut lock = UpdateLock::new();
    let dir = b"/tmp/xhj_rattle27_probe_cfg";
    fs_remove_tree(&fs, dir);
    match config_update::update(&mut host, &mut lock, Some(dir), &parse(b"{\"shell\":\"s1\"}")) {
        Ok(f) => {
            p("upd01", &f);
            p("upd01c", &fs_read(&fs, &f));
        }
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd01", &out);
        }
    }
    fs_put(&fs, b"/tmp/xhj_rattle27_probe_cfg/opencode.json", Node::File(b"{\"shell\":\"json\"}\n".to_vec()));
    match config_update::update(&mut host, &mut lock, Some(dir), &parse(b"{\"shell\":\"s2\"}")) {
        Ok(f) => {
            p("upd02", &f);
            p("upd02c", &fs_read(&fs, b"/tmp/xhj_rattle27_probe_cfg/opencode.jsonc"));
            p("upd02j", &fs_read(&fs, b"/tmp/xhj_rattle27_probe_cfg/opencode.json"));
        }
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd02", &out);
        }
    }
    fs.borrow_mut().retain(|(path, _)| path.as_slice() != b"/tmp/xhj_rattle27_probe_cfg/opencode.jsonc");
    match config_update::update(&mut host, &mut lock, Some(dir), &parse(b"{\"shell\":null}")) {
        Ok(f) => {
            p("upd03", &f);
            p("upd03c", &fs_read(&fs, &f));
        }
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd03", &out);
        }
    }
    fs_put(&fs, b"/tmp/xhj_rattle27_probe_cfg/opencode.jsonc", Node::Dir);
    match config_update::update(&mut host, &mut lock, Some(dir), &parse(b"{\"shell\":\"s3\"}")) {
        Ok(f) => {
            p("upd04", &f);
            p("upd04c", &fs_read(&fs, &f));
        }
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd04", &out);
        }
    }

    // ---- identity_wire ----
    let entries: Vec<ConfigEntry> = vec![
        ConfigEntry {
            identities: Some(vec![
                (b"idp".to_vec(), parse(&oidc_json(b"IdP"))),
                (b"bad".to_vec(), parse(b"{\"type\":\"oidc\",\"name\":\"X\"}")),
                (b"cmd".to_vec(), parse(b"{\"type\":\"command\",\"name\":\"Cmd\",\"command\":[\"get\",\"--flag\"]}")),
                (b"cmd2".to_vec(), parse(b"{\"type\":\"command\",\"name\":\"C2\",\"command\":[\"a\",1]}")),
                (b"dup".to_vec(), parse(&oidc_json(b"First"))),
                (b"dup".to_vec(), parse(&oidc_json(b"Second"))),
            ]),
            providers: Some(vec![
                (b"p1".to_vec(), ProviderRef { name: Some(b"Prov One".to_vec()), identity: Some(b"idp".to_vec()) }),
                (b"p2".to_vec(), ProviderRef { name: None, identity: Some(b"cmd".to_vec()) }),
                (b"p3".to_vec(), ProviderRef { name: Some(b"Plain".to_vec()), identity: None }),
                (b"p4".to_vec(), ProviderRef { name: None, identity: Some(b"ghost".to_vec()) }),
            ]),
        },
        ConfigEntry {
            identities: Some(vec![
                (b"idp".to_vec(), parse(&oidc_json(b"IdP2"))),
                (b"bad".to_vec(), parse(&oidc_json(b"NowGood"))),
            ]),
            providers: Some(vec![
                (b"p1".to_vec(), ProviderRef { name: None, identity: Some(b"idp".to_vec()) }),
                (b"p3".to_vec(), ProviderRef { name: None, identity: Some(b"cmd".to_vec()) }),
            ]),
        },
        ConfigEntry { identities: None, providers: None },
    ];
    for (id, info) in identity_wire::configured(&entries) {
        let label = format!("cfg-{}", String::from_utf8_lossy(&id));
        p(&label, &show_info(&info));
    }
    for (id, (identity, name)) in identity_wire::providers(&entries) {
        let label = format!("prv-{}", String::from_utf8_lossy(&id));
        let mut out = identity;
        out.push(b'|');
        out.extend_from_slice(name.as_deref().unwrap_or(b"-"));
        p(&label, &out);
    }
    let mut groups = identity_wire::shared_groups(&entries, b"p1");
    pi("grp-n", groups.len() as i64);
    for group in groups.iter_mut() {
        p("grp-name", &group.identity_name);
        p("grp-int", &group.shared_integration_id);
        let cred = |md: Option<Vec<(Vec<u8>, Json)>>| Value::OAuth {
            method_id: b"oidc".to_vec(),
            refresh: b"r".to_vec(),
            access: b"a".to_vec(),
            expires: 0,
            metadata: md,
        };
        let meta = |pairs: &[(&[u8], &[u8])]| {
            Some(
                pairs
                    .iter()
                    .map(|(k, v)| (Vec::from(*k), js(v)))
                    .collect::<Vec<(Vec<u8>, Json)>>(),
            )
        };
        let mut show = |label: &str, c: &Value| match (group.status_of)(c) {
            None => p(label, b"<none>"),
            Some(s) => {
                let mut out = s.message;
                out.push(b'|');
                out.extend_from_slice(s.url.as_deref().unwrap_or(b"-"));
                p(label, &out);
            }
        };
        show("grp-st-none", &cred(meta(&[(b"issuer", b"https://iss.example"), (b"client_id", b"cid"), (b"idToken", b"x.y.z")])));
        show("grp-st-noid", &cred(meta(&[(b"issuer", b"https://iss.example/"), (b"client_id", b"cid")])));
        let mut rej = meta(&[(b"issuer", b"https://iss.example"), (b"client_id", b"cid"), (b"idToken", b"x.y.z")]).unwrap();
        rej.push((b"rejected".to_vec(), Json::Bool(true)));
        show("grp-st-rej", &cred(Some(rej)));
        show("grp-st-other", &cred(meta(&[(b"issuer", b"https://other"), (b"client_id", b"cid")])));
        show("grp-st-key", &Value::Key { key: b"k".to_vec(), metadata: None });
    }
    pi("grp-p2", identity_wire::shared_groups(&entries, b"p2").len() as i64);
    pi("grp-p4", identity_wire::shared_groups(&entries, b"p4").len() as i64);
    pi("grp-zz", identity_wire::shared_groups(&entries, b"zz").len() as i64);
    {
        let method: Method<Vec<u8>> = identity_wire::sign_in_method(
            b"idp",
            &identity_wire::Oidc {
                name: b"IdP".to_vec(),
                issuer: b"i".to_vec(),
                client_id: b"c".to_vec(),
                client_secret: None,
                scope: None,
                token: None,
                callback_port: None,
                redirect_uri: None,
            },
        );
        match method {
            Method::OAuthMethod { id, label, form } => {
                let mut out = id;
                out.push(b'|');
                out.extend_from_slice(&label);
                out.push(b'|');
                out.extend_from_slice(if form.is_none() { b"-" } else { b"form" });
                p("sim", &out);
            }
            _ => p("sim", b"other"),
        }
    }
    let item = |id: &[u8], name: &[u8]| ConnectIntegration::<Vec<u8>> {
        id: Vec::from(id),
        name: Vec::from(name),
        metadata_source: Some(b"src".to_vec()),
        methods: vec![Method::KeyMethod { label: Some(b"Key".to_vec()), form: None }],
        connections: vec![Connection::EnvConnection { name: b"ENV1".to_vec(), status: None }],
        experimental_status: Some(Status { message: b"old".to_vec(), url: Some(b"u".to_vec()) }),
    };
    let integrations = vec![
        item(b"p1", b"Orig1"),
        item(b"p2", b"Orig2"),
        item(b"p3", b"Orig3"),
        item(b"p4", b"Orig4"),
        item(b"zz", b"OrigZ"),
    ];
    let jwt: &[u8] = b"e30.eyJlbWFpbCI6ImFAYi5jIn0.sig";
    let saved_cred = Value::OAuth {
        method_id: b"oidc".to_vec(),
        refresh: b"r".to_vec(),
        access: b"a".to_vec(),
        expires: 0,
        metadata: Some(vec![
            (b"issuer".to_vec(), js(b"https://iss.example")),
            (b"client_id".to_vec(), js(b"cid")),
            (b"idToken".to_vec(), js(jwt)),
        ]),
    };
    let run_reg = |label: &str,
                   required: bool,
                   credentials: &mut dyn FnMut(&[u8]) -> Option<Value>,
                   credential_entries: &mut dyn FnMut(&[u8]) -> Vec<Entry>| {
        for it in identity_wire::register_connect(
            &entries,
            required,
            credentials,
            credential_entries,
            integrations.clone(),
        ) {
            let mut out = it.name.clone();
            out.extend_from_slice(b"||");
            out.extend_from_slice(&join(
                &it.methods.iter().map(show_method).collect::<Vec<_>>(),
                b";",
            ));
            out.extend_from_slice(b"||");
            out.extend_from_slice(&join(
                &it.connections.iter().map(show_conn).collect::<Vec<_>>(),
                b";",
            ));
            out.extend_from_slice(b"||");
            match &it.experimental_status {
                None => out.push(b'-'),
                Some(s) => {
                    out.extend_from_slice(&s.message);
                    out.push(b'|');
                    out.extend_from_slice(s.url.as_deref().unwrap_or(b"-"));
                }
            }
            let label = format!("{}-{}", label, String::from_utf8_lossy(&it.id));
            p(&label, &out);
        }
    };
    run_reg("reg1", true, &mut |_| None, &mut |_| Vec::new());
    {
        let saved = saved_cred.clone();
        run_reg(
            "reg2",
            true,
            &mut move |id: &[u8]| {
                if id == b"identity:idp" {
                    Some(saved.clone())
                } else {
                    None
                }
            },
            &mut |_| Vec::new(),
        );
    }
    {
        let saved = saved_cred.clone();
        let saved2 = saved_cred.clone();
        run_reg(
            "reg3",
            false,
            &mut move |_| Some(saved.clone()),
            &mut move |id: &[u8]| {
                if id == b"identity:idp" {
                    vec![
                        Entry {
                            id: b"e1".to_vec(),
                            integration_id: Vec::from(id),
                            label: b"L1".to_vec(),
                            active: false,
                            value: Value::Key { key: b"k".to_vec(), metadata: None },
                        },
                        Entry {
                            id: b"e2".to_vec(),
                            integration_id: Vec::from(id),
                            label: b"L2".to_vec(),
                            active: true,
                            value: saved2.clone(),
                        },
                    ]
                } else {
                    Vec::new()
                }
            },
        );
    }
    // provider_headers + service (fake create_service mirror)
    let saves: Rc<RefCell<Vec<(Vec<u8>, Vec<u8>)>>> = Rc::new(RefCell::new(Vec::new()));
    let saves2 = saves.clone();
    let saved_for_svc = saved_cred.clone();
    let create: Box<
        dyn FnMut(
                (),
                Vec<(Vec<u8>, Info)>,
                Box<dyn FnMut(&[u8]) -> Option<Value> + Drop>,
                Box<dyn FnMut(&[u8], Value) + Drop>,
            ) -> Service
            + Drop,
    > = Box::new(move |_env: (),
                           identities: Vec<(Vec<u8>, Info)>,
                           mut credentials: Box<dyn FnMut(&[u8]) -> Option<Value> + Drop>,
                           mut save: Box<dyn FnMut(&[u8], Value) + Drop>|
          -> Service {
        let ids = Rc::new(identities);
        let ids2 = ids.clone();
        Service {
            get: Box::new(move |id: &[u8]| {
                ids.iter().find(|(n, _)| n.as_slice() == id).map(|(_, i)| i.clone())
            }),
            token: Box::new(move |id: &[u8]| {
                match ids2.iter().find(|(n, _)| n.as_slice() == id) {
                    None => Err(identity_wire::Error::NotFound(Vec::from(id))),
                    Some((_, info)) => {
                        let saved = credentials(&identity_wire::integration_id(id));
                        save(
                            &identity_wire::integration_id(id),
                            Value::Key {
                                key: {
                                    let mut k = b"renewed:".to_vec();
                                    k.extend_from_slice(id);
                                    k
                                },
                                metadata: None,
                            },
                        );
                        let mut out = b"tok:".to_vec();
                        out.extend_from_slice(id);
                        out.push(b':');
                        out.extend_from_slice(&identity_wire::name_of(info));
                        out.push(b':');
                        out.extend_from_slice(if saved.is_some() { b"saved" } else { b"none" });
                        Ok(out)
                    }
                }
            }),
            headers: Box::new(move |headers: Option<&[(Vec<u8>, Vec<u8>)]>| {
                match headers {
                    None => Ok(None),
                    Some(headers) => Ok(Some(
                        headers
                            .iter()
                            .map(|(k, v)| {
                                (
                                    k.clone(),
                                    identity_wire::fill_value(
                                        &[(b"idp".to_vec(), b"FILLED".to_vec())],
                                        v,
                                    ),
                                )
                            })
                            .collect(),
                    )),
                }
            }),
        }
    });
    let mut svc = identity_wire::service(
        create,
        (),
        &entries,
        Box::new(move |_| Some(saved_for_svc.clone())),
        Box::new(move |id: &[u8], v: Value| {
            saves2
                .borrow_mut()
                .push((Vec::from(id), crate::credential::method_name(&v)));
        }),
    );
    let show_headers = |label: &str,
                        result: Result<Vec<(Vec<u8>, Vec<u8>)>, identity_wire::Error>| {
        match result {
            Ok(hs) => {
                let parts: Vec<Vec<u8>> = hs
                    .iter()
                    .map(|(k, v)| {
                        let mut out = k.clone();
                        out.push(b'=');
                        out.extend_from_slice(v);
                        out
                    })
                    .collect();
                p(label, &join(&parts, b";"));
            }
            Err(e) => {
                let mut out = b"ERR:".to_vec();
                out.extend_from_slice(&identity_wire::error_message(&e));
                p(label, &out);
            }
        }
    };
    show_headers(
        "ph1",
        identity_wire::provider_headers(
            &mut svc,
            b"idp",
            Some(&[
                (b"X-A".to_vec(), b"v {identity:idp}".to_vec()),
                (b"Authorization".to_vec(), b"old".to_vec()),
            ]),
        ),
    );
    show_headers(
        "ph2",
        identity_wire::provider_headers(
            &mut svc,
            b"idp",
            Some(&[
                (b"authorization".to_vec(), b"old".to_vec()),
                (b"X-B".to_vec(), b"plain".to_vec()),
            ]),
        ),
    );
    show_headers("ph3", identity_wire::provider_headers(&mut svc, b"idp", None));
    show_headers("ph4", identity_wire::provider_headers(&mut svc, b"ghost", None));
    for (id, m) in saves.borrow().iter() {
        let mut out = id.clone();
        out.push(b'|');
        out.extend_from_slice(m);
        p("save", &out);
    }
    let mk_remote = |url: &[u8], oauth: OauthSetting, identity: Option<&[u8]>| {
        McpServer::Remote {
            url: Vec::from(url),
            oauth,
            identity: identity.map(Vec::from),
        }
    };
    let show_reg = |label: &str, name: &[u8], server: &McpServer| {
        po(
            &format!("{}-cred", label),
            identity_wire::mcp_credentials_integration(name, server),
        );
        match identity_wire::mcp_registration::<Vec<u8>>(&entries, name, server) {
            None => p(&format!("{}-reg", label), b"<none>"),
            Some(r) => {
                let mut out = r.integration_id;
                out.push(b'|');
                out.extend_from_slice(&show_method(&r.method));
                out.push(b'|');
                out.extend_from_slice(r.identity.as_deref().unwrap_or(b"-"));
                p(&format!("{}-reg", label), &out);
            }
        }
    };
    show_reg("mcp1", b"srv", &mk_remote(b"https://m.example/mcp", OauthSetting::Default, Some(b"idp")));
    show_reg("mcp2", b"srv", &mk_remote(b"https://m.example/mcp", OauthSetting::Default, Some(b"cmd")));
    show_reg("mcp3", b"srv", &mk_remote(b"https://m.example/mcp", OauthSetting::Default, Some(b"ghost")));
    show_reg("mcp4", b"srv", &mk_remote(b"https://m.example/mcp", OauthSetting::Default, None));
    show_reg("mcp5", b"srv", &mk_remote(b"https://m.example/mcp", OauthSetting::Disabled, None));
    show_reg("mcp6", b"srv", &mk_remote(b"https://m.example/mcp", OauthSetting::Disabled, Some(b"idp")));
    show_reg("mcp7", b"srv", &McpServer::Local { command: vec![b"run".to_vec()] });

    // ---- tui_util segment ----
    let widths: Vec<&[u8]> = vec![
        b"",
        b"hello",
        b"\xe4\xbd\xa0\xe5\xa5\xbd",
        b"a\xe4\xbd\xa0b",
        b"\x1b[31mred\x1b[0m",
        b"\x1b]8;;http://x\x07link\x1b]8;;\x07",
        b"\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbf",
        b"\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9",
        b"1\xef\xb8\x8f\xe2\x83\xa3",
        b"\xe2\x9d\xa4\xef\xb8\x8f",
        b"a\xef\xb8\x8f",
        b"\xf0\x9f\x87\xba\xf0\x9f\x87\xb8",
        b"\xf0\x9f\x87\xba",
        b"\xff\xfe",
        b"a\tb",
        b"\xe2\x80\x8d",
        b"\xe2\x80\x8c",
        b"\xcc\x81",
        b"\xe3\x82\xa2",
        b"\xe1\x84\x80",
        b"\xe1\x85\xa1",
        b"\xe2\x86\xa9",
        b"\x1b[31",
        b"\x1b]unterminated",
        b"\x1bx",
        b"caf\xc3\xa9",
    ];
    for (i, s) in widths.iter().enumerate() {
        pi(&format!("tw{:02}", i), tui_util::string_width(s));
    }
    for (i, s) in widths.iter().enumerate() {
        p(&format!("ta{:02}", i), &tui_util::strip_ansi(s));
    }
    for cp in [
        0, 9, 31, 32, 0x300, 0x301, 0x1100, 0x115F, 0x1160, 0x11FF, 0x200C, 0x200D,
        0x29C9, 0x4E00, 0x9FFF, 0xA000, 0xFF01, 0x1F600, 0x7F, 0xAD, 0xFFFD,
    ] {
        pi(&format!("cpw-{:x}", cp), tui_util::cp_width(cp));
    }
    p("tc1", &tui_util::titlecase(b"hello world-foo_bar 2fast x"));
    p("tc2", &tui_util::titlecase(b""));
    p("tc3", &tui_util::titlecase(b"\xc3\xa9tude na\xc3\xafve"));
    for n in [0.0, 5.0, 999.0, 1000.0, 1500.0, 999949.0, 999950.0, 1234567.0, 2.5, -3.0, 1e20, 0.1] {
        p("ln", &tui_util::locale_number(n));
    }
    let takes: Vec<(&[u8], i64)> = vec![
        (b"hello world", 5),
        (b"hello", 5),
        (b"hello", 0),
        (b"hello", -1),
        (b"\xe4\xbd\xa0\xe5\xa5\xbd\xe4\xb8\x96\xe7\x95\x8c", 5),
        (b"\x1b[31mhello world\x1b[0m", 5),
        (b"\x1b[31mhi\x1b[0m", 5),
        (b"ab\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbfcd", 3),
        (b"abcdef", 3),
    ];
    for (i, (s, w)) in takes.iter().enumerate() {
        p(&format!("tk{:02}", i), &tui_util::take_width(s, *w));
    }
    for (i, (s, w)) in takes.iter().enumerate() {
        p(&format!("te{:02}", i), &tui_util::take_end_width(s, *w));
    }
    for (i, (s, w)) in [
        (&b"verylongfilename.txt"[..], 10),
        (&b"a.txt"[..], 10),
        (&b".hiddenlongname"[..], 8),
        (&b"noextlongname"[..], 6),
        (&b"x.tar.gz"[..], 5),
        (&b"longname.verylongext"[..], 8),
        (&b"ab"[..], 1),
        (&b"abcdef"[..], 0),
        (&b"\xe4\xbd\xa0\xe5\xa5\xbd.txt"[..], 6),
    ]
    .iter()
    .enumerate()
    {
        p(&format!("tb{:02}", i), &tui_util::truncate_basename(s, *w));
    }
    for (i, (s, w)) in [
        (&b"/home/user/projects/opencode/src/main.ml"[..], 38),
        (&b"/home/user/projects/opencode/src/main.ml"[..], 20),
        (&b"/a/b/c"[..], 38),
        (&b"relative/path/to/file.txt"[..], 15),
        (&b"C:\\Users\\name\\projects\\file.txt"[..], 20),
        (&b"\\\\server\\share\\dir\\file.txt"[..], 20),
        (&b"//server/share/dir/file.txt"[..], 20),
        (&b"/verylongsinglecomponentname"[..], 10),
        (&b"file.txt"[..], 4),
        (&b"/a/verylongbasenameindeed.txt"[..], 15),
        (&b"a\\b\\c\\d.txt"[..], 10),
        (&b"/x/y/z"[..], 3),
        (&b"/x/y/z"[..], 0),
    ]
    .iter()
    .enumerate()
    {
        p(&format!("tf{:02}", i), &tui_util::truncate_file_path(s, *w));
    }
    for (i, (w, s)) in [
        (5, &b"hello world foo"[..]),
        (5, &b"helloworld"[..]),
        (5, &b"hi\nthere you"[..]),
        (1, &b"ab cd"[..]),
        (10, &b""[..]),
        (10, &b"\n"[..]),
        (3, &b"a b c d"[..]),
        (4, &b"\xe4\xbd\xa0\xe5\xa5\xbd\xe4\xb8\x96\xe7\x95\x8cx"[..]),
        (5, &b"hello  world"[..]),
        (0, &b"abc"[..]),
        (5, &b"hello\n"[..]),
    ]
    .iter()
    .enumerate()
    {
        let rows: Vec<Vec<u8>> = tui_util::wrap_rows(*w, s)
            .iter()
            .map(|(a, b)| format!("{}-{}", a, b).into_bytes())
            .collect();
        p(&format!("wr{:02}", i), &join(&rows, b","));
    }
    for (i, (w, s, c)) in [
        (5, &b"hello world"[..], 0),
        (5, &b"hello world"[..], 5),
        (5, &b"hello world"[..], 6),
        (5, &b"hello world"[..], 11),
        (5, &b"hello"[..], 5),
        (5, &b"hi\nthere"[..], 3),
        (5, &b"hi\nthere"[..], 99),
        (5, &b"hi"[..], -1),
    ]
    .iter()
    .enumerate()
    {
        let (r, col) = tui_util::wrap_cursor(*w, s, *c);
        p(&format!("wc{:02}", i), format!("{},{}", r, col).as_bytes());
    }
    for (i, (s, w)) in [
        (&b"hello world"[..], 5),
        (&b"hello"[..], 5),
        (&b"hello"[..], 1),
        (&b"hello"[..], 0),
        (&b"\xe4\xbd\xa0\xe5\xa5\xbd\xe4\xb8\x96"[..], 4),
    ]
    .iter()
    .enumerate()
    {
        p(&format!("twd{:02}", i), &tui_util::truncate_width(s, *w));
    }
    for (i, (s, w)) in [
        (&b"abcdefghij"[..], 5),
        (&b"abc"[..], 5),
        (&b"abcdef"[..], 1),
        (&b"abcdef"[..], 2),
        (&b"abcdef"[..], 0),
        (&b"\xe4\xbd\xa0\xe5\xa5\xbd\xe4\xb8\x96\xe7\x95\x8c"[..], 3),
    ]
    .iter()
    .enumerate()
    {
        p(&format!("tm{:02}", i), &tui_util::truncate_middle(s, *w));
    }
    for (i, s) in [
        &b"C:\\x"[..],
        &b"c:/x"[..],
        &b"\\\\srv\\share"[..],
        &b"/unix"[..],
        &b"C:x"[..],
        &b"ab:\\x"[..],
        &b""[..],
    ]
    .iter()
    .enumerate()
    {
        pb(&format!("wp{:02}", i), tui_util::windows_path(s));
    }
    let fp = |label: &str,
              home: Option<&[u8]>,
              forward: bool,
              base: &[u8],
              input: Option<&[u8]>| {
        p(label, &tui_util::format_path(home, forward, base, input));
    };
    fp("fp01", None, false, b"/home/u/proj", Some(b"src/main.ml"));
    fp("fp02", None, false, b"/home/u/proj", Some(b"/home/u/proj/src/main.ml"));
    fp("fp03", None, false, b"/home/u/proj", Some(b"/home/u/other/x"));
    fp("fp04", Some(b"/home/u"), false, b"/home/u/proj", Some(b"/home/u/other/x"));
    fp("fp05", Some(b"/home/u"), false, b"/home/u/proj", Some(b"/etc/passwd"));
    fp("fp06", None, false, b"/home/u/proj", Some(b"/home/u/proj"));
    fp("fp07", None, false, b"/home/u/proj", None);
    fp("fp08", None, false, b"/home/u/proj", Some(b""));
    fp("fp09", None, false, b"C:\\Users\\u\\proj", Some(b"src\\main.ml"));
    fp("fp10", None, false, b"C:\\Users\\u\\proj", Some(b"D:\\other\\x"));
    fp("fp11", None, true, b"C:\\Users\\u\\proj", Some(b"src\\main.ml"));
    fp("fp12", None, false, b"/home/u/proj", Some(b"C:\\win\\path"));
    fp("fp13", None, true, b"/home/u/proj", Some(b"C:\\win\\path"));
    fp("fp14", None, false, b"/a/b/c", Some(b"../d/./e/../f"));
    fp("fp15", Some(b"/home/u"), false, b"/home/u/proj", Some(b"/home/u"));
    fp("fp16", Some(b"/home/u"), false, b"/x", Some(b"/home/u2/x"));
    p("ah1", &tui_util::abbreviate_home(b"", b"/x/y"));
    p("ah2", &tui_util::abbreviate_home(b"C:\\Users\\u", b"C:\\Users\\u\\docs\\a"));
    p("ah3", &tui_util::abbreviate_home(b"C:\\Users\\u", b"D:\\Users\\u\\docs"));

    // ---- extras beyond probe ----
    je("jx01", b"{\"a\":[1,2},\"b\":3}", &[b"b"], num(b"4"));
    je("jx02", b"{\"a\":/* } */1,\"b\":2}", &[b"b"], num(b"3"));
    je("jx03", b"{\"a\":1//x\n,\"b\":2}", &[b"b"], num(b"3"));
    je("jx04", b"{\"a\":}", &[b"a"], num(b"1"));
    je("jx05", b"{\"a\":}", &[b"b"], num(b"1"));
    jr("jx06", b"{\"a\":}", &[b"a"]);
    je("jx07", b"{\"a\":1,}", &[b"a", b"b"], num(b"2"));
    je(
        "jx08",
        b"{}",
        &[b"a", b"b", b"c"],
        Json::Array(vec![Json::Object(Vec::new())]),
    );
    jr("jx09", b"{\"a\":{\"b\":1},\"c\":2}", &[b"a", b"b"]);
    jr("jx10", b"{\"a\":1,\"b\":2}", &[b"a", b"b"]);
    cu(
        "cx01",
        b"{\"agents\":{\"build\":{\"model\":\"p/m#v\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"q/n#w\"}}}",
    );
    cu(
        "cx02",
        b"{\"agent\":{\"build\":{\"model\":\"old\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"#onlyvariant\"}}}",
    );
    cu(
        "cx03",
        b"{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"v\"}}}",
        b"{\"agents\":{\"build\":{\"model\":\"p/m#a#b\"}}}",
    );
    cu("cx04", b"{\"small_model\":42}", b"{\"agents\":{\"title\":{\"model\":null}}}");
    cu(
        "cx05",
        b"{}",
        b"{\"shell\":\"s\",\"agents\":{\"a\":{\"model\":\"m\"}},\"experimental\":{\"env_secrets\":true}}",
    );
    cu(
        "cx06",
        b"{\"experimental\":{}}",
        b"{\"experimental\":{\"mcp_apps\":null,\"env_secrets\":null}}",
    );
    // update: directory is a file
    let fdir = b"/tmp/xhj_rattle27_cfgfile";
    fs_remove_tree(&fs, fdir);
    fs_put(&fs, fdir, Node::File(b"x".to_vec()));
    match config_update::update(&mut host, &mut lock, Some(fdir), &parse(b"{\"shell\":\"s\"}")) {
        Ok(f) => p("upd05", &f),
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd05", &out);
        }
    }
    // update: nested fresh directory
    fs_remove_tree(&fs, b"/tmp/xhj_rattle27_nested");
    match config_update::update(
        &mut host,
        &mut lock,
        Some(b"/tmp/xhj_rattle27_nested/a/b"),
        &parse(b"{\"shell\":\"s\"}"),
    ) {
        Ok(f) => {
            p("upd06", &f);
            p("upd06c", &fs_read(&fs, &f));
        }
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd06", &out);
        }
    }
    // update: malformed existing candidate
    let mdir = b"/tmp/xhj_rattle27_malformed";
    fs_remove_tree(&fs, mdir);
    fs_put(&fs, mdir, Node::Dir);
    fs_put(&fs, b"/tmp/xhj_rattle27_malformed/opencode.jsonc", Node::File(b"{bad".to_vec()));
    match config_update::update(&mut host, &mut lock, Some(mdir), &parse(b"{\"shell\":\"s\"}")) {
        Ok(f) => p("upd07", &f),
        Err(e) => {
            let mut out = b"ERR:".to_vec();
            out.extend_from_slice(&e);
            p("upd07", &out);
        }
    }
    p("upd07c", &fs_read(&fs, b"/tmp/xhj_rattle27_malformed/opencode.jsonc"));
    // identity extras
    let show_info2 = |label: &str, j: &[u8]| match identity_wire::info_of_json(&parse(j)) {
        None => p(label, b"<none>"),
        Some(info) => p(label, &show_info(&info)),
    };
    show_info2("ii01", b"{\"type\":\"oidc\",\"name\":\"N\",\"issuer\":\"I\",\"client_id\":\"C\",\"token\":\"bogus\",\"callback_port\":0}");
    show_info2("ii02", b"{\"type\":\"oidc\",\"name\":\"N\",\"issuer\":\"I\",\"client_id\":\"C\",\"token\":\"access\",\"callback_port\":65536,\"client_secret\":\"sec\",\"redirect_uri\":\"http://localhost/cb\"}");
    show_info2("ii03", b"{\"type\":\"oidc\",\"name\":\"N\",\"issuer\":\"I\",\"client_id\":\"C\",\"callback_port\":8400.9}");
    show_info2("ii04", b"{\"type\":\"command\",\"name\":\"N\",\"command\":[]}");
    show_info2("ii05", b"{\"type\":\"command\",\"command\":[\"a\"]}");
    show_info2("ii06", b"{\"type\":\"other\",\"name\":\"N\"}");
    show_info2("ii07", b"[]");
    show_info2("ii08", b"{\"type\":\"oidc\",\"type\":\"command\",\"name\":\"N\",\"command\":[\"a\"]}");
    for (i, hs) in [
        vec![(b"X".to_vec(), b"{identity:a} and {identity:b} and {identity:a}".to_vec())],
        vec![(b"X".to_vec(), b"{identity:} {identity:a".to_vec())],
        vec![(b"X".to_vec(), b"{{identity:a}}".to_vec())],
        vec![
            (b"X".to_vec(), b"no refs".to_vec()),
            (b"Y".to_vec(), b"{identity:b}".to_vec()),
        ],
        vec![(b"X".to_vec(), b"{identity:a}{identity:b}".to_vec())],
    ]
    .iter()
    .enumerate()
    {
        p(
            &format!("ref{}", i),
            &join(&identity_wire::referenced(hs), b","),
        );
        p(
            &format!("fil{}", i),
            &identity_wire::fill_value(
                &[(b"a".to_vec(), b"TA".to_vec()), (b"b".to_vec(), b"TB".to_vec())],
                hs.first().map(|(_, v)| v.as_slice()).unwrap_or(b""),
            ),
        );
    }
    p(
        "err1",
        &identity_wire::error_message(&identity_wire::Error::SignInRequired {
            identity: b"i".to_vec(),
            name: b"N".to_vec(),
            reason: Some(b"Expired".to_vec()),
        }),
    );
    p(
        "err2",
        &identity_wire::error_message(&identity_wire::Error::SignInRequired {
            identity: b"i".to_vec(),
            name: b"N".to_vec(),
            reason: None,
        }),
    );
    p(
        "err3",
        &identity_wire::error_message(&identity_wire::Error::TokenError {
            identity: b"i".to_vec(),
            name: b"N".to_vec(),
            detail: b"boom".to_vec(),
        }),
    );
    // tui extras
    for n in [
        -0.0,
        -1e20,
        999.95,
        0.00001,
        123456789012.0,
        f64::INFINITY,
        f64::NEG_INFINITY,
        0.0 / 0.0,
        -4611686018427387904.0,
        -1e19,
        999999.5,
        1000000.0,
        -1500.0,
        3.14159265358979,
    ] {
        p("lnx", &tui_util::locale_number(n));
    }
    for (i, (s, w)) in [
        (&b"\x1b[31mhello"[..], 3),
        (&b"hello\x1b[31m"[..], 3),
        (&b"\x1b]8;;u\x07hello\x1b]8;;\x07"[..], 3),
        (&b"a\x1b[31mbcdef"[..], 3),
    ]
    .iter()
    .enumerate()
    {
        p(&format!("tkx{}", i), &tui_util::take_width(s, *w));
    }
    for (i, s) in [
        &b"\x1b[1;31mhi\x1b[0m"[..],
        &b"\x1bPz\x1b\\hi"[..],
        &b"a\x1b"[..],
        &b"\xf0\x9f\x87\xba\xf0\x9f\x87\xb8\xf0\x9f\x87\xa8"[..],
    ]
    .iter()
    .enumerate()
    {
        pi(&format!("twx{}", i), tui_util::string_width(s));
    }
    fp("fpx1", None, false, b"/a/b", Some(b"c/../../d"));
    fp("fpx2", None, false, b"relative/base", Some(b"x"));
    fp("fpx3", Some(b"/home/u/"), false, b"/x", Some(b"/home/u/docs"));
    fp("fpx4", None, false, b"C:\\a\\b", Some(b"..\\c"));
    p("ahx1", &tui_util::abbreviate_home(b"/home/u", b"/home/u"));
    p("ahx2", &tui_util::abbreviate_home(b"/home/u", b"/home/u2"));
    for (i, (w, s)) in [
        (5, &b"a  b  c"[..]),
        (2, &b"abcdef"[..]),
        (5, &b"word"[..]),
        (5, &b"  lead"[..]),
        (5, &b"trail  "[..]),
    ]
    .iter()
    .enumerate()
    {
        let rows: Vec<Vec<u8>> = tui_util::wrap_rows(*w, s)
            .iter()
            .map(|(a, b)| format!("{}-{}", a, b).into_bytes())
            .collect();
        p(&format!("wrx{}", i), &join(&rows, b","));
    }
}

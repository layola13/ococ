// tool_output: scenario fragment, assumes hex/p/po/pj and
// crate::tool_output / crate::json / crate::filename_util
// modules declared. Output lines prefixed tool_, mirroring
// oracle_tool.inc. The oracle runs on a real FS fixture at
// /tmp/xhj_rattle17_tool; here a fake FS mirrors the same
// path strings, node kinds, mtimes and Sys_error/Unix_error
// message shapes ("<path>: <strerror>", error_message
// text). Identifier random bytes are the oracle's
// Random.init 42 Random.int 256 sequence, so direct
// identifier_create/file_name lines match byte for byte;
// truncate/save names are normalized (tool_<26> -> tool_ID)
// because the oracle uses the wall clock there, with the
// name shape printed separately. The graphemes closure is
// a test double for the injected Tui_util.graphemes
// contract: strict UTF-8 decode (invalid byte -> U+FFFD
// cluster text) and UAX #29 break rules with subset
// property tables covering this corpus (combining marks,
// variation selectors, keycap, ZWJ emoji,
// regional-indicator pairs, Hangul jamo, Indic
// virama/spacing marks, prepend, control, CRLF); the
// production host supplies the full segmenter. Note the
// oracle extend table has no emoji skin-tone modifiers:
// thumb+modifier is two clusters there (probed), and the
// double matches that.
pub fn run_tool() {
    use crate::filename_util;
    use crate::json::Json;
    use crate::tool_output as tool;
    use crate::tool_output::{Content, Host, HostError, IdentifierState, MkdirError, Result_, T};
    use std::cell::{Cell, RefCell};
    use std::rc::Rc;

    fn norm(s: &[u8]) -> Vec<u8> {
        let n = s.len();
        let mut out: Vec<u8> = Vec::new();
        let mut i = 0usize;
        while i < n {
            if i + 31 <= n && &s[i..i + 5] == b"tool_" {
                out.extend_from_slice(b"tool_ID");
                i += 31;
            } else {
                out.push(s[i]);
                i += 1;
            }
        }
        out
    }

    fn show(label: &str, r: &Result_) {
        for (i, item) in r.content.iter().enumerate() {
            match item {
                Content::Text(t) => {
                    p(&format!("{}_content{}_text", label, i), &norm(t));
                }
                Content::File(j) => {
                    p(
                        &format!("{}_content{}_file", label, i),
                        &crate::json::to_string(j),
                    );
                }
            }
        }
        p(
            &format!("{}_metadata", label),
            &norm(&crate::json::to_string(&Json::Object(r.metadata.clone()))),
        );
    }

    // --- graphemes test double (see header) ---
    fn decode(s: &[u8], i: usize) -> (i64, usize) {
        let n = s.len();
        let cont = |j: usize| j < n && s[j] >= 0x80 && s[j] < 0xC0;
        let c = s[i] as i64;
        if c < 0x80 {
            (c, 1)
        } else if c >= 0xC2 && c < 0xE0 && cont(i + 1) {
            (((c & 0x1F) << 6) | ((s[i + 1] as i64) & 0x3F), 2)
        } else if c >= 0xE0
            && c < 0xF0
            && i + 2 < n
            && cont(i + 1)
            && cont(i + 2)
            && match c {
                0xE0 => s[i + 1] >= 0xA0,
                0xED => s[i + 1] < 0xA0,
                _ => true,
            }
        {
            (
                ((c & 0x0F) << 12)
                    | (((s[i + 1] as i64) & 0x3F) << 6)
                    | ((s[i + 2] as i64) & 0x3F),
                3,
            )
        } else if c >= 0xF0
            && c <= 0xF4
            && i + 3 < n
            && cont(i + 1)
            && cont(i + 2)
            && cont(i + 3)
            && match c {
                0xF0 => s[i + 1] >= 0x90,
                0xF4 => s[i + 1] < 0x90,
                _ => true,
            }
        {
            (
                ((c & 0x07) << 18)
                    | (((s[i + 1] as i64) & 0x3F) << 12)
                    | (((s[i + 2] as i64) & 0x3F) << 6)
                    | ((s[i + 3] as i64) & 0x3F),
                4,
            )
        } else {
            (0xFFFD, 1)
        }
    }

    fn is_extend(cp: i64) -> bool {
        (0x0300..=0x036F).contains(&cp)
            || (0xFE00..=0xFE0F).contains(&cp)
            || cp == 0x20E3
            || cp == 0x093C
            || (0x1AB0..=0x1AFF).contains(&cp)
            || (0x1DC0..=0x1DFF).contains(&cp)
            || (0x20D0..=0x20F0).contains(&cp)
            || (0xFE20..=0xFE2F).contains(&cp)
    }
    fn is_spacing_mark(cp: i64) -> bool {
        cp == 0x093E || cp == 0x0903 || cp == 0x093B
    }
    fn is_prepend(cp: i64) -> bool {
        (0x0600..=0x0605).contains(&cp) || cp == 0x06DD || cp == 0x070F
    }
    fn is_control(cp: i64) -> bool {
        (cp < 0x20 && cp != 0x0D && cp != 0x0A)
            || (0x7F..=0x9F).contains(&cp)
            || cp == 0xAD
            || cp == 0x200B
            || (0x200E..=0x200F).contains(&cp)
            || cp == 0xFEFF
    }
    fn is_pictographic(cp: i64) -> bool {
        (0x1F000..=0x1FAFF).contains(&cp)
            || (0x2600..=0x27BF).contains(&cp)
            || cp == 0xA9
            || cp == 0xAE
    }
    fn is_virama(cp: i64) -> bool {
        [
            0x94D, 0x9CD, 0xA4D, 0xACD, 0xB4D, 0xBCD, 0xC4D, 0xCCD, 0xD4D,
            0xDCA, 0x1039, 0x17D1, 0x17D3, 0x1B45, 0xA98B, 0xA9C0, 0xAAF6,
            0xEB9, 0xEBA, 0x110B9, 0x11133, 0x111C0, 0x11241, 0x11722,
            0x11A47, 0x11C3F, 0x16AF5,
        ]
        .contains(&cp)
    }
    #[derive(Clone, Copy, PartialEq)]
    enum Jamo {
        L,
        V,
        T,
        Lv,
        Lvt,
        Other,
    }
    fn jamo_class(cp: i64) -> Jamo {
        if (0x1100..=0x115F).contains(&cp) || (0xA960..=0xA97C).contains(&cp) {
            Jamo::L
        } else if (0x1160..=0x11FF).contains(&cp)
            || (0xD7B0..=0xD7C6).contains(&cp)
        {
            Jamo::V
        } else if (0x11A8..=0x11FF).contains(&cp)
            || (0xD7FB..=0xD7FF).contains(&cp)
        {
            Jamo::T
        } else if (0xAC00..=0xD7A3).contains(&cp) {
            if (cp - 0xAC00) % 28 == 0 {
                Jamo::Lv
            } else {
                Jamo::Lvt
            }
        } else {
            Jamo::Other
        }
    }

    fn graphemes(s: &[u8]) -> Vec<Vec<u8>> {
        let mut cps: Vec<(i64, Vec<u8>)> = Vec::new();
        let mut i = 0usize;
        while i < s.len() {
            let (cp, step) = decode(s, i);
            let text = if cp == 0xFFFD && step == 1 && s[i] >= 0x80 {
                vec![0xEF, 0xBF, 0xBD]
            } else {
                Vec::from(&s[i..i + step])
            };
            cps.push((cp, text));
            i += step;
        }
        let break_before = |i: usize| -> bool {
            if i == 0 {
                return true;
            }
            let prev = cps[i - 1].0;
            let cp = cps[i].0;
            if prev == 0x0D && cp == 0x0A {
                return false;
            }
            if prev == 0x0D || prev == 0x0A || is_control(prev) {
                return true;
            }
            if cp == 0x0D || cp == 0x0A || is_control(cp) {
                return true;
            }
            match (jamo_class(prev), jamo_class(cp)) {
                (Jamo::L, Jamo::L | Jamo::V | Jamo::Lv | Jamo::Lvt) => {
                    return false;
                }
                (Jamo::Lv | Jamo::V, Jamo::V | Jamo::T) => return false,
                (Jamo::Lvt | Jamo::T, Jamo::T) => return false,
                _ => {}
            }
            if is_extend(cp) || is_virama(cp) || cp == 0x200D {
                return false;
            }
            if is_spacing_mark(cp) {
                return false;
            }
            if is_prepend(prev) {
                return false;
            }
            if is_virama(prev)
                || (is_extend(prev) && i >= 2 && is_virama(cps[i - 2].0))
            {
                return false;
            }
            // GB11: pictographic Extend* ZWJ x pictographic
            if i >= 2 && prev == 0x200D && is_pictographic(cp) {
                let mut j = i - 2;
                loop {
                    let back = cps[j].0;
                    if is_extend(back) {
                        if j == 0 {
                            break;
                        }
                        j -= 1;
                    } else {
                        if is_pictographic(back) {
                            return false;
                        }
                        break;
                    }
                }
            }
            if (0x1F1E6..=0x1F1FF).contains(&cp)
                && (0x1F1E6..=0x1F1FF).contains(&prev)
            {
                let mut count = 0usize;
                let mut j = i;
                while j > 0 {
                    let back = cps[j - 1].0;
                    if (0x1F1E6..=0x1F1FF).contains(&back) {
                        count += 1;
                        j -= 1;
                    } else {
                        break;
                    }
                }
                if count % 2 == 1 {
                    return false;
                }
            }
            true
        };
        let mut clusters: Vec<Vec<u8>> = Vec::new();
        let mut current: Vec<u8> = Vec::new();
        for (i, (_, text)) in cps.iter().enumerate() {
            if break_before(i) && !current.is_empty() {
                clusters.push(current.clone());
                current.clear();
            }
            current.extend_from_slice(text);
        }
        if !current.is_empty() {
            clusters.push(current);
        }
        clusters
    }

    // --- fake FS mirror ---
    #[derive(Clone, Drop)]
    enum Kind {
        Dir,
        File(Vec<u8>),
        Link(Vec<u8>),
    }
    #[derive(Clone, Drop)]
    struct Node {
        kind: Kind,
        mtime: f64,
    }
    type Fs = Rc<RefCell<Vec<(Vec<u8>, Node)>>>;
    fn fs_node(fs: &Fs, path: &[u8]) -> Option<Node> {
        fs.borrow()
            .iter()
            .find(|(p, _)| p.as_slice() == path)
            .map(|(_, n)| n.clone())
    }
    fn fs_put(fs: &Fs, path: &[u8], node: Node) {
        let mut entries = fs.borrow_mut();
        entries.retain(|entry| entry.0.as_slice() != path);
        entries.push((Vec::from(path), node));
    }
    fn fs_resolve(fs: &Fs, path: &[u8]) -> Option<Node> {
        // Follow symlinks (relative target against the link's
        // directory), as Unix.stat/Sys.readdir do.
        let mut current = Vec::from(path);
        for _ in 0..16 {
            match fs_node(fs, &current) {
                Some(Node {
                    kind: Kind::Link(target),
                    ..
                }) => {
                    current = if !target.is_empty() && target[0] == b'/' {
                        target
                    } else {
                        filename_util::concat(&filename_util::dirname(&current), &target)
                    };
                }
                other => return other,
            }
        }
        None
    }
    fn sys_msg(path: &[u8], what: &[u8]) -> HostError {
        let mut message = Vec::from(path);
        message.extend_from_slice(b": ");
        message.extend_from_slice(what);
        HostError::Sys(message)
    }
    fn parent_kind(fs: &Fs, path: &[u8]) -> Option<Kind> {
        fs_resolve(fs, &filename_util::dirname(path)).map(|n| n.kind)
    }

    static TOOL_RANDOM: &[u8] = &[184,168,155,168,255,218,162,210,226,146,239,173,135,27,26,5,129,87,51,72,0,10,139,76,182,255,198,83,143,99,252,157,154,127,80,201,131,153,113,6,142,147,242,215,109,223,40,148,58,203,214,119,112,105,245,239,239,183,184,111,228,217,211,50,45,137,196,129,243,241,104,233,243,27,76,41,202,28,207,233,25,140,65,56,49,20,104,140,122,254,5,101,89,247,44,97,61,29,120,215,94,81,231,61,226,40,245,180,165,171,126,7,87,200,134,230,247,27,217,17,133,215,15,189,141,144,123,240,123,244,231,26,210,207,110,89,162,19,252,238,114,0,57,122,11,86,105,223,151,147,207,37,163,138,196,192,170,21,122,241,157,47,165,70,120,6,31,116,163,209,138,68,52,29,223,30,63,249,123,185,67,240,248,203,150,157,50,211,84,91,143,101,189,16,181,204,219,158,108,36,251,78,224,215,60,139,128,31,114,142,80,108,208,110,91,17,210,220,140,58,90,173,206,5,117,203,63,227,123,176,226,16,25,97,203,94,70,126,113,68,103,28,2,9,146,34,175,229,170,93,64,239,179,161,27,204,39,220,233,154,41,87,51,190,228,72,17,66,118,152,244,81,14,37,118,158,252,186,226,113,155,242,185,15,73,122,231,12,18,0,37,250,253,54,5,110,244,80,15,231,216,45,117,157,24,24,200,67,241,34,114,3,47,61,180,243,158,65,232,139,102,65,69,27,143,163,161,185,64,47,111,77,251,24,104,186,91,63,38,234,171,180,174,172,33,226,111,240,209,197,2,178,239,234,89,168,15,95,192,91,192,114,15,191,181,148,174,128,173,134,94,248,94,165,50,228,67,251,102,165,76,165,242,193,116,12,251,65,236,120,76,34,150,200,247,71,224,20,97,107,160,36,37,48,196,186,220,105,29,130,91,237,81,19,95,215,0,175,113,98,117,209,83,76,227,138,251,64,43,249,80,174,191,88,94,35,120,196,128,255,97,136,251,207,7,230,175,32,160,109,1,162,123,163,181,143,2,68,95,250,102,17,219,110,142,94,178,104,141,151,180,177,146,60,57,77,55,86,245,39,252,101,35,104,86,215,199,229,177,5,9,70,76,178,247,228,228,0,11,144,142,95,224,56,95,145,5,7,112,186,169,115,17,182,215,98,119,254,121,23,180,166,157,224,24,226,122,184,60,217,62,15,178,32,133,106,102,208,102,254,97,4,220,142,18,203,218,43,123,45,9,252,244,160,177,215,137,80,162,69,95,40,49,165,192,3,54,219,118,185,229,78,90,42,12,18,239,14,64,230,86,125,110,147,31,28,91,203,46,45,220,30,169,118,44,10,91,103,72,109,91,127,69,131,233,35,136,198,254,245,12,49,223,14,155,158,94,205,28,128,7,221,202,225,222,149,210,85,55,250,91,117,85,209,144,134,253,28,5,177,4,52,27,238,164,187,210,128,41,79,8,134,223,26,241,243,6,203,111,24,48,145,155,242,231,46,71,219,15,54,187,103,120,202,200,255,10,28,99,97,111,90,195,154,216,86,15,148,25,251,215,224,218,201,58,108,172,252,197,225,98,21,225,211,45,45,61,230,53,247,65,2,221,194,123,146,175,125,3,216,209,223,195,173,206,224,61,34,132,180,111,0,116,93,68,8,12,174,48,64,135,172,245,119,249,38,51,116,161,96,68,91,86,167,214,4,218,87,114,210,100,0,116,48,56,213,112,230,41,32,48,232,84,180,70,190,254,241,172,74,20,93,7,231,71,26,127,32,138,90,252,243,135,126,246,237,234,99,200,190,58,127,8,250,156,253,117,255,106,249,33,28,246,239,48,84,79,52,61,213,4,151,161,162,191,173,118,103,86,227,81,215,161,198,5,138,20,157,126,225,107,146,190,87,87,127,179,195,245,163,215,100,199,191,168,222,22,239,195,32,240,141,118,81,108,215,5,234,214,177,14,127,12,229,229,113,125,120,135,25,25,252,36,250,122,214,154,17,225,181,251,165,221,170,109,123,190,202,174,252,41,62,251,136,73,79,208,39,131,219,76,140,135,196,118,169,109,141,189,179,88,203,14,224,31,12,187,51,132,54,244,207,97,197,71,183,14,168,245,237,106,153,130,179,89,0,242,171,3,20,30,221,94,233,184,4,131,189,206,224,15,205,172,83,227,31,253,231,244,59,171,191,210,28,218,18,217,10,226,252,116,166,150,134,57,141,185,39,192,64,115,29,48,94,145,75,133,78,70,188,120,11,177,64,58,199,204,59,136,145,143,147,39,216,75,26,252,19,5,101,68,227,44,192,241,100,125,74,224,89,126,74,125,107,73,87,46,202,96,14,198,186,109,109,49,232,129,35,225,102,74,81,198,220,98,88,67,92,43,241,200,224,247,188,167,68,127,164,167,190,255,31,103,218,15,41,113,37,117,66,213,176,229,186,190,166,184,121,196,185,131,74,200,100,195,159,191,152,86,88,81,6,45,166,61,23,128,114,131,96,43,194,187,23,242,47,97,86,192,84,152,217,41,43,229,57,34,200,87,97,78,160,205,132,42,49,168,251,84,86,145,144,113,75,254,142,94,205,114,76,91,46,193,94,55,82,118,50,58,230,233,130,50,65,199,206,18,155,116,47,57,109,160,166,44,131,71,194,200,37,203,62,57,149,13,122,109,201,191,36,216,206,112,39,19,106,68,241,184,13];
    let root: &[u8] = b"/tmp/xhj_rattle17_tool";
    let fs: Fs = Rc::new(RefCell::new(Vec::new()));
    for dir in [&b"/"[..], b"/tmp", root] {
        fs_put(
            &fs,
            dir,
            Node {
                kind: Kind::Dir,
                mtime: 0.0,
            },
        );
    }
    let wake_count = Rc::new(Cell::new(0i64));
    let wake_mode = Rc::new(Cell::new(0i64));
    let now_cell = Rc::new(Cell::new(0.0f64));
    let rand_idx = Rc::new(Cell::new(0usize));
    let mut host = {
        let fs_exists = fs.clone();
        let fs_mkdir = fs.clone();
        let fs_write = fs.clone();
        let fs_readdir = fs.clone();
        let fs_stat = fs.clone();
        let fs_remove = fs.clone();
        let wake_count_c = wake_count.clone();
        let wake_mode_c = wake_mode.clone();
        let now_c = now_cell.clone();
        let rand_c = rand_idx.clone();
        Host {
            exists: Box::new(move |path: &[u8]| fs_node(&fs_exists, path).is_some()),
            mkdir: Box::new(move |path: &[u8]| {
                if fs_node(&fs_mkdir, path).is_some() {
                    return Err(MkdirError::Eexist);
                }
                match parent_kind(&fs_mkdir, path) {
                    Some(Kind::Dir) => {
                        fs_put(
                            &fs_mkdir,
                            path,
                            Node {
                                kind: Kind::Dir,
                                mtime: 0.0,
                            },
                        );
                        Ok(())
                    }
                    Some(_) => Err(MkdirError::Other(HostError::Unix(
                        b"Not a directory".to_vec(),
                    ))),
                    None => Err(MkdirError::Other(HostError::Unix(
                        b"No such file or directory".to_vec(),
                    ))),
                }
            }),
            write_file: Box::new(move |path: &[u8], bytes: &[u8]| {
                if let Some(Node {
                    kind: Kind::Dir, ..
                }) = fs_resolve(&fs_write, path)
                {
                    return Err(sys_msg(path, b"Is a directory"));
                }
                match parent_kind(&fs_write, path) {
                    Some(Kind::Dir) => {
                        fs_put(
                            &fs_write,
                            path,
                            Node {
                                kind: Kind::File(Vec::from(bytes)),
                                mtime: 0.0,
                            },
                        );
                        Ok(())
                    }
                    Some(_) => Err(sys_msg(path, b"Not a directory")),
                    None => Err(sys_msg(path, b"No such file or directory")),
                }
            }),
            readdir: Box::new(move |path: &[u8]| match fs_resolve(&fs_readdir, path) {
                None => Err(sys_msg(path, b"No such file or directory")),
                Some(Node {
                    kind: Kind::Dir, ..
                }) => {
                    let mut names: Vec<Vec<u8>> = Vec::new();
                    for (entry_path, _) in fs_readdir.borrow().iter() {
                        if entry_path.as_slice() != path
                            && filename_util::dirname(entry_path).as_slice() == path
                        {
                            names.push(filename_util::basename(entry_path));
                        }
                    }
                    Ok(names)
                }
                Some(_) => Err(sys_msg(path, b"Not a directory")),
            }),
            stat_mtime: Box::new(move |path: &[u8]| match fs_resolve(&fs_stat, path) {
                Some(node) => Ok(node.mtime),
                None => Err(HostError::Unix(b"No such file or directory".to_vec())),
            }),
            remove: Box::new(move |path: &[u8]| match fs_node(&fs_remove, path) {
                None => Err(sys_msg(path, b"No such file or directory")),
                Some(Node {
                    kind: Kind::Dir, ..
                }) => Err(sys_msg(path, b"Is a directory")),
                Some(_) => {
                    fs_remove
                        .borrow_mut()
                        .retain(|entry| entry.0.as_slice() != path);
                    Ok(())
                }
            }),
            wake: Box::new(move || {
                wake_count_c.set(wake_count_c.get() + 1);
                match wake_mode_c.get() {
                    1 => Err(HostError::Other(b"Failure(\"boom\")".to_vec())),
                    2 => Err(HostError::Sys(b"first line\nsecond".to_vec())),
                    3 => Err(HostError::Unix(b"Permission denied".to_vec())),
                    4 => Err(HostError::Other(b"Not_found".to_vec())),
                    _ => Ok(()),
                }
            }),
            now: Box::new(move || now_c.get()),
            timestamp: Box::new(|| 1_750_000_000_000i64),
            random: Box::new(move || {
                let idx = rand_c.get();
                rand_c.set(idx + 1);
                TOOL_RANDOM[idx % TOOL_RANDOM.len()]
            }),
        }
    };
    let mut ids = IdentifierState::new();
    let mut graphemes_fn = |s: &[u8]| graphemes(s);

    println!(
        "tool_consts {} {} {} {}",
        tool::MAX_LINES,
        tool::MAX_BYTES,
        tool::RETENTION_DAYS,
        hex(tool::DIRECTORY_NAME)
    );
    for (i, ts) in [
        1000i64,
        1000,
        1000,
        1001,
        1000,
        0,
        0,
        -1,
        -1,
        1750000000000,
        1750000000000,
        4611686018427387903,
        4611686018427387903,
        -4611686018427387904,
        -4611686018427387904,
    ]
    .iter()
    .enumerate()
    {
        p(
            &format!("tool_ident_{}", i),
            &tool::identifier_create(&mut ids, *ts, &mut *host.random),
        );
    }
    p(
        "tool_file_name",
        &tool::file_name(&mut ids, 1000, &mut *host.random),
    );
    let texts: Vec<&[u8]> = vec![
        b"",
        b"a",
        b"a\n",
        b"\n",
        b"\n\n",
        b"a\nb",
        b"a\nb\n",
        b"a\r\nb",
        b"a\n\nb\n\n",
    ];
    for (i, t) in texts.iter().enumerate() {
        println!("tool_count_{} {}", i, tool::count_lines(t));
        for c in [-1i64, 0, 1, 2, 3, 99] {
            println!("tool_after_{}_{} {}", i, c, tool::after_lines(t, c));
        }
    }
    let bb = |label: &str,
              text: &[u8],
              budgets: &[i64],
              graphemes_fn: &mut dyn FnMut(&[u8]) -> Vec<Vec<u8>>| {
        for budget in budgets {
            println!(
                "tool_bb_{}_{} {}",
                label,
                budget,
                tool::byte_boundary(text, *budget, graphemes_fn)
            );
        }
    };
    bb("ascii", b"abcdef", &[-5, 0, 1, 3, 6, 7, 100], &mut graphemes_fn);
    bb("crlf", b"ab\r\ncd", &[2, 3, 4, 5], &mut graphemes_fn);
    bb("cr", b"ab\rcd", &[3, 4], &mut graphemes_fn);
    bb("combining", b"e\xcc\x81x", &[1, 2, 3, 4], &mut graphemes_fn);
    bb(
        "cjk",
        b"\xe4\xb8\xad\xe6\x96\x87x",
        &[1, 2, 3, 4, 5, 6, 7],
        &mut graphemes_fn,
    );
    bb(
        "zwj",
        b"\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9x",
        &[4, 5, 7, 8, 11, 12],
        &mut graphemes_fn,
    );
    bb(
        "flag",
        b"\xf0\x9f\x87\xba\xf0\x9f\x87\xb8x",
        &[4, 5, 8, 9],
        &mut graphemes_fn,
    );
    bb(
        "flag3",
        b"\xf0\x9f\x87\xba\xf0\x9f\x87\xb8\xf0\x9f\x87\xa8x",
        &[8, 12],
        &mut graphemes_fn,
    );
    bb(
        "skintone",
        b"\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbdx",
        &[4, 5, 8],
        &mut graphemes_fn,
    );
    bb(
        "keycap",
        b"1\xef\xb8\x8f\xe2\x83\xa3x",
        &[1, 2, 4, 5, 7],
        &mut graphemes_fn,
    );
    bb("invalid", b"a\xffb", &[1, 2, 3], &mut graphemes_fn);
    bb("invalid2", b"\xff\xfeab", &[1, 2, 3], &mut graphemes_fn);
    bb("truncutf8", b"a\xe4\xb8", &[1, 2, 3], &mut graphemes_fn);
    bb("contonly", b"\x80\x80\x80a", &[1, 2, 3, 4], &mut graphemes_fn);
    bb(
        "nlcombining",
        b"ab\ne\xcc\x81x",
        &[4, 5, 6],
        &mut graphemes_fn,
    );
    bb(
        "virama",
        b"\xe0\xa4\x95\xe0\xa5\x8d\xe0\xa4\xb7x",
        &[3, 4, 6, 7, 9],
        &mut graphemes_fn,
    );
    bb(
        "spacing",
        b"\xe0\xa4\x95\xe0\xa4\xbex",
        &[3, 6, 7],
        &mut graphemes_fn,
    );
    bb(
        "jamo",
        b"\xe1\x84\x80\xe1\x85\xa1x",
        &[3, 6, 7],
        &mut graphemes_fn,
    );
    bb("prepend", b"\xd8\x80ax", &[2, 3, 4], &mut graphemes_fn);
    bb("control", b"\xe4\xb8\xad\x01x", &[3, 4, 5], &mut graphemes_fn);
    bb(
        "crlfnonascii",
        b"\xe4\xb8\xad\r\nx",
        &[3, 4, 5, 6],
        &mut graphemes_fn,
    );
    for (i, n) in [
        &b""[..],
        b"tool_",
        b"tool_0123456789ab",
        b"tool_0123456789a",
        b"tool_0123456789abc",
        b"tool_0123456789AB",
        b"tool_0123456789ag",
        b"xool_0123456789ab",
        b"tool_0123456789ab.txt",
        b"tool-0123456789ab",
    ]
    .iter()
    .enumerate()
    {
        println!("tool_is_tool_output_{} {}", i, tool::is_tool_output(n));
    }

    fn mk(data: &[u8], max_lines: Option<i64>, max_bytes: Option<i64>) -> T {
        let mut t = tool::create(data);
        tool::transform(
            &mut t,
            Box::new(move |limits| tool::configure(limits, max_lines, max_bytes)),
        );
        t
    }
    fn txt(s: &[u8]) -> Content {
        Content::Text(Vec::from(s))
    }
    fn res(content: Vec<Content>, metadata: Vec<(Vec<u8>, Json)>) -> Result_ {
        Result_ { content, metadata }
    }
    fn trunc_show(
        label: &str,
        host: &mut Host,
        ids: &mut IdentifierState,
        graphemes_fn: &mut dyn FnMut(&[u8]) -> Vec<Vec<u8>>,
        t: &T,
        result: Result_,
    ) -> Result_ {
        let out = tool::truncate(host, ids, graphemes_fn, t, result);
        show(label, &out);
        out
    }

    let t = mk(root, Some(2), Some(10));
    wake_count.set(0);
    trunc_show(
        "tool_tr_under",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(
            vec![txt(b"hello")],
            vec![(b"a".to_vec(), Json::Number(b"1".to_vec()))],
        ),
    );
    println!("tool_wake_under {}", wake_count.get());
    trunc_show(
        "tool_tr_exact",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"1234567890")], vec![]),
    );
    trunc_show(
        "tool_tr_exact_lines",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"a\nb")], vec![]),
    );
    trunc_show(
        "tool_tr_already_false",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(
            vec![txt(&vec![b'x'; 100])],
            vec![(b"truncated".to_vec(), Json::Bool(false))],
        ),
    );
    trunc_show(
        "tool_tr_already_str",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(
            vec![txt(&vec![b'x'; 100])],
            vec![
                (b"a".to_vec(), Json::Null),
                (b"truncated".to_vec(), Json::String(b"yes".to_vec())),
            ],
        ),
    );
    let bytes_first = trunc_show(
        "tool_tr_bytes_first",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"12345678901")], vec![]),
    );
    match bytes_first
        .metadata
        .iter()
        .find(|(k, _)| k.as_slice() == b"outputPath")
    {
        Some((_, Json::String(path))) => {
            let content = match fs_node(&fs, path) {
                Some(Node {
                    kind: Kind::File(bytes),
                    ..
                }) => bytes,
                _ => Vec::new(),
            };
            p("tool_tr_bytes_first_saved", &content);
            let base = filename_util::basename(path);
            println!(
                "tool_tr_bytes_first_shape {} {}",
                base.len(),
                tool::is_tool_output(&base)
            );
        }
        _ => println!("tool_tr_bytes_first_saved none"),
    }
    println!("tool_wake_bytes_first {}", wake_count.get());
    trunc_show(
        "tool_tr_lines_first",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"a\nb\nc")], vec![]),
    );
    trunc_show(
        "tool_tr_join_sep",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"12345"), txt(b"67890ABCDE")], vec![]),
    );
    trunc_show(
        "tool_tr_join_nl",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"12345\n"), txt(b"67890ABCDE")], vec![]),
    );
    trunc_show(
        "tool_tr_join_empty_first",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b""), txt(b"12345678901")], vec![]),
    );
    trunc_show(
        "tool_tr_join_empty_mid",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"12345"), txt(b""), txt(b"67890ABCDE")], vec![]),
    );
    trunc_show(
        "tool_tr_file_mixed",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(
            vec![
                Content::File(Json::String(b"f1".to_vec())),
                txt(b"12345678901"),
                Content::File(Json::String(b"f2".to_vec())),
                txt(b"more"),
            ],
            vec![],
        ),
    );
    trunc_show(
        "tool_tr_file_only",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![Content::File(Json::String(b"f".to_vec()))], vec![]),
    );
    trunc_show(
        "tool_tr_empty",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![], vec![]),
    );
    trunc_show(
        "tool_tr_crlf_cut",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"12345678\r\nXYZ")], vec![]),
    );
    trunc_show(
        "tool_tr_nl_at_end",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"123456789\nXYZ")], vec![]),
    );
    trunc_show(
        "tool_tr_cr_at_end",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(vec![txt(b"123456789\rXYZ")], vec![]),
    );
    trunc_show(
        "tool_tr_meta_order",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t,
        res(
            vec![txt(b"12345678901")],
            vec![
                (b"z".to_vec(), Json::Number(b"1".to_vec())),
                (b"a".to_vec(), Json::String(b"s".to_vec())),
            ],
        ),
    );
    let mut saved = (host.readdir)(&filename_util::concat(root, b"tool-output"))
        .unwrap_or_default();
    saved.sort();
    println!("tool_saved_count {}", saved.len());
    for name in &saved {
        p("tool_saved_entry", &norm(name));
        println!(
            "tool_saved_shape {} {}",
            name.len(),
            tool::is_tool_output(name)
        );
    }
    let t0 = mk(root, Some(0), Some(0));
    trunc_show(
        "tool_tr_zero_limits",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t0,
        res(vec![txt(b"abc")], vec![]),
    );
    trunc_show(
        "tool_tr_zero_empty",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t0,
        res(vec![txt(b"")], vec![]),
    );
    let tneg = mk(root, Some(-1), Some(-5));
    trunc_show(
        "tool_tr_neg_limits",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tneg,
        res(vec![txt(b"abc")], vec![]),
    );
    trunc_show(
        "tool_tr_neg_empty",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tneg,
        res(vec![txt(b"")], vec![]),
    );
    let t3 = mk(root, Some(3), Some(100));
    trunc_show(
        "tool_tr_range3",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t3,
        res(vec![txt(b"a\nb\nc\nd\ne")], vec![]),
    );
    trunc_show(
        "tool_tr_range3_crlf",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &t3,
        res(vec![txt(b"a\r\nb\r\nc\r\nd")], vec![]),
    );
    let tb = mk(root, Some(100), Some(5));
    trunc_show(
        "tool_tr_cut_midline",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcdefghij\nklm")], vec![]),
    );
    trunc_show(
        "tool_tr_cut_at_nl",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcde\nfghij")], vec![]),
    );
    trunc_show(
        "tool_tr_cut_before_nl",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcd\nfghij")], vec![]),
    );
    trunc_show(
        "tool_tr_cut_crlf",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abc\r\nfghij")], vec![]),
    );
    trunc_show(
        "tool_tr_cut_cr",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcd\rfghij")], vec![]),
    );
    trunc_show(
        "tool_tr_bounded_exact_fill",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcde"), txt(b"fghij")], vec![]),
    );
    trunc_show(
        "tool_tr_bounded_sep_eats",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcd"), txt(b"efghij")], vec![]),
    );
    trunc_show(
        "tool_tr_bounded_file_after",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(
            vec![
                txt(b"abcdefghij"),
                Content::File(Json::String(b"late".to_vec())),
            ],
            vec![],
        ),
    );
    trunc_show(
        "tool_tr_bounded_empty_after_cut",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tb,
        res(vec![txt(b"abcdefghij"), txt(b""), txt(b"x")], vec![]),
    );
    let tu = mk(root, Some(100), Some(2));
    trunc_show(
        "tool_tr_combining_cut",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tu,
        res(vec![txt(b"e\xcc\x81xyz")], vec![]),
    );
    let tu8 = mk(root, Some(100), Some(8));
    trunc_show(
        "tool_tr_zwj_cut",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tu8,
        res(
            vec![txt(b"\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9xyz")],
            vec![],
        ),
    );
    let tcjk = mk(root, Some(1), Some(100));
    trunc_show(
        "tool_tr_cjk_lines",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tcjk,
        res(vec![txt(b"\xe4\xb8\xad\n\xe6\x96\x87\nx")], vec![]),
    );
    for (label, mode) in [
        ("tool_tr_fail_failure", 1i64),
        ("tool_tr_fail_sys", 2),
        ("tool_tr_fail_unix", 3),
        ("tool_tr_fail_other", 4),
    ] {
        wake_mode.set(mode);
        let tf = mk(root, Some(1), Some(3));
        trunc_show(
            label,
            &mut host,
            &mut ids,
            &mut graphemes_fn,
            &tf,
            res(vec![txt(b"abcdef")], vec![]),
        );
        wake_mode.set(0);
    }
    let blocker = filename_util::concat(root, b"blocker");
    fs_put(
        &fs,
        &blocker,
        Node {
            kind: Kind::File(b"x".to_vec()),
            mtime: 0.0,
        },
    );
    let tblocked = mk(&blocker, Some(1), Some(3));
    trunc_show(
        "tool_tr_fail_enotdir",
        &mut host,
        &mut ids,
        &mut graphemes_fn,
        &tblocked,
        res(vec![txt(b"abcdef")], vec![]),
    );

    let mut tt = tool::create(root);
    println!(
        "tool_cfg_default {} {} {}",
        tt.limits.max_lines,
        tt.limits.max_bytes,
        hex(&norm(&tt.directory))
    );
    tool::transform(
        &mut tt,
        Box::new(|limits| tool::configure(limits, Some(5), None)),
    );
    println!(
        "tool_cfg_after1 {} {}",
        tt.limits.max_lines, tt.limits.max_bytes
    );
    tool::transform(
        &mut tt,
        Box::new(|limits| {
            limits.max_lines += 1;
            tool::configure(limits, None, Some(7));
        }),
    );
    println!(
        "tool_cfg_after2 {} {}",
        tt.limits.max_lines, tt.limits.max_bytes
    );
    tt.limits.max_lines = 999;
    tool::reload(&mut tt);
    println!(
        "tool_cfg_reloaded {} {}",
        tt.limits.max_lines, tt.limits.max_bytes
    );
    tool::configure(&mut tt.limits, None, None);
    println!(
        "tool_cfg_configure_none {} {}",
        tt.limits.max_lines, tt.limits.max_bytes
    );

    fn err_line(label: &str, result: &Result<Vec<u8>, HostError>) {
        match result {
            Ok(path) => p(&format!("{}_ok", label), &norm(path)),
            Err(HostError::Unix(message)) => {
                println!("{} unix {}", label, hex(message));
            }
            Err(HostError::Sys(message)) => {
                println!("{} sys {}", label, hex(&norm(message)));
            }
            Err(HostError::Other(message)) => {
                println!("{} other {}", label, hex(message));
            }
        }
    }
    fn err_line_unit(label: &str, result: &Result<(), HostError>) {
        match result {
            Ok(()) => println!("{} ok", label),
            Err(HostError::Unix(message)) => {
                println!("{} unix {}", label, hex(message));
            }
            Err(HostError::Sys(message)) => {
                println!("{} sys {}", label, hex(&norm(message)));
            }
            Err(HostError::Other(message)) => {
                println!("{} other {}", label, hex(message));
            }
        }
    }

    wake_count.set(0);
    let ts = mk(root, None, None);
    for (i, ext) in [&b".txt"[..], b"", b"txt", b".tar.gz"].iter().enumerate() {
        let path = tool::save(&mut host, &mut ids, &ts, b"bin\x00\xffdata", ext)
            .unwrap_or_default();
        p(&format!("tool_save_{}_path", i), &norm(&path));
        let content = match fs_node(&fs, &path) {
            Some(Node {
                kind: Kind::File(bytes),
                ..
            }) => bytes,
            _ => Vec::new(),
        };
        p(&format!("tool_save_{}_content", i), &content);
    }
    println!("tool_save_wake {}", wake_count.get());
    err_line(
        "tool_save_blocked",
        &tool::save(&mut host, &mut ids, &tblocked, b"x", b".bin"),
    );

    let deep = filename_util::concat(root, b"a/b/c");
    let _ = tool::ensure_dir(&mut host, &deep);
    println!("tool_ensure_deep {}", (host.exists)(&deep));
    let _ = tool::ensure_dir(&mut host, &deep);
    let _ = tool::ensure_dir(&mut host, b"");
    let _ = tool::ensure_dir(&mut host, b".");
    let _ = tool::ensure_dir(&mut host, &blocker);
    let blocker_is_dir = matches!(
        fs_node(&fs, &blocker),
        Some(Node {
            kind: Kind::Dir,
            ..
        })
    );
    println!("tool_ensure_blocker_is_file {}", !blocker_is_dir);
    let mut deep_slash = deep.clone();
    deep_slash.push(b'/');
    let _ = tool::ensure_dir(&mut host, &deep_slash);
    err_line_unit(
        "tool_ensure_under_file",
        &tool::ensure_dir(&mut host, &filename_util::concat(&blocker, b"sub")),
    );
    let wf = filename_util::concat(root, b"wf.bin");
    let _ = tool::write_file(&mut host, &wf, b"hello\x00");
    let wf_content = match fs_node(&fs, &wf) {
        Some(Node {
            kind: Kind::File(bytes),
            ..
        }) => bytes,
        _ => Vec::new(),
    };
    p("tool_write_content", &wf_content);
    err_line_unit(
        "tool_write_dir",
        &tool::write_file(&mut host, &deep, b"x"),
    );
    err_line_unit(
        "tool_write_missing",
        &tool::write_file(&mut host, &filename_util::concat(root, b"no/such/f"), b"x"),
    );
    match (host.readdir)(&filename_util::concat(root, b"missing-dir")) {
        Ok(_) => println!("tool_fs_readdir_missing ok"),
        Err(HostError::Sys(message)) => {
            println!("tool_fs_readdir_missing sys {}", hex(&norm(&message)));
        }
        Err(_) => println!("tool_fs_readdir_missing other"),
    }
    match (host.readdir)(&blocker) {
        Ok(_) => println!("tool_fs_readdir_file ok"),
        Err(HostError::Sys(message)) => {
            println!("tool_fs_readdir_file sys {}", hex(&norm(&message)));
        }
        Err(_) => println!("tool_fs_readdir_file other"),
    }
    match (host.stat_mtime)(&filename_util::concat(root, b"missing-dir")) {
        Ok(_) => println!("tool_fs_stat_missing ok"),
        Err(HostError::Unix(message)) => {
            println!("tool_fs_stat_missing unix {}", hex(&message));
        }
        Err(_) => println!("tool_fs_stat_missing other"),
    }
    err_line_unit("tool_fs_remove_dir", &(host.remove)(&deep));
    err_line_unit(
        "tool_fs_remove_missing",
        &(host.remove)(&filename_util::concat(root, b"missing-dir")),
    );
    match (host.mkdir)(root) {
        Ok(()) => println!("tool_fs_mkdir_exist ok"),
        Err(MkdirError::Eexist) => {
            println!("tool_fs_mkdir_exist unix {} true", hex(b"File exists"));
        }
        Err(MkdirError::Other(HostError::Unix(message))) => {
            println!("tool_fs_mkdir_exist unix {} false", hex(&message));
        }
        Err(_) => println!("tool_fs_mkdir_exist other"),
    }
    match (host.mkdir)(&filename_util::concat(root, b"missing-dir/sub")) {
        Ok(()) => println!("tool_fs_mkdir_missing_parent ok"),
        Err(MkdirError::Eexist) => {
            println!(
                "tool_fs_mkdir_missing_parent unix {} true",
                hex(b"File exists")
            );
        }
        Err(MkdirError::Other(HostError::Unix(message))) => {
            println!(
                "tool_fs_mkdir_missing_parent unix {} false",
                hex(&message)
            );
        }
        Err(_) => println!("tool_fs_mkdir_missing_parent other"),
    }

    let cdata = filename_util::concat(root, b"cleanup-data");
    let cdir = filename_util::concat(&cdata, b"tool-output");
    fs_put(
        &fs,
        &cdata,
        Node {
            kind: Kind::Dir,
            mtime: 0.0,
        },
    );
    fs_put(
        &fs,
        &cdir,
        Node {
            kind: Kind::Dir,
            mtime: 0.0,
        },
    );
    let now = 1_800_000_000.0f64;
    let day = 86400.0f64;
    now_cell.set(now);
    let mut mkfile = |name: &[u8], age_days: f64| {
        fs_put(
            &fs,
            &filename_util::concat(&cdir, name),
            Node {
                kind: Kind::File(b"x".to_vec()),
                mtime: now - age_days * day,
            },
        );
    };
    mkfile(b"tool_0123456789ab_old", 8.0);
    mkfile(b"tool_0123456789ac_exact", 7.0);
    mkfile(b"tool_0123456789ad_plus1s", 7.0 + 1.0 / day);
    mkfile(b"tool_0123456789ae_minus1s", 7.0 - 1.0 / day);
    mkfile(b"tool_0123456789af_fresh", 0.0);
    mkfile(b"notes.txt", 30.0);
    mkfile(b"tool_0123456789AB_upper", 30.0);
    mkfile(b"tool_short", 30.0);
    fs_put(
        &fs,
        &filename_util::concat(&cdir, b"tool_0123456789a0_dir"),
        Node {
            kind: Kind::Dir,
            mtime: now - 30.0 * day,
        },
    );
    fs_put(
        &fs,
        &filename_util::concat(&cdir, b"tool_0123456789a1_linkfresh"),
        Node {
            kind: Kind::Link(b"tool_0123456789af_fresh".to_vec()),
            mtime: 0.0,
        },
    );
    fs_put(
        &fs,
        &filename_util::concat(&cdir, b"tool_0123456789a2_linkmissing"),
        Node {
            kind: Kind::Link(b"missing-target".to_vec()),
            mtime: 0.0,
        },
    );
    let tc = tool::create(&cdata);
    println!(
        "tool_cleanup_remaining {}",
        tool::cleanup(&mut host, &tc).unwrap_or(-1)
    );
    let mut remaining = (host.readdir)(&cdir).unwrap_or_default();
    remaining.sort();
    for name in &remaining {
        p("tool_cleanup_entry", name);
    }
    println!(
        "tool_cleanup_again {}",
        tool::cleanup(&mut host, &tc).unwrap_or(-1)
    );
    let tmissing = tool::create(&filename_util::concat(root, b"nope"));
    println!(
        "tool_cleanup_missing {}",
        tool::cleanup(&mut host, &tmissing).unwrap_or(-1)
    );
    let tfile = tool::create(&blocker);
    println!(
        "tool_cleanup_under_file {}",
        tool::cleanup(&mut host, &tfile).unwrap_or(-1)
    );
}

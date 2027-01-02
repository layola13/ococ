// Slice 29 differential driver (Rattle side):
// usage_limits. Scenario-for-scenario mirror of
// slice29_usage_limits_oracle.inc (probe scenarios from
// probe_usage_limits.ml). Expects the driver root to
// declare pub mod json; pub mod usage_limits; — all
// helpers here are s29_-prefixed and self-contained.
// The Identity/Connect host closures below implement
// the contract documented in src/usage_limits.rt
// (parse_iso8601_ms / console_server / console_headers
// oracle semantics); the oracle side runs the verbatim
// subsets.

use std::cell::RefCell;
use std::rc::Rc;

use crate::json::Json;
use crate::usage_limits::{
    Budget, BudgetModel, CredentialValue, Go, Info, Meter, Metadata,
    Service, Unavailable,
};

fn s29_hex(s: &[u8]) -> String {
    let mut out = String::new();
    for c in s {
        out.push_str(&format!("{:02x}", c));
    }
    out
}

fn s29_p(label: &str, s: &[u8]) {
    println!("{} {}", label, s29_hex(s));
}

fn s29_pi(label: &str, i: i64) {
    println!("{} {}", label, i);
}

fn s29_pb(label: &str, b: bool) {
    println!("{} {}", label, b);
}

fn s29_pf(label: &str, f: f64) {
    s29_p(label, (f.to_bits() as i64).to_string().as_bytes());
}

fn s29_pfo(label: &str, value: Option<f64>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(f) => s29_pf(label, f),
    }
}

fn s29_pio(label: &str, value: Option<i64>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(i) => s29_pi(label, i),
    }
}

fn s29_pso(label: &str, value: Option<Vec<u8>>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(s) => s29_p(label, &s),
    }
}

fn s29_fbits(f: f64) -> Vec<u8> {
    (f.to_bits() as i64).to_string().into_bytes()
}

fn s29_opt_f(value: &Option<f64>) -> Vec<u8> {
    match value {
        None => b"<none>".to_vec(),
        Some(f) => s29_fbits(*f),
    }
}

fn s29_opt_s(value: &Option<Vec<u8>>) -> Vec<u8> {
    match value {
        None => b"<none>".to_vec(),
        Some(s) => s.clone(),
    }
}

fn s29_join(parts: &[Vec<u8>], sep: u8) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.push(sep);
        }
        out.extend_from_slice(part);
    }
    out
}

fn s29_meter_repr(m: &Meter) -> Vec<u8> {
    s29_join(
        &[
            s29_fbits(m.percent),
            if m.limited {
                b"true".to_vec()
            } else {
                b"false".to_vec()
            },
            m.resets_at.to_string().into_bytes(),
        ],
        b'|',
    )
}

fn s29_model_repr(m: &BudgetModel) -> Vec<u8> {
    s29_join(
        &[
            m.provider_id.clone(),
            m.model_id.clone(),
            m.name.clone(),
            s29_opt_f(&m.spent),
        ],
        b'|',
    )
}

fn s29_budget_repr(b: &Budget) -> Vec<u8> {
    let mut parts: Vec<Vec<u8>> = vec![
        b.id.clone(),
        s29_fbits(b.limit),
        s29_fbits(b.spent),
        b.scope.clone(),
        b.per.clone(),
        b.coverage.clone(),
    ];
    for model in b.models.iter() {
        parts.push(s29_model_repr(model));
    }
    let mut vendors: Vec<u8> = b"vendors=".to_vec();
    vendors.extend_from_slice(&s29_join(&b.vendors, b','));
    parts.push(vendors);
    parts.push(s29_opt_f(&b.input_price_at_least));
    parts.push(if b.picked {
        b"true".to_vec()
    } else {
        b"false".to_vec()
    });
    parts.push(if b.shared {
        b"true".to_vec()
    } else {
        b"false".to_vec()
    });
    parts.push(b.resets_at.to_string().into_bytes());
    s29_join(&parts, b'|')
}

fn s29_go_repr(g: &Go) -> Vec<u8> {
    s29_join(
        &[
            s29_meter_repr(&g.rolling),
            s29_meter_repr(&g.weekly),
            s29_meter_repr(&g.monthly),
        ],
        b'/',
    )
}

fn s29_info_repr(i: &Info) -> Vec<u8> {
    let mut parts: Vec<Vec<u8>> = vec![
        i.workspace_id.clone(),
        s29_opt_s(&i.workspace_name),
        i.usage_url.clone(),
        match &i.go {
            None => b"<nogo>".to_vec(),
            Some(g) => s29_go_repr(g),
        },
    ];
    for budget in i.budgets.iter() {
        parts.push(s29_budget_repr(budget));
    }
    s29_join(&parts, b'|')
}

fn s29_unavail_repr(e: &Unavailable) -> Vec<u8> {
    s29_join(&[e.tag.clone(), e.message.clone()], b'|')
}

// ---------- host closures: Identity / Connect ----------

// OCaml int_of_string: optional sign, 0x/0o/0b prefixes,
// underscores only after the first digit, 63-bit range.
fn s29_ocaml_int(text: &[u8]) -> Option<i64> {
    let mut i = 0usize;
    let mut negative = false;
    if i < text.len() && (text[i] == b'+' || text[i] == b'-') {
        negative = text[i] == b'-';
        i += 1;
    }
    let mut radix: i128 = 10;
    if i + 1 < text.len()
        && text[i] == b'0'
        && (text[i + 1] == b'x'
            || text[i + 1] == b'X'
            || text[i + 1] == b'o'
            || text[i + 1] == b'O'
            || text[i + 1] == b'b'
            || text[i + 1] == b'B')
    {
        radix = match text[i + 1] {
            b'x' | b'X' => 16,
            b'o' | b'O' => 8,
            _ => 2,
        };
        i += 2;
    }
    if i >= text.len() {
        return None;
    }
    let mut value: i128 = 0;
    let mut digits = 0usize;
    while i < text.len() {
        let c = text[i];
        if c == b'_' {
            if digits == 0 {
                return None;
            }
            i += 1;
            continue;
        }
        let digit: i128 = match c {
            b'0'..=b'9' => (c - b'0') as i128,
            b'a'..=b'f' => (c - b'a' + 10) as i128,
            b'A'..=b'F' => (c - b'A' + 10) as i128,
            _ => return None,
        };
        if digit >= radix {
            return None;
        }
        value = value * radix + digit;
        if value > (1i128 << 62) {
            return None;
        }
        digits += 1;
        i += 1;
    }
    if digits == 0 {
        return None;
    }
    let signed = if negative { -value } else { value };
    if signed < -(1i128 << 62) || signed > (1i128 << 62) - 1 {
        return None;
    }
    Some(signed as i64)
}

fn s29_wrap63(x: i64) -> i64 {
    (x << 1) >> 1
}

// Identity.parse_iso8601_ms oracle semantics (see
// src/usage_limits.rt header contract).
fn s29_parse_iso8601_ms(text: &[u8]) -> Option<i64> {
    if text.len() < 19 {
        return None;
    }
    let year = s29_ocaml_int(&text[0..4])?;
    let month = s29_ocaml_int(&text[5..7])?;
    let day = s29_ocaml_int(&text[8..10])?;
    let hour = s29_ocaml_int(&text[11..13])?;
    let minute = s29_ocaml_int(&text[14..16])?;
    let second = s29_ocaml_int(&text[17..19])?;
    let mut rest: &[u8] = &text[19..];
    let mut fraction_ms: i64 = 0;
    if !rest.is_empty() && rest[0] == b'.' {
        let mut digits = 0usize;
        while 1 + digits < rest.len()
            && rest[1 + digits] >= b'0'
            && rest[1 + digits] <= b'9'
        {
            digits += 1;
        }
        let frac = &rest[1..1 + digits];
        let mut padded: Vec<u8> = frac.to_vec();
        while padded.len() < 3 {
            padded.push(b'0');
        }
        fraction_ms = s29_ocaml_int(&padded[..3])?;
        rest = &rest[1 + digits..];
    }
    let offset_ms: i64 = if rest.is_empty()
        || rest == b"Z"
        || rest == b"z"
    {
        0
    } else if rest.len() >= 3 && (rest[0] == b'+' || rest[0] == b'-')
    {
        let sign: i64 = if rest[0] == b'-' { -1 } else { 1 };
        let mut body: Vec<u8> = Vec::new();
        for c in rest[1..].iter() {
            if *c != b':' {
                body.push(*c);
            }
        }
        if body.len() < 2 {
            return None;
        }
        let hours = s29_ocaml_int(&body[0..2])?;
        let minutes = if body.len() >= 4 {
            s29_ocaml_int(&body[2..4])?
        } else {
            0
        };
        sign.wrapping_mul(
            (hours.wrapping_mul(60).wrapping_add(minutes))
                .wrapping_mul(60)
                .wrapping_mul(1000),
        )
    } else {
        return None;
    };
    // Days since epoch (Howard Hinnant's algorithm), with
    // oracle 63-bit wrapping arithmetic.
    let y = if month <= 2 { year - 1 } else { year };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = (month + 9).rem_euclid(12);
    let doy = (153 * mp + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146097 + doe - 719468;
    let total = (((days.wrapping_mul(24).wrapping_add(hour))
        .wrapping_mul(60)
        .wrapping_add(minute))
    .wrapping_mul(60)
    .wrapping_add(second))
    .wrapping_mul(1000)
    .wrapping_add(fraction_ms)
    .wrapping_sub(offset_ms);
    Some(s29_wrap63(total))
}

fn s29_assoc_string(
    name: &[u8],
    metadata: &Metadata,
) -> Option<Vec<u8>> {
    for (key, value) in metadata.iter() {
        if key.as_slice() == name {
            return match value {
                Json::String(s) => Some(s.clone()),
                _ => None,
            };
        }
    }
    None
}

// Connect.console_server oracle semantics.
fn s29_console_server(metadata: &Metadata) -> Vec<u8> {
    let server = match s29_assoc_string(b"server", metadata) {
        Some(value) => value,
        None => b"https://opencode.ai/console".to_vec(),
    };
    let legacy: &[u8] = b"https://console.opencode.ai";
    if server.len() >= legacy.len()
        && &server[..legacy.len()] == legacy
        && (server.len() == legacy.len()
            || server[legacy.len()] == b'/')
    {
        let mut out: Vec<u8> =
            b"https://opencode.ai/console".to_vec();
        out.extend_from_slice(&server[legacy.len()..]);
        out
    } else {
        server
    }
}

// Connect.console_headers oracle semantics.
fn s29_console_headers(
    access: &[u8],
    metadata: &Metadata,
) -> Vec<(Vec<u8>, Vec<u8>)> {
    let mut bearer: Vec<u8> = b"Bearer ".to_vec();
    bearer.extend_from_slice(access);
    let mut out: Vec<(Vec<u8>, Vec<u8>)> =
        vec![(b"authorization".to_vec(), bearer)];
    if let Some(org_id) = s29_assoc_string(b"orgID", metadata) {
        out.push((b"x-org-id".to_vec(), org_id));
    }
    out
}

// ---------- origin_of / metadata_of / access_of ----------

fn s29_section1() {
    let urls: Vec<&[u8]> = vec![
        b"",
        b"a",
        b"a/b",
        b"https://x",
        b"https://x/",
        b"https://x/y/z",
        b"//host/path",
        b"//host",
        b"/",
        b"//",
        b"///a",
        b"a//b",
        b"https:/x",
        b"https://x?y/z",
        b"://",
        b"a://b/c",
        b"https://x:8080/p?q=1",
        b"\xff\xfe://h/p",
        b"x//",
        b"//h//p",
        b"a/b//c",
        b":/",
        b":///",
    ];
    for (i, url) in urls.iter().enumerate() {
        s29_p(
            &format!("origin{:02}", i),
            &crate::usage_limits::origin_of(url),
        );
    }
    let metas: Vec<Option<Metadata>> = vec![
        None,
        Some(Vec::new()),
        Some(vec![(
            b"orgID".to_vec(),
            Json::String(b"ws1".to_vec()),
        )]),
        Some(vec![
            (b"a".to_vec(), Json::Number(b"1".to_vec())),
            (b"b".to_vec(), Json::Bool(true)),
        ]),
    ];
    for (i, metadata) in metas.iter().enumerate() {
        let creds: Vec<(&str, CredentialValue)> = vec![
            (
                "key",
                CredentialValue::Key {
                    key: b"K\xff".to_vec(),
                    metadata: metadata.clone(),
                },
            ),
            (
                "oauth",
                CredentialValue::OAuth {
                    access: b"A".to_vec(),
                    metadata: metadata.clone(),
                },
            ),
            (
                "ext",
                CredentialValue::External {
                    metadata: metadata.clone(),
                },
            ),
        ];
        for (name, cred) in creds.iter() {
            let meta = crate::usage_limits::metadata_of(cred);
            let mut parts: Vec<Vec<u8>> = Vec::new();
            for (k, v) in meta.iter() {
                let mut part = k.clone();
                part.push(b'=');
                part.extend_from_slice(&crate::json::to_string(v));
                parts.push(part);
            }
            s29_p(
                &format!("meta{}-{}", i, name),
                &s29_join(&parts, b','),
            );
            s29_p(
                &format!("access{}-{}", i, name),
                &crate::usage_limits::access_of(cred),
            );
        }
    }
    let e = crate::usage_limits::unavailable(b"boom \xff".to_vec());
    s29_p("unavail", &s29_unavail_repr(&e));
    let e = crate::usage_limits::unavailable(Vec::new());
    s29_p("unavail-empty", &s29_unavail_repr(&e));
}

// ---------- field helpers ----------

fn s29_section2() {
    let fields: Vec<(Vec<u8>, Json)> = vec![
        (b"n".to_vec(), Json::Number(b"1.5".to_vec())),
        (b"negzero".to_vec(), Json::Number(b"-0".to_vec())),
        (b"big".to_vec(), Json::Number(b"1e999".to_vec())),
        (b"negbig".to_vec(), Json::Number(b"-1e999".to_vec())),
        (b"nan".to_vec(), Json::Number(b"nan".to_vec())),
        (b"inf".to_vec(), Json::Number(b"inf".to_vec())),
        (b"hex".to_vec(), Json::Number(b"0x10".to_vec())),
        (b"strnum".to_vec(), Json::String(b"5".to_vec())),
        (b"s".to_vec(), Json::String(b"hi".to_vec())),
        (b"b".to_vec(), Json::Bool(true)),
        (b"dup".to_vec(), Json::String(b"first".to_vec())),
        (b"dup".to_vec(), Json::String(b"second".to_vec())),
        (b"null".to_vec(), Json::Null),
        (b"arr".to_vec(), Json::Array(Vec::new())),
        (
            b"date".to_vec(),
            Json::String(b"2027-01-02T03:04:05Z".to_vec()),
        ),
    ];
    let names: Vec<&str> = vec![
        "n", "negzero", "big", "negbig", "nan", "inf", "hex",
        "strnum", "s", "b", "dup", "null", "arr", "date", "absent",
    ];
    for name in names.iter() {
        s29_pfo(
            &format!("finite-{}", name),
            crate::usage_limits::finite_field(
                &fields,
                name.as_bytes(),
            ),
        );
        s29_pso(
            &format!("string-{}", name),
            crate::usage_limits::string_field(
                &fields,
                name.as_bytes(),
            ),
        );
        match crate::usage_limits::bool_field(
            &fields,
            name.as_bytes(),
        ) {
            None => s29_p(&format!("bool-{}", name), b"<none>"),
            Some(b) => s29_pb(&format!("bool-{}", name), b),
        }
        s29_pio(
            &format!("date-{}", name),
            crate::usage_limits::date_field(
                &fields,
                name.as_bytes(),
                &mut |t: &[u8]| s29_parse_iso8601_ms(t),
            ),
        );
    }
    let lits: Vec<(&[u8], Vec<&[u8]>)> = vec![
        (b"each", vec![b"each", b"combined"]),
        (b"Each", vec![b"each"]),
        (b"", vec![b""]),
        (b"x", Vec::new()),
        (b"x", vec![b"y", b"x", b"x"]),
        (b" each", vec![b"each"]),
    ];
    for (i, (value, allowed)) in lits.iter().enumerate() {
        let fields: Vec<(Vec<u8>, Json)> = vec![(
            b"k".to_vec(),
            Json::String(value.to_vec()),
        )];
        s29_pso(
            &format!("lit{:02}", i),
            crate::usage_limits::literal_field(
                &fields,
                b"k",
                allowed,
            ),
        );
    }
    let fields: Vec<(Vec<u8>, Json)> =
        vec![(b"k".to_vec(), Json::Number(b"1".to_vec()))];
    s29_pso(
        "lit-nonstring",
        crate::usage_limits::literal_field(&fields, b"k", &[b"1"]),
    );
    s29_pso(
        "lit-absent",
        crate::usage_limits::literal_field(&Vec::new(), b"k", &[b"1"]),
    );
}

// ---------- date_field / parse_iso8601_ms quirks ----------

fn s29_section3() {
    let texts: Vec<&[u8]> = vec![
        b"2027-01-02T03:04:05Z",
        b"2027-01-02 03:04:05",
        b"2027-01-02X03:04:05",
        b"2027/01/02T03:04:05",
        b"2027-13-02T03:04:05Z",
        b"2027-01-99T03:04:05Z",
        b"2027-01-02T99:99:99Z",
        b"2027-00-00T00:00:00Z",
        b"0000-01-01T00:00:00Z",
        b"9999-12-31T23:59:59Z",
        b"2027-01-02T03:04:05.5Z",
        b"2027-01-02T03:04:05.1234Z",
        b"2027-01-02T03:04:05.Z",
        b"2027-01-02T03:04:05.",
        b"2027-01-02T03:04:05+05:30",
        b"2027-01-02T03:04:05-05:30",
        b"2027-01-02T03:04:05+0530",
        b"2027-01-02T03:04:05+05",
        b"2027-01-02T03:04:05+5",
        b"2027-01-02T03:04:05+05:3",
        b"2027-01-02T03:04:05+05:300",
        b"2027-01-02T03:04:05+99:99",
        b"2027-01-02T03:04:05z",
        b"2027-01-02T03:04:05UTC",
        b"2027-01-02T03:04:05+05:30x",
        b"2027-01-02T03:04",
        b"2027-01-02",
        b"",
        b"abcd-01-02T03:04:05Z",
        b"0x27-01-02T03:04:05Z",
        b"2027- 1-02T03:04:05Z",
        b"2027-+1-02T03:04:05Z",
        b"2027-1_-02T03:04:05Z",
        b"-001-01-01T00:00:00Z",
        b"2027-01-02T03:04:05.000Z",
        b"2027-01-02T03:04:05.999999999Z",
        b"1969-12-31T23:59:59Z",
        b"1970-01-01T00:00:00.001Z",
        b"2027-02-29T00:00:00Z",
        b"2028-02-29T00:00:00Z",
        b"2027-01-02T03:04:05+00:00",
        b"2027-01-02T03:04:05-00:30",
        b" 2027-01-02T03:04:05Z",
        b"2027-01-02T03:04:05+5:30",
        b"2027-01-02T03:04:05++05:30",
        b"2027-01-02T03:04:05+ab:cd",
    ];
    for (i, text) in texts.iter().enumerate() {
        let fields: Vec<(Vec<u8>, Json)> = vec![(
            b"d".to_vec(),
            Json::String(text.to_vec()),
        )];
        s29_pio(
            &format!("iso{:02}", i),
            crate::usage_limits::date_field(
                &fields,
                b"d",
                &mut |t: &[u8]| s29_parse_iso8601_ms(t),
            ),
        );
    }
}

// ---------- budget_of_json / meter_of_json ----------

#[derive(Clone, Drop)]
struct S29Bj {
    id: Vec<u8>,
    limit: Vec<u8>,
    spent: Vec<u8>,
    scope: Vec<u8>,
    per: Vec<u8>,
    coverage: Vec<u8>,
    models: Vec<u8>,
    vendors: Vec<u8>,
    picked: Vec<u8>,
    shared: Vec<u8>,
    resets: Vec<u8>,
    extra: Vec<u8>,
}

fn s29_bj() -> S29Bj {
    S29Bj {
        id: b"\"r1\"".to_vec(),
        limit: b"100".to_vec(),
        spent: b"12.5".to_vec(),
        scope: b"\"each\"".to_vec(),
        per: b"\"set\"".to_vec(),
        coverage: b"\"all\"".to_vec(),
        models: b"[]".to_vec(),
        vendors: b"[]".to_vec(),
        picked: b"true".to_vec(),
        shared: b"false".to_vec(),
        resets: b"\"2027-02-01T00:00:00Z\"".to_vec(),
        extra: Vec::new(),
    }
}

fn s29_budget_json(b: &S29Bj) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    let parts: Vec<(&[u8], &Vec<u8>)> = vec![
        (b"{\"ruleID\":", &b.id),
        (b",\"limitDollars\":", &b.limit),
        (b",\"spentDollars\":", &b.spent),
        (b",\"scope\":", &b.scope),
        (b",\"per\":", &b.per),
        (b",\"coverage\":", &b.coverage),
        (b",\"models\":", &b.models),
        (b",\"vendors\":", &b.vendors),
        (b",\"picked\":", &b.picked),
        (b",\"shared\":", &b.shared),
        (b",\"resetsAt\":", &b.resets),
    ];
    for (prefix, value) in parts.iter() {
        out.extend_from_slice(prefix);
        out.extend_from_slice(value);
    }
    out.extend_from_slice(&b.extra);
    out.push(b'}');
    out
}

fn s29_parse_exn(text: &[u8]) -> Json {
    match crate::json::parse(text) {
        Ok(value) => value,
        Err(_) => Json::Null,
    }
}

fn s29_pbudget(label: &str, text: &[u8]) {
    match crate::usage_limits::budget_of_json(
        &s29_parse_exn(text),
        &mut |t: &[u8]| s29_parse_iso8601_ms(t),
    ) {
        None => s29_p(label, b"<none>"),
        Some(b) => s29_p(label, &s29_budget_repr(&b)),
    }
}

fn s29_pmeter(label: &str, text: &[u8]) {
    match crate::usage_limits::meter_of_json(
        &s29_parse_exn(text),
        &mut |t: &[u8]| s29_parse_iso8601_ms(t),
    ) {
        None => s29_p(label, b"<none>"),
        Some(m) => s29_p(label, &s29_meter_repr(&m)),
    }
}

fn s29_section4() {
    s29_pbudget("bud-ok", &s29_budget_json(&s29_bj()));
    let mut b = s29_bj();
    b.limit = b"-0".to_vec();
    b.spent = b"0".to_vec();
    b.scope = b"\"combined\"".to_vec();
    b.per = b"\"model\"".to_vec();
    b.coverage = b"\"models\"".to_vec();
    b.models = b"[{\"providerID\":\"p1\",\"modelID\":\"m1\",\
                  \"name\":\"N1\",\"spentDollars\":1.25},\
                  {\"providerID\":\"p2\",\"modelID\":\"m2\",\
                  \"name\":\"N2\"}]"
        .to_vec();
    b.vendors =
        b"[{\"name\":\"v1\"},{\"name\":\"v2\",\"x\":1}]".to_vec();
    b.picked = b"false".to_vec();
    b.shared = b"true".to_vec();
    b.extra = b",\"inputPriceAtLeast\":2.5,\"unknown\":[1]".to_vec();
    s29_pbudget("bud-full", &s29_budget_json(&b));
    let mut b = s29_bj();
    b.extra = b",\"inputPriceAtLeast\":\"x\"".to_vec();
    s29_pbudget("bud-price-bad", &s29_budget_json(&b));
    let mut b = s29_bj();
    b.extra = b",\"inputPriceAtLeast\":1e999".to_vec();
    s29_pbudget("bud-price-inf", &s29_budget_json(&b));
    let mut b = s29_bj();
    b.extra = b",\"inputPriceAtLeast\":-3".to_vec();
    s29_pbudget("bud-price-neg", &s29_budget_json(&b));
    let mut bad: Vec<Vec<u8>> = Vec::new();
    let mut b = s29_bj();
    b.id = b"1".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.id = b"\"\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.limit = b"\"100\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.limit = b"1e999".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.limit = b"null".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.spent = b"true".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.scope = b"\"Each\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.scope = b"\"each \"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.per = b"\"models\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.coverage = b"\"set\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.models = b"{}".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.models = b"[1]".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.models =
        b"[{\"providerID\":\"p\",\"modelID\":\"m\"}]".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.models =
        b"[{\"providerID\":\"p\",\"modelID\":\"m\",\"name\":1}]"
            .to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.models = b"[{\"providerID\":\"p\",\"modelID\":\"m\",\
                  \"name\":\"n\",\"spentDollars\":1e999}]"
        .to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.vendors = b"\"v\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.vendors = b"[{\"name\":1}]".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.vendors = b"[\"v\"]".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.picked = b"\"true\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.shared = b"0".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.resets = b"\"tomorrow\"".to_vec();
    bad.push(s29_budget_json(&b));
    let mut b = s29_bj();
    b.resets = b"123".to_vec();
    bad.push(s29_budget_json(&b));
    bad.push(b"{}".to_vec());
    bad.push(b"[]".to_vec());
    bad.push(b"null".to_vec());
    bad.push(b"\"x\"".to_vec());
    bad.push(b"42".to_vec());
    bad.push(b"{\"ruleID\":\"r\"}".to_vec());
    for (i, text) in bad.iter().enumerate() {
        s29_pbudget(&format!("budbad{:02}", i), text);
    }
    // duplicate keys: direct construction, first wins
    let dup = Json::Object(vec![
        (b"ruleID".to_vec(), Json::String(b"first".to_vec())),
        (b"ruleID".to_vec(), Json::String(b"second".to_vec())),
        (b"limitDollars".to_vec(), Json::Number(b"1".to_vec())),
        (b"limitDollars".to_vec(), Json::Number(b"2".to_vec())),
        (b"spentDollars".to_vec(), Json::Number(b"3".to_vec())),
        (b"scope".to_vec(), Json::String(b"each".to_vec())),
        (b"per".to_vec(), Json::String(b"set".to_vec())),
        (b"coverage".to_vec(), Json::String(b"all".to_vec())),
        (b"models".to_vec(), Json::Array(Vec::new())),
        (b"vendors".to_vec(), Json::Array(Vec::new())),
        (b"picked".to_vec(), Json::Bool(true)),
        (b"shared".to_vec(), Json::Bool(false)),
        (
            b"resetsAt".to_vec(),
            Json::String(b"2027-02-01T00:00:00Z".to_vec()),
        ),
    ]);
    match crate::usage_limits::budget_of_json(
        &dup,
        &mut |t: &[u8]| s29_parse_iso8601_ms(t),
    ) {
        None => s29_p("bud-dup", b"<none>"),
        Some(b) => s29_p("bud-dup", &s29_budget_repr(&b)),
    }
    s29_pmeter(
        "meter-ok",
        b"{\"status\":\"ok\",\"percent\":42.5,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"}",
    );
    s29_pmeter(
        "meter-limited",
        b"{\"status\":\"rate-limited\",\"percent\":100,\
           \"resetsAt\":\"2027-01-03T00:00:00.250+01:00\"}",
    );
    let bad_meters: Vec<&[u8]> = vec![
        b"{\"status\":\"OK\",\"percent\":1,\"resetsAt\":\"2027-01-03T00:00:00Z\"}",
        b"{\"status\":\"ok\",\"percent\":1e999,\"resetsAt\":\"2027-01-03T00:00:00Z\"}",
        b"{\"status\":\"ok\",\"percent\":\"1\",\"resetsAt\":\"2027-01-03T00:00:00Z\"}",
        b"{\"status\":\"ok\",\"percent\":-0,\"resetsAt\":\"bad\"}",
        b"{\"percent\":1,\"resetsAt\":\"2027-01-03T00:00:00Z\"}",
        b"[]",
        b"null",
        b"{}",
    ];
    for (i, text) in bad_meters.iter().enumerate() {
        s29_pmeter(&format!("meterbad{:02}", i), text);
    }
    s29_pmeter(
        "meter-negzero",
        b"{\"status\":\"ok\",\"percent\":-0,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\",\"extra\":true}",
    );
}

// ---------- scripted service ----------

#[derive(Clone, Drop)]
enum S29Answer {
    Answer(Result<(i64, Vec<u8>), Vec<u8>>),
    Raise(Vec<u8>),
}

#[derive(Drop)]
struct S29Script {
    log: Vec<Vec<u8>>,
    answers: Vec<S29Answer>,
    nows: Vec<i64>,
}

#[derive(Clone, Drop)]
struct S29Cfg {
    cred: Result<Option<CredentialValue>, Vec<u8>>,
    cred_raise: Option<Vec<u8>>,
    answers: Vec<S29Answer>,
    nows: Vec<i64>,
    refresh_raise: Option<Vec<u8>>,
    now_raise: bool,
}

fn s29_cfg() -> S29Cfg {
    S29Cfg {
        cred: Ok(None),
        cred_raise: None,
        answers: Vec::new(),
        nows: Vec::new(),
        refresh_raise: None,
        now_raise: false,
    }
}

fn s29_headers_repr(headers: &[(Vec<u8>, Vec<u8>)]) -> Vec<u8> {
    let mut parts: Vec<Vec<u8>> = Vec::new();
    for (k, v) in headers.iter() {
        let mut part = k.clone();
        part.push(b'=');
        part.extend_from_slice(v);
        parts.push(part);
    }
    s29_join(&parts, b'&')
}

fn s29_make_svc(cfg: S29Cfg) -> (Service, Rc<RefCell<S29Script>>) {
    let script = Rc::new(RefCell::new(S29Script {
        log: Vec::new(),
        answers: cfg.answers.clone(),
        nows: cfg.nows.clone(),
    }));
    let cred = cfg.cred.clone();
    let cred_raise = cfg.cred_raise.clone();
    let refresh_raise = cfg.refresh_raise.clone();
    let now_raise = cfg.now_raise;
    let s1 = script.clone();
    let s2 = script.clone();
    let s3 = script.clone();
    let s4 = script.clone();
    let service = crate::usage_limits::make_service(
        Box::new(move || {
            s1.borrow_mut().log.push(b"credential".to_vec());
            match &cred_raise {
                Some(msg) => Err(msg.clone()),
                None => Ok(cred.clone()),
            }
        }),
        Box::new(move |url: &[u8], headers: &[(Vec<u8>, Vec<u8>)]| {
            let mut entry: Vec<u8> = b"get ".to_vec();
            entry.extend_from_slice(url);
            entry.extend_from_slice(b" ?");
            entry.extend_from_slice(&s29_headers_repr(headers));
            let mut script = s2.borrow_mut();
            script.log.push(entry);
            if script.answers.is_empty() {
                Ok(Err(b"no-script".to_vec()))
            } else {
                match script.answers.remove(0) {
                    S29Answer::Answer(answer) => Ok(answer),
                    S29Answer::Raise(msg) => Err(msg),
                }
            }
        }),
        Box::new(move |arg: &[u8]| {
            let mut entry: Vec<u8> = b"refresh ".to_vec();
            entry.extend_from_slice(arg);
            s3.borrow_mut().log.push(entry);
            match &refresh_raise {
                Some(msg) => Err(msg.clone()),
                None => Ok(()),
            }
        }),
        Box::new(move || {
            let mut script = s4.borrow_mut();
            script.log.push(b"now".to_vec());
            if now_raise {
                Err(b"now-boom".to_vec())
            } else if script.nows.is_empty() {
                Ok(0)
            } else {
                Ok(script.nows.remove(0))
            }
        }),
        Box::new(|text: &[u8]| s29_parse_iso8601_ms(text)),
        Box::new(|metadata: &Metadata| s29_console_server(metadata)),
        Box::new(|access: &[u8], metadata: &Metadata| {
            s29_console_headers(access, metadata)
        }),
    );
    (service, script)
}

fn s29_flush_log(label: &str, script: &Rc<RefCell<S29Script>>) {
    let log = std::mem::take(&mut script.borrow_mut().log);
    for (i, entry) in log.iter().enumerate() {
        s29_p(&format!("{}-log{}", label, i), entry);
    }
}

fn s29_key_cred(metadata: Option<Metadata>) -> CredentialValue {
    CredentialValue::Key {
        key: b"KEY".to_vec(),
        metadata,
    }
}

fn s29_oauth_cred(metadata: Option<Metadata>) -> CredentialValue {
    CredentialValue::OAuth {
        access: b"ACC".to_vec(),
        metadata,
    }
}

fn s29_ws_meta(extra: Vec<(Vec<u8>, Json)>) -> Option<Metadata> {
    let mut metadata: Metadata = vec![
        (b"orgID".to_vec(), Json::String(b"ws1".to_vec())),
        (
            b"orgName".to_vec(),
            Json::String(b"Workspace One".to_vec()),
        ),
    ];
    metadata.extend(extra);
    Some(metadata)
}

fn s29_budgets_body() -> Vec<u8> {
    let mut out: Vec<u8> = b"[".to_vec();
    out.extend_from_slice(&s29_budget_json(&s29_bj()));
    out.push(b']');
    out
}

fn s29_go_body() -> Vec<u8> {
    b"{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":10,\
       \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"weekly\":\
       {\"status\":\"rate-limited\",\"percent\":100,\
       \"resetsAt\":\"2027-01-09T00:00:00Z\"},\"monthly\":\
       {\"status\":\"ok\",\"percent\":55.5,\
       \"resetsAt\":\"2027-02-01T00:00:00Z\"}}}"
        .to_vec()
}

fn s29_ok_answer(status: i64, body: Vec<u8>) -> S29Answer {
    S29Answer::Answer(Ok((status, body)))
}

fn s29_pget(
    label: &str,
    svc: &mut Service,
    script: &Rc<RefCell<S29Script>>,
) {
    match crate::usage_limits::get(svc) {
        Err(msg) => {
            let mut out: Vec<u8> = b"raised|".to_vec();
            out.extend_from_slice(&msg);
            s29_p(label, &out);
        }
        Ok(Err(e)) => {
            let mut out: Vec<u8> = b"error|".to_vec();
            out.extend_from_slice(&s29_unavail_repr(&e));
            s29_p(label, &out);
        }
        Ok(Ok(None)) => s29_p(label, b"none"),
        Ok(Ok(Some(info))) => {
            let mut out: Vec<u8> = b"some|".to_vec();
            out.extend_from_slice(&s29_info_repr(&info));
            s29_p(label, &out);
        }
    }
    s29_flush_log(label, script);
}

// ---------- read_budgets / read_go direct ----------

fn s29_run_budgets(
    label: &str,
    answers: Vec<S29Answer>,
    server: &[u8],
    cred: &CredentialValue,
) {
    let mut cfg = s29_cfg();
    cfg.answers = answers;
    let (mut svc, script) = s29_make_svc(cfg);
    match crate::usage_limits::read_budgets(&mut svc, server, cred) {
        Err(msg) => {
            let mut out: Vec<u8> = b"raised|".to_vec();
            out.extend_from_slice(&msg);
            s29_p(label, &out);
        }
        Ok(Err(e)) => {
            let mut out: Vec<u8> = b"error|".to_vec();
            out.extend_from_slice(&s29_unavail_repr(&e));
            s29_p(label, &out);
        }
        Ok(Ok(budgets)) => {
            let mut parts: Vec<Vec<u8>> = Vec::new();
            for budget in budgets.iter() {
                parts.push(s29_budget_repr(budget));
            }
            let mut out: Vec<u8> = b"ok|".to_vec();
            out.extend_from_slice(&s29_join(&parts, b'/'));
            s29_p(label, &out);
        }
    }
    s29_flush_log(label, &script);
}

fn s29_run_go(
    label: &str,
    answers: Vec<S29Answer>,
    server: &[u8],
    cred: &CredentialValue,
    workspace_id: &[u8],
) {
    let mut cfg = s29_cfg();
    cfg.answers = answers;
    let (mut svc, script) = s29_make_svc(cfg);
    match crate::usage_limits::read_go(
        &mut svc,
        server,
        cred,
        workspace_id,
    ) {
        Err(msg) => {
            let mut out: Vec<u8> = b"raised|".to_vec();
            out.extend_from_slice(&msg);
            s29_p(label, &out);
        }
        Ok(Err(e)) => {
            let mut out: Vec<u8> = b"error|".to_vec();
            out.extend_from_slice(&s29_unavail_repr(&e));
            s29_p(label, &out);
        }
        Ok(Ok(None)) => s29_p(label, b"none"),
        Ok(Ok(Some(g))) => {
            let mut out: Vec<u8> = b"some|".to_vec();
            out.extend_from_slice(&s29_go_repr(&g));
            s29_p(label, &out);
        }
    }
    s29_flush_log(label, &script);
}

fn s29_section5() {
    let cred = s29_key_cred(s29_ws_meta(Vec::new()));
    let server: &[u8] = b"https://srv/console";
    s29_run_budgets(
        "rb-ok",
        vec![s29_ok_answer(200, s29_budgets_body())],
        server,
        &cred,
    );
    s29_run_budgets(
        "rb-empty",
        vec![s29_ok_answer(204, b"[]".to_vec())],
        server,
        &cred,
    );
    let mut b2 = s29_bj();
    b2.id = b"\"r2\"".to_vec();
    let mut two: Vec<u8> = b"[".to_vec();
    two.extend_from_slice(&s29_budget_json(&s29_bj()));
    two.push(b',');
    two.extend_from_slice(&s29_budget_json(&b2));
    two.push(b']');
    s29_run_budgets(
        "rb-two",
        vec![s29_ok_answer(201, two)],
        server,
        &cred,
    );
    s29_run_budgets(
        "rb-403",
        vec![s29_ok_answer(403, b"denied".to_vec())],
        server,
        &cred,
    );
    for status in [199i64, 299, 300, 404, 500, 0, -1] {
        s29_run_budgets(
            &format!("rb-status{}", status),
            vec![s29_ok_answer(status, s29_budgets_body())],
            server,
            &cred,
        );
    }
    s29_run_budgets(
        "rb-transport",
        vec![S29Answer::Answer(Err(b"conn refused \xff".to_vec()))],
        server,
        &cred,
    );
    s29_run_budgets(
        "rb-transport-empty",
        vec![S29Answer::Answer(Err(Vec::new()))],
        server,
        &cred,
    );
    s29_run_budgets(
        "rb-raise",
        vec![S29Answer::Raise(b"http-boom".to_vec())],
        server,
        &cred,
    );
    let mut bodies: Vec<Vec<u8>> = vec![
        Vec::new(),
        b"not json".to_vec(),
        b"{}".to_vec(),
        b"null".to_vec(),
        b"42".to_vec(),
        b"[{}]".to_vec(),
    ];
    let mut body: Vec<u8> = b"[".to_vec();
    body.extend_from_slice(&s29_budget_json(&s29_bj()));
    body.extend_from_slice(b",{}]");
    bodies.push(body);
    let mut body: Vec<u8> = b"[{}, ".to_vec();
    body.extend_from_slice(&s29_budget_json(&s29_bj()));
    body.push(b']');
    bodies.push(body);
    let mut body = s29_budgets_body();
    body.extend_from_slice(b" trailing");
    bodies.push(body);
    let mut body: Vec<u8> = b"// comment\n".to_vec();
    body.extend_from_slice(&s29_budgets_body());
    bodies.push(body);
    for (i, body) in bodies.into_iter().enumerate() {
        s29_run_budgets(
            &format!("rb-body{:02}", i),
            vec![s29_ok_answer(200, body)],
            server,
            &cred,
        );
    }
    s29_run_budgets(
        "rb-slash-server",
        vec![s29_ok_answer(200, b"[]".to_vec())],
        b"https://srv/console/",
        &cred,
    );
    s29_run_budgets(
        "rb-oauth",
        vec![s29_ok_answer(200, b"[]".to_vec())],
        server,
        &s29_oauth_cred(s29_ws_meta(Vec::new())),
    );
    s29_run_budgets(
        "rb-ext",
        vec![s29_ok_answer(200, b"[]".to_vec())],
        server,
        &CredentialValue::External {
            metadata: s29_ws_meta(Vec::new()),
        },
    );
    s29_run_budgets(
        "rb-no-org",
        vec![s29_ok_answer(200, b"[]".to_vec())],
        server,
        &s29_key_cred(None),
    );
    s29_run_budgets(
        "rb-org-nonstring",
        vec![s29_ok_answer(200, b"[]".to_vec())],
        server,
        &s29_key_cred(Some(vec![(
            b"orgID".to_vec(),
            Json::Number(b"3".to_vec()),
        )])),
    );
    s29_run_go(
        "rg-ok",
        vec![s29_ok_answer(200, s29_go_body())],
        server,
        &cred,
        b"ws1",
    );
    s29_run_go(
        "rg-403",
        vec![s29_ok_answer(403, s29_go_body())],
        server,
        &cred,
        b"ws1",
    );
    for status in [199i64, 299, 300, 401, 500] {
        s29_run_go(
            &format!("rg-status{}", status),
            vec![s29_ok_answer(status, s29_go_body())],
            server,
            &cred,
            b"ws1",
        );
    }
    s29_run_go(
        "rg-transport",
        vec![S29Answer::Answer(Err(b"dns".to_vec()))],
        server,
        &cred,
        b"ws1",
    );
    s29_run_go(
        "rg-raise",
        vec![S29Answer::Raise(b"go-boom".to_vec())],
        server,
        &cred,
        b"ws1",
    );
    let go_bodies: Vec<Vec<u8>> = vec![
        Vec::new(),
        b"{}".to_vec(),
        b"{\"usage\":null}".to_vec(),
        b"{\"usage\":[]}".to_vec(),
        b"{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":1,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}"
            .to_vec(),
        b"{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":1,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"weekly\":\
           {\"status\":\"ok\",\"percent\":2,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"monthly\":\
           {\"status\":\"bogus\",\"percent\":3,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}"
            .to_vec(),
        b"[]".to_vec(),
        b"null".to_vec(),
    ];
    for (i, body) in go_bodies.into_iter().enumerate() {
        s29_run_go(
            &format!("rg-body{:02}", i),
            vec![s29_ok_answer(200, body)],
            server,
            &cred,
            b"ws1",
        );
    }
    s29_run_go(
        "rg-server-path",
        vec![s29_ok_answer(200, s29_go_body())],
        b"https://srv/console/deep/path",
        &cred,
        b"ws1",
    );
    s29_run_go(
        "rg-server-noscheme",
        vec![s29_ok_answer(200, s29_go_body())],
        b"srv/console",
        &cred,
        b"ws1",
    );
    s29_run_go(
        "rg-ext",
        vec![s29_ok_answer(403, Vec::new())],
        server,
        &CredentialValue::External {
            metadata: s29_ws_meta(Vec::new()),
        },
        b"",
    );
}

// ---------- announce ----------

fn s29_pannounce(
    label: &str,
    svc: &mut Service,
    script: &Rc<RefCell<S29Script>>,
    workspace_id: &[u8],
    print_result: bool,
) {
    match crate::usage_limits::announce(svc, workspace_id) {
        Err(msg) => {
            if print_result {
                let mut out: Vec<u8> = b"raised|".to_vec();
                out.extend_from_slice(&msg);
                s29_p(label, &out);
            }
        }
        Ok(()) => {
            if print_result {
                s29_p(label, b"ok");
            }
        }
    }
    s29_flush_log(label, script);
}

fn s29_section6() {
    let mut cfg = s29_cfg();
    cfg.nows = vec![1000, 60999, 61000, 61001, 121000];
    let (mut svc, script) = s29_make_svc(cfg);
    for (i, ws) in [b"ws1".as_slice(), b"ws1", b"ws1", b"ws2", b"ws1"]
        .iter()
        .enumerate()
    {
        s29_pannounce(
            &format!("ann{}", i),
            &mut svc,
            &script,
            ws,
            true,
        );
    }
    // clock going backwards: suppressed
    let mut cfg = s29_cfg();
    cfg.nows = vec![100000, 0, 159999, 160000];
    let (mut svc, script) = s29_make_svc(cfg);
    for i in 0..4 {
        s29_pannounce(
            &format!("annback{}", i),
            &mut svc,
            &script,
            b"ws",
            false,
        );
    }
    // refresh raising: announced already replaced
    let mut cfg = s29_cfg();
    cfg.nows = vec![5000, 6000, 65000];
    cfg.refresh_raise = Some(b"refresh-boom".to_vec());
    let (mut svc, script) = s29_make_svc(cfg);
    for i in 0..3 {
        s29_pannounce(
            &format!("annraise{}", i),
            &mut svc,
            &script,
            b"ws",
            true,
        );
    }
    let mut cfg = s29_cfg();
    cfg.now_raise = true;
    let (mut svc, script) = s29_make_svc(cfg);
    s29_pannounce("ann-nowraise", &mut svc, &script, b"ws", true);
}

// ---------- get ----------

fn s29_get_case(label: &str, cfg: S29Cfg) {
    let (mut svc, script) = s29_make_svc(cfg);
    s29_pget(label, &mut svc, &script);
}

fn s29_ok_answers() -> Vec<S29Answer> {
    vec![
        s29_ok_answer(200, s29_budgets_body()),
        s29_ok_answer(200, s29_go_body()),
    ]
}

fn s29_section7() {
    let mut cfg = s29_cfg();
    cfg.cred = Err(b"resolve failed".to_vec());
    s29_get_case("get-cred-error", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Err(Vec::new());
    s29_get_case("get-cred-error-empty", cfg);
    let mut cfg = s29_cfg();
    cfg.cred_raise = Some(b"cred-boom".to_vec());
    s29_get_case("get-cred-raise", cfg);
    s29_get_case("get-none", s29_cfg());
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(CredentialValue::External {
        metadata: s29_ws_meta(Vec::new()),
    }));
    s29_get_case("get-ext", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(None)));
    s29_get_case("get-no-org", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(Some(vec![(
        b"orgID".to_vec(),
        Json::Bool(true),
    )]))));
    s29_get_case("get-org-nonstring", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(Some(vec![
        (b"orgID".to_vec(), Json::Number(b"1".to_vec())),
        (b"orgID".to_vec(), Json::String(b"ws1".to_vec())),
    ]))));
    s29_get_case("get-org-dup-nonstring-first", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = s29_ok_answers();
    cfg.nows = vec![1000];
    s29_get_case("get-ok", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_oauth_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = s29_ok_answers();
    cfg.nows = vec![1000];
    s29_get_case("get-ok-oauth", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![
        s29_ok_answer(200, s29_budgets_body()),
        s29_ok_answer(403, Vec::new()),
    ];
    cfg.nows = vec![1000];
    s29_get_case("get-go-none", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![
        s29_ok_answer(403, Vec::new()),
        s29_ok_answer(200, s29_go_body()),
    ];
    cfg.nows = vec![1000];
    s29_get_case("get-budgets-403-go-ok", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![S29Answer::Answer(Err(b"down".to_vec()))];
    s29_get_case("get-budgets-error", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![
        s29_ok_answer(200, s29_budgets_body()),
        s29_ok_answer(500, b"x".to_vec()),
    ];
    s29_get_case("get-go-error", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![S29Answer::Raise(b"http-boom".to_vec())];
    s29_get_case("get-http-raise-budgets", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![
        s29_ok_answer(200, b"[]".to_vec()),
        S29Answer::Raise(b"go-boom".to_vec()),
    ];
    s29_get_case("get-http-raise-go", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = s29_ok_answers();
    cfg.nows = vec![1000];
    cfg.refresh_raise = Some(b"refresh-boom".to_vec());
    s29_get_case("get-refresh-raise", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = s29_ok_answers();
    cfg.now_raise = true;
    s29_get_case("get-now-raise-go", cfg);
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    cfg.answers = vec![
        s29_ok_answer(200, b"[]".to_vec()),
        s29_ok_answer(403, Vec::new()),
    ];
    cfg.now_raise = true;
    s29_get_case("get-now-raise-nogo", cfg);
    // orgName variants + server metadata variants
    let variant = |label: &str, metadata: Option<Metadata>| {
        let mut cfg = s29_cfg();
        cfg.cred = Ok(Some(s29_key_cred(metadata)));
        cfg.answers = vec![
            s29_ok_answer(200, b"[]".to_vec()),
            s29_ok_answer(403, Vec::new()),
        ];
        s29_get_case(label, cfg);
    };
    variant(
        "get-name-absent",
        Some(vec![(
            b"orgID".to_vec(),
            Json::String(b"ws1".to_vec()),
        )]),
    );
    variant(
        "get-name-nonstring",
        Some(vec![
            (b"orgID".to_vec(), Json::String(b"ws1".to_vec())),
            (b"orgName".to_vec(), Json::Number(b"2".to_vec())),
        ]),
    );
    variant(
        "get-name-empty",
        Some(vec![
            (b"orgID".to_vec(), Json::String(b"ws1".to_vec())),
            (b"orgName".to_vec(), Json::String(Vec::new())),
        ]),
    );
    variant(
        "get-org-empty",
        Some(vec![
            (b"orgID".to_vec(), Json::String(Vec::new())),
            (b"orgName".to_vec(), Json::String(b"N".to_vec())),
        ]),
    );
    variant(
        "get-server-custom",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::String(b"https://custom.example/base".to_vec()),
        )]),
    );
    variant(
        "get-server-legacy",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::String(b"https://console.opencode.ai".to_vec()),
        )]),
    );
    variant(
        "get-server-legacy-path",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::String(
                b"https://console.opencode.ai/foo".to_vec(),
            ),
        )]),
    );
    variant(
        "get-server-legacy-prefix-only",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::String(
                b"https://console.opencode.ai.evil/x".to_vec(),
            ),
        )]),
    );
    variant(
        "get-server-nonstring",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::Number(b"1".to_vec()),
        )]),
    );
    variant(
        "get-server-empty",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::String(Vec::new()),
        )]),
    );
    variant(
        "get-server-trailing-slash",
        s29_ws_meta(vec![(
            b"server".to_vec(),
            Json::String(b"https://srv/".to_vec()),
        )]),
    );
    // announce throttle across get calls, same service
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(s29_ws_meta(Vec::new()))));
    let mut answers = s29_ok_answers();
    answers.extend(s29_ok_answers());
    answers.extend(s29_ok_answers());
    cfg.answers = answers;
    cfg.nows = vec![1000, 30000, 61000];
    let (mut svc, script) = s29_make_svc(cfg);
    s29_pget("get-throttle1", &mut svc, &script);
    s29_pget("get-throttle2", &mut svc, &script);
    s29_pget("get-throttle3", &mut svc, &script);
}

// ---------- counterexample supplements ----------

fn s29_section8() {
    // announce at 63-bit extremes: subtraction wraps
    let mut cfg = s29_cfg();
    cfg.nows = vec![
        4611686018427357903,
        -4611686018427357904,
        -4611686018427297905,
        -4611686018427297904,
    ];
    let (mut svc, script) = s29_make_svc(cfg);
    for i in 0..4 {
        s29_pannounce(
            &format!("xann{}", i),
            &mut svc,
            &script,
            b"",
            false,
        );
    }
    // duplicate orgID, string first: proceeds with first
    let mut cfg = s29_cfg();
    cfg.cred = Ok(Some(s29_key_cred(Some(vec![
        (b"orgID".to_vec(), Json::String(b"ws1".to_vec())),
        (b"orgID".to_vec(), Json::Number(b"1".to_vec())),
    ]))));
    cfg.answers = vec![
        s29_ok_answer(200, b"[]".to_vec()),
        s29_ok_answer(403, Vec::new()),
    ];
    s29_get_case("x-org-dup-string-first", cfg);
    // duplicate usage / rolling keys in Go body: parse dedup
    let cred = s29_key_cred(s29_ws_meta(Vec::new()));
    let mut cfg = s29_cfg();
    cfg.answers = vec![s29_ok_answer(
        200,
        b"{\"usage\":null,\"usage\":{\"rolling\":\
           {\"status\":\"rate-limited\",\"percent\":1,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"},\
           \"rolling\":{\"status\":\"ok\",\"percent\":2,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"},\
           \"weekly\":{\"status\":\"ok\",\"percent\":3,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"},\
           \"monthly\":{\"status\":\"ok\",\"percent\":4,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}"
            .to_vec(),
    )];
    let (mut svc, script) = s29_make_svc(cfg);
    match crate::usage_limits::read_go(
        &mut svc,
        b"https://srv/console",
        &cred,
        b"ws1",
    ) {
        Ok(Ok(Some(g))) => s29_p("x-go-dup", &s29_go_repr(&g)),
        Ok(Ok(None)) => s29_p("x-go-dup", b"none"),
        Ok(Err(e)) => {
            let mut out: Vec<u8> = b"error|".to_vec();
            out.extend_from_slice(&s29_unavail_repr(&e));
            s29_p("x-go-dup", &out);
        }
        Err(msg) => {
            let mut out: Vec<u8> = b"raised|".to_vec();
            out.extend_from_slice(&msg);
            s29_p("x-go-dup", &out);
        }
    }
    s29_flush_log("x-go-dup", &script);
    s29_pfo(
        "x-finite-hexfloat",
        crate::usage_limits::finite_field(
            &vec![(b"n".to_vec(), Json::Number(b"0x1p4".to_vec()))],
            b"n",
        ),
    );
    s29_pmeter(
        "x-meter-huge",
        b"{\"status\":\"ok\",\"percent\":1e308,\
           \"resetsAt\":\"2027-01-03T00:00:00Z\"}",
    );
    let texts: Vec<&[u8]> = vec![
        b"2027-01-02T03:04:05+:",
        b"2027-01-02T03:04:05+:30",
        b"2027-01-02T03:04:05.5x",
        b"2027-01-02T03:04:05+::",
        b"2027-01-02T03:04:05-00:00",
    ];
    for (i, text) in texts.iter().enumerate() {
        let fields: Vec<(Vec<u8>, Json)> = vec![(
            b"d".to_vec(),
            Json::String(text.to_vec()),
        )];
        s29_pio(
            &format!("xiso{}", i),
            crate::usage_limits::date_field(
                &fields,
                b"d",
                &mut |t: &[u8]| s29_parse_iso8601_ms(t),
            ),
        );
    }
}

fn slice29_usage_limits_run() {
    s29_section1();
    s29_section2();
    s29_section3();
    s29_section4();
    s29_section5();
    s29_section6();
    s29_section7();
    s29_section8();
}

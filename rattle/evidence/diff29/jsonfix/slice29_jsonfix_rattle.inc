// Slice 29 differential: json float_of_string_opt leading
// C isspace fix; mirror of slice29_jsonfix_oracle.inc.
fn slice29_jsonfix_run() {
    fn show(label: String, value: Option<f64>) {
        match value {
            None => println!("{} None", label),
            Some(f) => println!("{} {}", label, f.to_bits() as i64),
        }
    }
    let cases: Vec<&[u8]> = vec![
        b"1", b" 1", b"\t1", b"\n1", b"\x0b1", b"\x0c1", b"\r1",
        b" \t\n\x0b\x0c\r1", b"1 ", b"1\t", b"1\n", b"1\x0b", b"1\x0c",
        b"1\r", b" +1", b" -1", b"+ 1", b"- 1", b"  inf", b" -inf",
        b" +infinity", b" nan", b" -nan", b" 0x10", b" -0x1.8p1",
        b" _1", b" 1e5", b" .5", b"  ", b"", b" \x001", b"\xa01",
        b"1 2", b" + 1", b"\x0b\x0b-2.5e2", b"\x0b+0", b" -0",
    ];
    for (i, s) in cases.iter().enumerate() {
        show(format!("f{}", i), json::float_of_string_opt(s));
        show(
            format!("a{}", i),
            json::as_float(&json::Json::Number(s.to_vec())),
        );
    }
    println!(
        "eq1 {}",
        json::equal(
            &json::Json::Number(b" 1".to_vec()),
            &json::Json::Number(b"1.0".to_vec())
        )
    );
    println!(
        "eq2 {}",
        json::equal(
            &json::Json::Number(b"\x0b2".to_vec()),
            &json::Json::Number(b"2".to_vec())
        )
    );
    println!(
        "eq3 {}",
        json::equal(
            &json::Json::Number(b"1 ".to_vec()),
            &json::Json::Number(b"1".to_vec())
        )
    );
    let durations: Vec<&[u8]> = vec![
        b"\x0b5",
        b"\x0b5 seconds",
        b"5 seconds",
        b"\x0b-2 minutes",
        b" \x0b5 seconds",
        b"\x0b\x0b1.5 hours",
    ];
    for (i, s) in durations.iter().enumerate() {
        show(format!("d{}", i), generation::duration_of_string(s));
    }
}

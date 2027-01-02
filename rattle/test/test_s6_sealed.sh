#!/bin/bash
# S6 sealed+tokenizer synthetic test (copy batch 1).
# Builds sealed.rt + tokenizer.rt + a synthetic harness
# as one crate against the precompiled std (.rti roots
# only, same shape as ../build.sh; never std sources).
# Synthetic data only; no real key material anywhere:
# salt/nonce/tag/verifier bytes below are fixed filler,
# and no crypto is performed (std gap, see sealed.rt).
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat src/sealed.rt src/tokenizer.rt > "$TMP/s6.rt"
cat >> "$TMP/s6.rt" <<'EOF'

fn check(cond: bool, name: &str) {
    if !cond {
        eprintln!("FAIL {}", name);
        std::process::exit(1);
    }
    println!("ok {}", name);
}

fn join(tokens: &Vec<String>) -> String {
    let mut out = String::new();
    let mut i: usize = 0;
    while i < tokens.len() {
        if i > 0 {
            out.push_str("|");
        }
        out.push_str(&tokens[i]);
        i += 1;
    }
    out
}

pub fn main() {
    // --- mode enum round trips ---
    check(sealed_mode_to_string(&SealedMode::NoneMode) == "none", "mode none str");
    check(sealed_mode_to_string(&SealedMode::Machine) == "machine", "mode machine str");
    check(sealed_mode_to_string(&SealedMode::UserKey) == "user-key", "mode user-key str");
    check(sealed_mode_to_string(&SealedMode::MachineUserKey) == "machine+user-key", "mode machine+user-key str");
    check(sealed_mode_byte(&SealedMode::MachineUserKey) == 3, "mode byte 3");
    match sealed_mode_of_string("machine+user-key") {
        Some(m) => check(sealed_mode_byte(&m) == 3, "mode of string"),
        None => check(false, "mode of string"),
    }
    check(sealed_mode_of_string("bogus").is_none(), "mode of string rejects");
    check(sealed_mode_byte(&sealed_mode_of_byte(0xfb)) == 3, "mode of byte masks &3");
    check(sealed_default_iters() == 120000, "default iters");
    check(sealed_max_iters() == 2000000, "max iters");

    // --- envelope header build/parse, synthetic filler ---
    let salt: Vec<u8> = vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    let nonce: Vec<u8> = vec![0xaa; 12];
    let tag: Vec<u8> = vec![0xbb; 16];
    let ct: Vec<u8> = vec![0xcc; 17];
    let hdr_bytes = sealed_build_header(
        &SealedMode::MachineUserKey, 120000, &salt, &nonce, &tag, &ct, true,
    ).expect("build header");
    check(hdr_bytes.len() == 78, "header len 61+17");
    check(sealed_is_sealed_bytes(&hdr_bytes), "is sealed bytes");
    check(hdr_bytes[8] == 7, "mode byte 3|terminator 4");
    let hdr = sealed_parse_header(&hdr_bytes).expect("parse header");
    check(sealed_mode_byte(&hdr.mode) == 3, "parsed mode");
    check(hdr.iters == 120000, "parsed iters");
    check(hdr.salt == salt, "parsed salt");
    check(hdr.has_verifier, "parsed has verifier");
    check(hdr.verifier_nonce == nonce, "parsed nonce");
    check(hdr.verifier_tag == tag, "parsed tag");
    check(hdr.verifier_ct == ct, "parsed verifier ct");
    check(hdr.header_len == 78, "parsed header_len");
    check(hdr.terminator, "parsed terminator");

    // none mode: iters forced 0, zero nonce/tag, vlen 0
    let none_bytes = sealed_build_header(
        &SealedMode::NoneMode, 999, &salt, &[], &[], &[], false,
    ).expect("build none header");
    check(none_bytes.len() == 61, "none header len 61");
    let none_hdr = sealed_parse_header(&none_bytes).expect("parse none header");
    check(none_hdr.iters == 0, "none iters 0");
    check(!none_hdr.has_verifier, "none no verifier");
    check(!none_hdr.terminator, "none no terminator");

    // --- unified refusal shapes (None) ---
    check(sealed_parse_header(b"DUCKDB7\nrest").is_none(), "reject plain magic");
    check(sealed_parse_header(&hdr_bytes[..40]).is_none(), "reject truncated <61");
    let mut bad = hdr_bytes.clone();
    bad[8] = 0x0b; // unknown bit 3
    check(sealed_parse_header(&bad).is_none(), "reject unknown mode bits");
    let mut bad2 = hdr_bytes.clone();
    bad2[9] = 0; bad2[10] = 0; bad2[11] = 0; bad2[12] = 0; // iters 0, encrypted
    check(sealed_parse_header(&bad2).is_none(), "reject iters 0 encrypted");
    let mut bad3 = hdr_bytes.clone();
    bad3[57] = 0; bad3[58] = 0; bad3[59] = 0x10; bad3[60] = 0x01; // vlen 4097
    check(sealed_parse_header(&bad3).is_none(), "reject vlen >4096");
    let mut bad4 = hdr_bytes.clone();
    bad4[59] = 0x10; bad4[60] = 0; // vlen 4096 but file short
    check(sealed_parse_header(&bad4).is_none(), "reject vlen past eof");
    check(sealed_build_header(&SealedMode::Machine, 1, &[1, 2], &nonce, &tag, &ct, false).is_none(), "build rejects short salt");

    // --- factor material domain separation ---
    let m = sealed_factor_material(&SealedMode::Machine, None, Some("synth-machine")).expect("machine material");
    check(m == b"duck-machine\0synth-machine".to_vec(), "machine material bytes");
    let u = sealed_factor_material(&SealedMode::UserKey, Some("synth-pass"), None).expect("user material");
    check(u == b"duck-user-key\0synth-pass".to_vec(), "user material bytes");
    let both = sealed_factor_material(&SealedMode::MachineUserKey, Some("synth-pass"), Some("synth-machine")).expect("both material");
    check(both == b"duck-machine+user-key\0synth-machine\0synth-pass".to_vec(), "both material bytes");
    check(sealed_factor_material(&SealedMode::MachineUserKey, None, Some("x")).is_none(), "missing factor none");
    check(sealed_factor_material(&SealedMode::NoneMode, Some("x"), Some("y")).is_none(), "none mode no material");

    // --- tokenizer: ASCII fold + separators ---
    let t = tok_tokenize(b"Hello, WORLD 123 foo_bar");
    check(join(&t) == "hello|world|123|foo|bar", "ascii tokenize");
    check(tok_doc_len_units(&t, true) == 20, "ascii len units 5*4");

    // --- CJK interleaved unigram/bigram (phase 202) ---
    let cjk = tok_tokenize("数据库".as_bytes());
    check(join(&cjk) == "数|数据|据|据库|库", "cjk uni/bi interleave");
    // quarter-token length: one CJK segment = 4 units
    check(tok_doc_len_units(&cjk, true) == 4, "cjk segment 4 units");
    check(tok_doc_len_units(&cjk, false) == 20, "uniform 4/token when not applies");

    // mixed: word/CJK segments cut each other
    let mixed = tok_tokenize("abc数据库def".as_bytes());
    check(join(&mixed) == "abc|数|数据|据|据库|库|def", "mixed segments");
    // units: abc 4 + cjk segment 4 + def 4
    check(tok_doc_len_units(&mixed, true) == 12, "mixed len units");

    // phase 278 shape: database <3 CJK> database <3 CJK>
    // sqlite token count 4 -> 16 units (was 12 tokens)
    let doc = tok_tokenize("database 数据库 database 数据库".as_bytes());
    check(tok_doc_len_units(&doc, true) == 16, "lenq4 doc units");

    // dropped mark rd1: e + U+0301 + x stays one word "ex"
    let mark = tok_tokenize("e\u{301}x".as_bytes());
    check(join(&mark) == "ex", "dropped mark attaches");

    // invalid UTF-8 byte is a separator, resyncs
    let inv = tok_tokenize(b"ab\xffcd");
    check(join(&inv) == "ab|cd", "invalid byte separator");

    // classification pins
    check(tok_is_token_cp(0x61) && !tok_is_token_cp(0x5f), "ascii token cp");
    check(tok_is_token_cp(0x4e00) && tok_is_cjk(0x4e00), "han token+cjk");
    check(!tok_is_token_cp(0xe0001), "tags plane not token");
    check(tok_is_token_cp(0x30000), "cp>=0x30000 token");
    check(tok_is_dropped_mark(0x301) && !tok_is_dropped_mark(0x302 + 0x100), "dropped mark set");

    // permissive decode: truncated e4 b8 -> U+0138 token cp
    let (cp, len) = tok_utf8_decode(&[0xe4, 0xb8], 0);
    check(cp == 0x138 && len == 2, "truncated decode");
    let (cp2, len2) = tok_utf8_decode(&[0x80], 0);
    check(cp2 == u32::MAX && len2 == 1, "stray continuation separator");

    println!("test_s6_sealed: all ok");
}
EOF
"$RATTLE" build --crate-name s6_test --output "$TMP/s6-test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s6_test="$TMP/s6.rt,core,std"
"$TMP/s6-test"

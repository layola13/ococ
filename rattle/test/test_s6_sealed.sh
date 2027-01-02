#!/bin/bash
# S6 sealed+tokenizer synthetic test (copy batches 1-4).
# Builds sealed.rt + tokenizer.rt + a synthetic harness
# as one crate against the precompiled std (.rti roots
# only, same shape as ../build.sh; never std sources).
# Synthetic data only; no real key material anywhere:
# batch-3 crypto runs on fixed synthetic vectors and
# synthetic passphrases/machine ids only. Deflate is
# pinned byte-identical to libz compress2 level 1
# (in-Rattle sha256 pins + a python zlib differential
# over synthetic corpora below). The OCaml
# differential at the end cross-seals/unseals with
# the built duck binary when present (skipped, and
# said so, when absent).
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

fn check_zlib_libz(data: &[u8], want_len: usize, want_sha: &str, name: &str) {
    let got = sealed_zlib_compress(data);
    check(got.len() == want_len && hex(&sealed_sha256(&got)) == want_sha, name);
    check(sealed_zlib_uncompress(&got, data.len()) == Some(data.to_vec()), name);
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

fn hex(data: &[u8]) -> String {
    let digits = b"0123456789abcdef";
    let mut s = String::new();
    let mut i: usize = 0;
    while i < data.len() {
        s.push(digits[(data[i] >> 4) as usize] as char);
        s.push(digits[(data[i] & 15) as usize] as char);
        i += 1;
    }
    s
}

fn unhex(s: &str) -> Vec<u8> {
    let b = s.as_bytes();
    let mut out: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    while i + 1 < b.len() {
        let hi = (b[i] as char).to_digit(16).unwrap() as u8;
        let lo = (b[i + 1] as char).to_digit(16).unwrap() as u8;
        out.push((hi << 4) | lo);
        i += 2;
    }
    out
}

pub fn main() {
    // Differential modes: seal/unseal files with the
    // env config, mirroring duck_cli seal/unseal.
    let args: Vec<String> = std::env::args().collect();
    if args.len() > 3 && args[1] == "zlib-comp" {
        let data = std::fs::read(&args[2]).expect("read");
        std::fs::write(&args[3], &sealed_zlib_compress(&data)).expect("write");
        return;
    }
    if args.len() > 3 && (args[1] == "seal" || args[1] == "unseal") {
        let cfg = sealed_config_of_env().expect("config");
        if args[1] == "seal" {
            let mode = if cfg.has_mode {
                sealed_mode_of_byte(sealed_mode_byte(&cfg.mode))
            } else {
                SealedMode::Machine
            };
            match sealed_seal_file(
                &mode,
                cfg.passphrase.as_deref(),
                Some(&cfg.machine_id),
                sealed_default_iters(),
                &args[2],
                &args[3],
            ) {
                Ok(()) => println!("sealed {}", args[2]),
                Err(e) => {
                    eprintln!("{}: {}", e.kind, e.message);
                    std::process::exit(1);
                }
            }
        } else {
            match sealed_unseal_file(
                cfg.passphrase.as_deref(),
                Some(&cfg.machine_id),
                &args[2],
                &args[3],
            ) {
                Ok(()) => println!("unsealed {}", args[2]),
                Err(e) => {
                    eprintln!("{}: {}", e.kind, e.message);
                    std::process::exit(1);
                }
            }
        }
        return;
    }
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


    // ===== batch 2: tokenizer body =====
    // fold tables rd0/rd1/rd2
    check(tok_fold_cp(0, 0xc0) == 0xe0, "fold rd0 A-grave");
    check(tok_fold_cp(1, 0xc0) == 0x61, "fold rd1 A-grave to a");
    check(tok_fold_cp(2, 0xc9) == 0x65, "fold rd2 E-acute to e");
    check(tok_fold_cp(0, 0x391) == 0x3b1, "fold greek alpha");
    check(tok_fold_cp(0, 0x3c2) == 0x3c3, "fold final sigma");
    check(tok_fold_cp(1, 0x212a) == 0x6b, "fold kelvin to k");
    check(tok_fold_cp(1, 0x1d5) == 0x1d6, "fold rd1 1d5");
    check(tok_fold_cp(2, 0x1d5) == 0x75, "fold rd2 1d5 to u");
    check(tok_fold_cp(7, 0x1d5) == 0x75, "fold rd fallthrough rd2");
    check(tok_fold_cp(1, 0xdf) == 0xdf, "fold sharp-s unchanged");
    // non-ASCII fold in tokenize: Cafe-acute rd1 -> cafe
    check(join(&tok_tokenize("CAFÉ".as_bytes())) == "cafe", "tokenize rd1 fold");

    // categories table + options
    check(tok_category_of_cp(0x41) == Some("Lu"), "cat A Lu");
    check(tok_category_of_cp(0x61) == Some("Ll"), "cat a Ll");
    check(tok_category_of_cp(0x35) == Some("Nd"), "cat 5 Nd");
    check(tok_category_of_cp(0x4e00) == Some("Lo"), "cat han Lo");
    check(tok_category_of_cp(0x301) == Some("Mn"), "cat mark Mn");
    check(tok_category_of_cp(0xe000) == Some("Co"), "cat pua start Co");
    check(tok_category_of_cp(0xe001).is_none(), "cat pua interior unlisted");
    check(tok_categories_entry_ok("L*"), "entry L* ok");
    check(tok_categories_entry_ok("LC"), "entry LC ok");
    check(!tok_categories_entry_ok("Lx"), "entry Lx bad");
    check(tok_categories_entry_ok("XX"), "entry XX accepted");
    check(tok_categories_entry_ok("l*"), "entry l* accepted");
    check(!tok_categories_entry_ok("L"), "entry len1 bad");
    check(!tok_categories_entry_ok("L**"), "entry len3 bad");
    check(!tok_override_chars_ok(b"a'b"), "override quote bad");
    check(!tok_override_chars_ok(b"a\0b"), "override nul bad");
    check(tok_override_chars_ok("-_".as_bytes()), "override dash ok");
    check(tok_override_cps(b"a\xffb") == vec![0x61, 0x62], "override cps skip invalid");

    let mut opts_l = tok_default_u61_options();
    opts_l.categories = Some(vec!["L*".to_string()]);
    check(tok_unicode61_is_token(&opts_l, 0x41), "cat L* letter token");
    check(!tok_unicode61_is_token(&opts_l, 0x35), "cat L* digit sep");
    check(!tok_unicode61_is_token(&opts_l, 0), "nul always sep");
    let mut opts_empty = tok_default_u61_options();
    opts_empty.categories = Some(Vec::new());
    check(!tok_unicode61_is_token(&opts_empty, 0xe001), "cat empty unlisted sep");
    check(!tok_unicode61_is_token(&opts_empty, 0x41), "cat empty listed sep");
    let mut opts_xx = tok_default_u61_options();
    opts_xx.categories = Some(vec!["XX".to_string()]);
    check(tok_unicode61_is_token(&opts_xx, 0xe001), "cat XX unlisted token");
    check(!tok_unicode61_is_token(&opts_xx, 0x41), "cat XX listed sep");
    let mut opts_tok = tok_default_u61_options();
    opts_tok.overrides = vec![(true, "-".to_string())];
    check(tok_unicode61_is_token(&opts_tok, 0x2d), "tokenchars dash");
    opts_tok.overrides.push((false, "-".to_string()));
    check(!tok_unicode61_is_token(&opts_tok, 0x2d), "later separators wins");

    // spans: positions, marks, empty term, overrides
    let sp = tok_tokenize_spans("Hello, 世界x".as_bytes());
    check(sp.len() == 5, "span count mixed");
    check(sp[0].0 == b"hello".to_vec() && sp[0].1 == 0 && sp[0].2 == 5, "span hello");
    check(sp[1].1 == 7 && sp[1].2 == 10, "span cjk uni pos");
    check(sp[2].1 == 7 && sp[2].2 == 13, "span cjk bi pos");
    check(sp[4].0 == b"x".to_vec() && sp[4].1 == 13 && sp[4].2 == 14, "span x pos");
    let mut opts_rd0 = tok_default_u61_options();
    opts_rd0.remove_diacritics = 0;
    let sp0 = tok_tokenize_spans_u61(&opts_rd0, "e\u{301}x".as_bytes());
    check(sp0.len() == 1 && sp0[0].0 == "e\u{301}x".as_bytes().to_vec() && sp0[0].2 == 4, "rd0 mark kept span");
    let sp1 = tok_tokenize_spans("e\u{301}x".as_bytes());
    check(sp1.len() == 1 && sp1[0].0 == b"ex".to_vec() && sp1[0].2 == 4, "rd1 mark dropped span");
    let mut opts_mn = tok_default_u61_options();
    opts_mn.categories = Some(vec!["Mn".to_string()]);
    let spm = tok_tokenize_spans_u61(&opts_mn, "\u{301} a".as_bytes());
    check(spm.len() == 1 && spm[0].0.is_empty() && spm[0].1 == 0 && spm[0].2 == 2, "standalone mark empty term");
    let spm0 = tok_tokenize_spans("\u{301}a".as_bytes());
    check(spm0.len() == 1 && spm0[0].0 == b"a".to_vec(), "standalone mark default sep");
    let mut opts_dash = tok_default_u61_options();
    opts_dash.overrides = vec![(true, "-".to_string())];
    let spd = tok_tokenize_spans_u61(&opts_dash, b"a-b c");
    check(spd.len() == 2 && spd[0].0 == b"a-b".to_vec(), "tokenchars dash token");
    let mut opts_sepa = tok_default_u61_options();
    opts_sepa.overrides = vec![(false, "a".to_string())];
    let sps = tok_tokenize_spans_u61(&opts_sepa, b"banana");
    check(sps.len() == 3 && sps[0].0 == b"b".to_vec() && sps[2].0 == b"n".to_vec(), "separators a tokens");
    // CJK chunk with rd0 mark attached
    let spc = tok_tokenize_spans_u61(&opts_rd0, "数\u{301}据".as_bytes());
    check(spc.len() == 3 && spc[0].0 == "数\u{301}".as_bytes().to_vec() && spc[0].2 == 5, "cjk rd0 mark chunk");
    check(spc[1].2 == 8, "cjk rd0 bigram span");

    // ascii + trigram spans
    let spa = tok_tokenize_spans_ascii(&[b'A', b'b', 0x80, b'z', b' ', b'c', b'd']);
    check(spa.len() == 2 && spa[0].0 == vec![b'a', b'b', 0x80, b'z'] && spa[0].2 == 4, "ascii high byte token");
    let spt = tok_tokenize_spans_trigram(false, 0, b"Abcd");
    check(spt.len() == 2 && spt[0].0 == b"abc".to_vec() && spt[1].0 == b"bcd".to_vec() && spt[1].1 == 1 && spt[1].2 == 4, "trigram windows");
    check(tok_tokenize_spans_trigram(false, 0, b"ab").is_empty(), "trigram short none");
    let (tcp, tlen) = tok_trigram_decode(&[0x80], 0);
    check(tcp == 0x80 && tlen == 1, "trigram stray cont own char");
    let (tcp2, _) = tok_trigram_decode(&[0xed, 0xa0, 0x80], 0);
    check(tcp2 == 0xfffd, "trigram surrogate fffd");
    let spt2 = tok_tokenize_spans_trigram(false, 1, "ab\u{301}cd".as_bytes());
    check(spt2.len() == 2 && spt2[0].2 == 5, "trigram dropped mark extends span");

    // porter stemmer (classic examples)
    check(tok_porter_stem(b"caresses") == b"caress".to_vec(), "porter caresses");
    check(tok_porter_stem(b"ponies") == b"poni".to_vec(), "porter ponies");
    check(tok_porter_stem(b"ties") == b"ti".to_vec(), "porter ties");
    check(tok_porter_stem(b"cats") == b"cat".to_vec(), "porter cats");
    check(tok_porter_stem(b"feed") == b"feed".to_vec(), "porter feed");
    check(tok_porter_stem(b"agreed") == b"agre".to_vec(), "porter agreed");
    check(tok_porter_stem(b"plastered") == b"plaster".to_vec(), "porter plastered");
    check(tok_porter_stem(b"motoring") == b"motor".to_vec(), "porter motoring");
    check(tok_porter_stem(b"conflated") == b"conflat".to_vec(), "porter conflated");
    check(tok_porter_stem(b"troubled") == b"troubl".to_vec(), "porter troubled");
    check(tok_porter_stem(b"relational") == b"relat".to_vec(), "porter relational");
    check(tok_porter_stem(b"conditional") == b"condit".to_vec(), "porter conditional");
    check(tok_porter_stem(b"rational") == b"ration".to_vec(), "porter rational");
    check(tok_porter_stem(b"vietnamization") == b"vietnam".to_vec(), "porter vietnamization");
    check(tok_porter_stem(b"operator") == b"oper".to_vec(), "porter operator");
    check(tok_porter_stem(b"decisiveness") == b"decis".to_vec(), "porter decisiveness");
    check(tok_porter_stem(b"hopefulness") == b"hope".to_vec(), "porter hopefulness");
    check(tok_porter_stem(b"formaliti") == b"formal".to_vec(), "porter formaliti");
    check(tok_porter_stem(b"triplicate") == b"triplic".to_vec(), "porter triplicate");
    check(tok_porter_stem(b"electriciti") == b"electr".to_vec(), "porter electriciti");
    check(tok_porter_stem(b"hopeful") == b"hope".to_vec(), "porter hopeful");
    check(tok_porter_stem(b"goodness") == b"good".to_vec(), "porter goodness");
    check(tok_porter_stem(b"revival") == b"reviv".to_vec(), "porter revival");
    check(tok_porter_stem(b"allowance") == b"allow".to_vec(), "porter allowance");
    check(tok_porter_stem(b"gyroscopic") == b"gyroscop".to_vec(), "porter gyroscopic");
    check(tok_porter_stem(b"adjustable") == b"adjust".to_vec(), "porter adjustable");
    check(tok_porter_stem(b"dependent") == b"depend".to_vec(), "porter dependent");
    check(tok_porter_stem(b"adoption") == b"adopt".to_vec(), "porter adoption");
    check(tok_porter_stem(b"communism") == b"commun".to_vec(), "porter communism");
    check(tok_porter_stem(b"effective") == b"effect".to_vec(), "porter effective");
    check(tok_porter_stem(b"probate") == b"probat".to_vec(), "porter probate");
    check(tok_porter_stem(b"rate") == b"rate".to_vec(), "porter rate");
    check(tok_porter_stem(b"cease") == b"ceas".to_vec(), "porter cease");
    check(tok_porter_stem(b"controll") == b"control".to_vec(), "porter controll");
    check(tok_porter_stem(b"roll") == b"roll".to_vec(), "porter roll");
    check(tok_porter_stem(b"ab") == b"ab".to_vec(), "porter len2 unchanged");
    check(tok_stem_token(true, "数据库".as_bytes()) == "数据库".as_bytes().to_vec(), "stem cjk passthrough");
    check(tok_stem_token(false, b"cats") == b"cats".to_vec(), "stem non-porter unchanged");

    // grouping hash + lenq4 boundaries
    check(tok_token_hash_of_span(b"xxAbcyy", 2, 3) == tok_token_hash_of_bytes(b"abc"), "hash span fold equal");
    check(tok_token_hash_of_bytes(b"abc") != tok_token_hash_of_bytes(b"abd"), "hash differs");
    check(tok_doc_len_units_bytes(&Vec::new(), true) == 0, "lenq4 empty doc");
    check(tok_doc_len_units_bytes(&vec![Vec::new()], true) == 4, "lenq4 empty term word");
    let long_cjk = tok_tokenize("数据库数据库数据库数".as_bytes());
    check(tok_doc_len_units(&long_cjk, true) == 4, "lenq4 long cjk run one segment");
    let sep_cjk = tok_tokenize("数 据".as_bytes());
    check(sep_cjk.len() == 2 && tok_doc_len_units(&sep_cjk, true) == 4, "lenq4 separator cjk merges");
    check(tok_doc_len_units_bytes(&vec!["数据".as_bytes().to_vec()], true) == 0, "lenq4 bigram alone uncounted");
    check(tok_doc_len_units_bytes(&vec!["数".as_bytes().to_vec(), b"word".to_vec()], true) == 8, "lenq4 uni plus word");

    // ===== batch 2: sealed frame body =====
    // synthetic plaintext duck file: magic + segment
    // unit (len 3, 'Txy', trailer 8) + plain unit
    // (len 2, 'ab', trailer 8) + torn tail 'zz'
    let mut plain: Vec<u8> = Vec::new();
    plain.extend_from_slice(b"DUCKDB7\n");
    plain.extend_from_slice(&[0, 0, 0, 3]);
    plain.extend_from_slice(b"Txy");
    plain.extend_from_slice(&[0; 8]);
    plain.extend_from_slice(&[0, 0, 0, 2]);
    plain.extend_from_slice(b"ab");
    plain.extend_from_slice(&[0; 8]);
    plain.extend_from_slice(b"zz");
    let split = sealed_split_frames(&plain).expect("split plain");
    check(split.units.len() == 2, "split units 2");
    check(sealed_is_segment_unit(&split.units[0]), "split segment unit");
    check(!sealed_is_segment_unit(&split.units[1]), "split plain unit");
    check(split.tail == Some(b"zz".to_vec()), "split torn tail");
    check(sealed_split_frames(b"not a duck file").is_none(), "split rejects non-duck");
    check(sealed_split_frames(b"DUCKDB").is_none(), "split rejects short");
    let mut plain3: Vec<u8> = Vec::new();
    plain3.extend_from_slice(b"DUCKDB3\n");
    plain3.extend_from_slice(&[0, 0, 0, 1]);
    plain3.extend_from_slice(b"q");
    plain3.extend_from_slice(&[0; 16]);
    let split3 = sealed_split_frames(&plain3).expect("split duckdb3");
    check(split3.units.len() == 1 && split3.units[0].len() == 21 && split3.tail.is_none(), "split duckdb3 trailer16");

    // chunk plans
    check(sealed_chunk_plan_bytes(&vec![b'x'; 65536]).len() == 1, "chunk exact 64k");
    let plan = sealed_chunk_plan_bytes(&vec![b'T'; 65537]);
    check(plan.len() == 2 && plan[0].1 == 65536 && plan[1].1 == 1, "chunk 64k+1");
    check(plan[0].2 && plan[1].2, "chunk bytes segment all chunks");
    check(sealed_chunk_plan_bytes(&[]).len() == 1, "chunk bytes empty one record");
    check(sealed_chunk_plan_stream_feed(0, true).is_empty(), "chunk stream feed empty none");
    let feed = sealed_chunk_plan_stream_feed(65537, true);
    check(feed[0].2 && !feed[1].2, "chunk stream feed segment first only");
    let sunit = sealed_chunk_plan_stream_unit(65537, true);
    check(sunit[0].2 && sunit[1].2, "chunk stream unit segment all");

    // compression decision boundaries
    check(sealed_base_compression_applies(true, 100, Some(99)), "base compress shrink");
    check(!sealed_base_compression_applies(true, 100, Some(100)), "base compress equal no");
    check(!sealed_base_compression_applies(false, 100, Some(1)), "base compress nonsegment no");
    check(!sealed_journal_compression_applies(4096, 4124, Some(1)), "journal compress delta4096 no");
    check(sealed_journal_compression_applies(4097, 4125, Some(4124)), "journal compress delta4097 yes");

    // record emit/parse shapes (filler nonce/tag/body)
    let rec = sealed_build_base_record(false, true, true, 5, b"hello", &nonce, &tag).expect("build enc record");
    check(rec.len() == 9 + 28 + 5 && rec[0] == 6, "enc record len flags");
    let parsed = sealed_parse_base_record(&rec, 0, true, false).expect("parse enc record");
    check(parsed.nonce == nonce && parsed.tag == tag && parsed.stored == b"hello".to_vec(), "enc record fields");
    check(parsed.segment && parsed.encrypted && !parsed.compressed, "enc record flag bits");
    check(sealed_parse_base_record(&rec, 0, false, false).is_none(), "record encrypted mismatch refuse");
    check(sealed_build_base_record(false, true, false, 1, b"x", &[], &tag).is_none(), "build record nonce shape");
    let jpayload = sealed_journal_payload(b"XYZ", 1, plain.len() as u64, &[0x5a; 16]).expect("journal payload");
    check(jpayload.len() == 31, "journal payload len");
    check(sealed_journal_delta(&jpayload, 1, plain.len() as i64, &[0x5a; 16]) == Some(b"XYZ".to_vec()), "journal delta check");
    check(sealed_journal_delta(&jpayload, 2, plain.len() as i64, &[0x5a; 16]).is_none(), "journal delta seq refuse");
    let jframe = sealed_build_journal_frame(false, false, 31, &jpayload, 1, plain.len() as u64, &[], &[]).expect("journal frame");
    check(jframe[0] == 8 && jframe.len() == 21 + 31, "journal frame shape");
    match sealed_parse_journal_frame(&jframe, 0, false, 1, plain.len() as i64, false) {
        SealedJournalParse::Frame(r) => check(r.seq == 1 && r.journal, "journal parse frame"),
        _ => check(false, "journal parse frame"),
    }
    match sealed_parse_journal_frame(&jframe[..10], 0, false, 1, plain.len() as i64, false) {
        SealedJournalParse::Torn(t) => check(t == 10, "journal torn header"),
        _ => check(false, "journal torn header"),
    }
    match sealed_parse_journal_frame(&jframe[..40], 0, false, 1, plain.len() as i64, false) {
        SealedJournalParse::Torn(t) => check(t == 40, "journal torn payload"),
        _ => check(false, "journal torn payload"),
    }
    match sealed_parse_journal_frame(&jframe, 0, false, 2, plain.len() as i64, false) {
        SealedJournalParse::Bad => check(true, "journal bad seq refuse"),
        _ => check(false, "journal bad seq refuse"),
    }
    let mut jseg = jframe.clone();
    jseg[0] = 8 | 4;
    match sealed_parse_journal_frame(&jseg, 0, false, 1, plain.len() as i64, false) {
        SealedJournalParse::Bad => check(true, "journal segment bit refuse"),
        _ => check(false, "journal segment bit refuse"),
    }
    // stream-only orig cap vs bytes path
    let big_payload = sealed_journal_payload(b"XYZ", 1, 0, &[0x5a; 16]).expect("big payload");
    let big_frame = sealed_build_journal_frame(false, false, 9000000, &big_payload, 1, 0, &[], &[]).expect("big frame");
    match sealed_parse_journal_frame(&big_frame, 0, false, 1, 0, true) {
        SealedJournalParse::Bad => check(true, "journal stream cap refuse"),
        _ => check(false, "journal stream cap refuse"),
    }
    match sealed_parse_journal_frame(&big_frame, 0, false, 1, 0, false) {
        SealedJournalParse::Frame(_) => check(true, "journal bytes path no cap frame"),
        _ => check(false, "journal bytes path no cap frame"),
    }
    check(sealed_get_u64(&[0xff; 8], 0) == -1, "get_u64 hi bound");
    check(sealed_get_u64(&[0, 0, 0, 0, 0, 0, 1, 0], 0) == 256, "get_u64 value");

    // terminator build/check
    let term = sealed_build_terminator(plain.len() as u64, &[0x5a; 16]).expect("terminator");
    check(term.len() == 35, "terminator len35");
    check(sealed_check_terminator(&term, plain.len() as i64, &[0x5a; 16]), "terminator check ok");
    check(!sealed_check_terminator(&term, plain.len() as i64, &[0x5b; 16]), "terminator digest refuse");
    check(!sealed_check_terminator(&term, 1, &[0x5a; 16]), "terminator len refuse");

    // none envelope roundtrip + info + scan
    let env = sealed_build_none_envelope(&plain, &salt, &[0x5a; 16]).expect("none envelope");
    check(sealed_is_sealed_bytes(&env), "none envelope magic");
    let info = sealed_info_bytes(&env).expect("info none envelope");
    check(info.has_mode && info.frames == 4 && info.compressed == 0, "info frames magic+2units+tail");
    check(info.journal_frames == 0 && info.torn_bytes == 0 && info.bytes == env.len(), "info no journal");
    let scan = sealed_scan_frames(&env, false).expect("scan none envelope");
    check(scan.base_records.len() == 4 && scan.terminator_record.is_some(), "scan base+terminator");
    check(scan.plain_len == plain.len() as i64 && scan.base_plain_len == plain.len() as i64, "scan plain len");
    let recon = sealed_reconstruct_none(&scan, Some(&[0x5a; 16]), &Vec::new()).expect("reconstruct none");
    check(recon == plain, "none roundtrip byte identical");
    check(sealed_reconstruct_none(&scan, Some(&[0x5b; 16]), &Vec::new()).is_none(), "reconstruct bad digest refuse");
    check(sealed_build_none_envelope(&env, &salt, &[0x5a; 16]).is_none(), "seal already sealed refuse");
    // append journal frame, then torn tail
    let mut env_j = env.clone();
    env_j.extend_from_slice(&jframe);
    let info_j = sealed_info_bytes(&env_j).expect("info journal");
    check(info_j.journal_frames == 1 && info_j.journal_bytes == jframe.len() && info_j.frames == 4, "info journal counts");
    let scan_j = sealed_scan_frames(&env_j, false).expect("scan journal");
    check(scan_j.plain_len == plain.len() as i64 + 3, "scan journal plain len");
    let recon_j = sealed_reconstruct_none(&scan_j, Some(&[0x5a; 16]), &vec![vec![0x5a; 16]]).expect("reconstruct journal");
    let mut plain_j = plain.clone();
    plain_j.extend_from_slice(b"XYZ");
    check(recon_j == plain_j, "journal roundtrip");
    let mut env_torn = env_j.clone();
    env_torn.extend_from_slice(&jframe[..10]);
    let info_t = sealed_info_bytes(&env_torn).expect("info torn");
    check(info_t.torn_bytes == 10 && info_t.journal_frames == 1, "info torn tail");
    let scan_t = sealed_scan_frames(&env_torn, false).expect("scan torn");
    check(scan_t.torn_bytes == 10, "scan torn tail");
    // bad seq journal refuses info+scan
    let bad_j = sealed_build_journal_frame(false, false, 31, &jpayload, 7, plain.len() as u64, &[], &[]).expect("bad journal");
    let mut env_bad = env.clone();
    env_bad.extend_from_slice(&bad_j);
    check(sealed_info_bytes(&env_bad).is_none(), "info bad seq refuse");
    check(sealed_scan_frames(&env_bad, false).is_none(), "scan bad seq refuse");
    // base record after journal refuses
    let mut env_baj = env_j.clone();
    env_baj.extend_from_slice(&sealed_build_base_record(false, false, false, 1, b"q", &[], &[]).expect("base rec"));
    check(sealed_scan_frames(&env_baj, false).is_none(), "scan base after journal refuse");
    // plaintext info passthrough
    let info_p = sealed_info_bytes(&plain).expect("info plain");
    check(!info_p.has_mode && info_p.bytes == plain.len(), "info plaintext");

    // encrypted-shape envelope scan (filler bodies)
    let mut env_e = sealed_build_header(&SealedMode::Machine, 120000, &salt, &nonce, &tag, &ct, false).expect("enc header");
    env_e.extend_from_slice(&rec);
    let scan_e = sealed_scan_frames(&env_e, false).expect("scan enc shape");
    check(scan_e.base_records.len() == 1 && scan_e.plain_len == 5, "scan enc plain accounting");
    check(scan_e.base_records[0].nonce == nonce, "scan enc nonce kept");

    // derive / verify plans
    let plan = sealed_derive_plan(&SealedMode::MachineUserKey, Some("synth-pass"), Some("synth-machine"), &salt, 120000).expect("derive plan");
    check(plan.key_len == 32 && plan.iters == 120000 && plan.salt == salt, "derive plan shape");
    check(plan.material == b"duck-machine+user-key\0synth-machine\0synth-pass".to_vec(), "derive plan material");
    match sealed_verify_plan(&none_hdr, None, None) {
        SealedVerifyPlan::NoKey => check(true, "verify none no key"),
        _ => check(false, "verify none no key"),
    }
    match sealed_verify_plan(&hdr, None, Some("synth-machine")) {
        SealedVerifyPlan::Refuse => check(true, "verify missing factor refuse"),
        _ => check(false, "verify missing factor refuse"),
    }
    match sealed_verify_plan(&hdr, Some("synth-pass"), Some("synth-machine")) {
        SealedVerifyPlan::NeedsKey { nonce: n, .. } => check(n == nonce, "verify needs key shape"),
        _ => check(false, "verify needs key shape"),
    }
    check(sealed_missing_factor_message(&SealedMode::UserKey).is_some(), "missing factor message");
    check(sealed_missing_factor_message(&SealedMode::NoneMode).is_none(), "missing factor none mode");

    // config / machine-code resolution shapes
    let cfg = sealed_resolve_config(Some("machine"), Some("/tmp/k"), Some("synth-pass\r\n"), Some("env-pass"), "synth-machine").expect("config keyfile");
    check(cfg.has_mode && cfg.passphrase == Some("synth-pass".to_string()), "config keyfile precedence crlf");
    let cfg2 = sealed_resolve_config(None, None, None, Some("env-pass"), "m").expect("config env");
    check(!cfg2.has_mode && cfg2.passphrase == Some("env-pass".to_string()), "config env fallback");
    check(sealed_resolve_config(Some("bogus"), None, None, None, "m").is_err(), "config bad mode");
    check(sealed_resolve_config(None, Some("/tmp/k"), Some("\n"), None, "m").is_err(), "config empty keyfile");
    check(sealed_resolve_config(None, Some("/tmp/k"), None, None, "m").is_err(), "config unreadable keyfile");
    check(sealed_machine_code(Some("env-id"), Some("etc-id\n"), None, "host") == "env-id", "machine env wins");
    check(sealed_machine_code(Some(""), Some(" etc-id \n"), Some("dbus"), "host") == "etc-id", "machine etc trimmed");
    check(sealed_machine_code(None, Some(" \n"), None, "host") == "host", "machine hostname fallback");

    // commit decision matrix
    match sealed_commit_decision(true, true, 110, 100, 0, 0, 1024, 8388608, false, false) {
        SealedCommitDecision::AppendJournal(d) => check(d == 10, "commit append delta"),
        _ => check(false, "commit append delta"),
    }
    match sealed_commit_decision(true, true, 100, 100, 0, 0, 1024, 8388608, false, false) {
        SealedCommitDecision::Noop => check(true, "commit noop"),
        _ => check(false, "commit noop"),
    }
    match sealed_commit_decision(true, true, 110, 100, 1024, 0, 1024, 8388608, false, false) {
        SealedCommitDecision::Reseal => check(true, "commit frame threshold reseal"),
        _ => check(false, "commit frame threshold reseal"),
    }
    match sealed_commit_decision(true, false, 110, 100, 0, 0, 1024, 8388608, false, false) {
        SealedCommitDecision::Reseal => check(true, "commit inode change reseal"),
        _ => check(false, "commit inode change reseal"),
    }
    match sealed_commit_decision(true, true, 110, 100, 0, 0, 1024, 8388608, true, true) {
        SealedCommitDecision::VanishedMount => check(true, "commit vanished mount"),
        _ => check(false, "commit vanished mount"),
    }
    match sealed_commit_decision(true, true, 110, 100, 0, 0, 1024, 8388608, true, false) {
        SealedCommitDecision::Reseal => check(true, "commit missing main reseal"),
        _ => check(false, "commit missing main reseal"),
    }
    check(sealed_clamp_journal_limits(0, 0) == (1, 1), "journal limits clamp");


    // ===== batch 3: pure-Rattle crypto execution =====
    // MD5 RFC 1321 vectors + incremental equivalence
    check(hex(&sealed_md5(b"")) == "d41d8cd98f00b204e9800998ecf8427e", "md5 empty");
    check(hex(&sealed_md5(b"abc")) == "900150983cd24fb0d6963f7d28e17f72", "md5 abc");
    check(hex(&sealed_md5(b"message digest")) == "f96b697d7cb7938d525a2f31aaf161d0", "md5 message digest");
    check(hex(&sealed_md5(b"abcdefghijklmnopqrstuvwxyz")) == "c3fcd3d76192e4007dfb496cca67e13b", "md5 alphabet");
    let mut md5ctx = sealed_md5_init();
    sealed_md5_update(&mut md5ctx, b"ab");
    sealed_md5_update(&mut md5ctx, b"c");
    check(hex(&sealed_md5_final(&mut md5ctx)) == "900150983cd24fb0d6963f7d28e17f72", "md5 incremental");
    let long_md5 = vec![b'x'; 100000];
    let mut md5ctx2 = sealed_md5_init();
    sealed_md5_update(&mut md5ctx2, &long_md5[..65536]);
    sealed_md5_update(&mut md5ctx2, &long_md5[65536..]);
    check(sealed_md5_final(&mut md5ctx2) == sealed_md5(&long_md5), "md5 incremental long");

    // SHA-256 FIPS 180-4 vectors
    check(hex(&sealed_sha256(b"abc")) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256 abc");
    check(hex(&sealed_sha256(b"")) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256 empty");
    check(hex(&sealed_sha256(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "sha256 56-byte");

    // HMAC RFC 4231 case 1 + PBKDF2-HMAC-SHA256 vectors
    check(hex(&sealed_hmac_sha256(&vec![0x0b; 20], b"Hi There")) == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7", "hmac rfc4231-1");
    check(hex(&sealed_pbkdf2(b"password", b"salt", 1).expect("pbkdf2 1")) == "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b", "pbkdf2 iter1");
    check(hex(&sealed_pbkdf2(b"password", b"salt", 4096).expect("pbkdf2 4096")) == "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a", "pbkdf2 iter4096");
    check(sealed_pbkdf2(b"password", b"salt", 0).is_none(), "pbkdf2 iter0 none");

    // AES-256-GCM NIST vector: zero key/nonce/plain
    let (gct, gtag) = sealed_aes_gcm_encrypt(&vec![0; 32], &vec![0; 12], &vec![0; 16]).expect("gcm enc");
    check(hex(&gct) == "cea7403d4d606b6e074ec5d3baf39d18", "aes256gcm ct vector");
    check(hex(&gtag) == "d0d1c8a799996bf0265b98b5d48ab919", "aes256gcm tag vector");
    check(sealed_aes_gcm_decrypt(&vec![0; 32], &vec![0; 12], &gct, &gtag) == Some(vec![0; 16]), "aes256gcm decrypt");
    let mut badtag = gtag.clone();
    badtag[0] ^= 1;
    check(sealed_aes_gcm_decrypt(&vec![0; 32], &vec![0; 12], &gct, &badtag).is_none(), "aes256gcm bad tag refuse");
    check(sealed_aes_gcm_encrypt(&vec![0; 31], &vec![0; 12], b"x").is_none(), "aes256gcm short key none");
    // empty plaintext (verifier-shaped lengths too)
    let (ect, etag) = sealed_aes_gcm_encrypt(&vec![7; 32], &vec![9; 12], b"").expect("gcm empty");
    check(ect.is_empty() && sealed_aes_gcm_decrypt(&vec![7; 32], &vec![9; 12], &ect, &etag) == Some(Vec::new()), "aes256gcm empty roundtrip");

    // zlib: inflate libz bytes (python zlib level 1,
    // dynamic Huffman), deflate roundtrip + shrink
    let mut seg_plain: Vec<u8> = Vec::new();
    seg_plain.push(b'T');
    let mut rep_i: usize = 0;
    while rep_i < 2000 {
        seg_plain.extend_from_slice(b"abcd");
        rep_i += 1;
    }
    let libz_bytes = unhex("7801edd24111000008c330931880e15f0342c8a3067aa99eac3c6080010618608001061860800106186080010618608001061860800106186080010618f86ee000f43b0729");
    check(sealed_zlib_uncompress(&libz_bytes, seg_plain.len()) == Some(seg_plain.clone()), "zlib inflate libz dynamic");
    check(sealed_zlib_uncompress(&libz_bytes, seg_plain.len() - 1).is_none(), "zlib inflate wrong orig refuse");
    let mut bad_adler = libz_bytes.clone();
    let last = bad_adler.len() - 1;
    bad_adler[last] ^= 1;
    check(sealed_zlib_uncompress(&bad_adler, seg_plain.len()).is_none(), "zlib bad adler refuse");
    let own_z = sealed_zlib_compress(&seg_plain);
    check(own_z.len() < seg_plain.len() / 10, "zlib deflate shrinks repetitive");
    check(sealed_zlib_uncompress(&own_z, seg_plain.len()) == Some(seg_plain.clone()), "zlib deflate roundtrip");
    check(sealed_zlib_uncompress(&sealed_zlib_compress(b""), 0) == Some(Vec::new()), "zlib empty roundtrip");
    check(sealed_zlib_uncompress(&sealed_zlib_compress(b"a"), 1) == Some(b"a".to_vec()), "zlib one byte roundtrip");
    let mut randish: Vec<u8> = Vec::new();
    let mut ri: usize = 0;
    while ri < 70000 {
        randish.push(((ri * 1103515245 + 12345) >> 16) as u8);
        ri += 1;
    }
    check(sealed_zlib_uncompress(&sealed_zlib_compress(&randish), randish.len()) == Some(randish.clone()), "zlib 70k roundtrip");
    // stored-block inflate (hand-built zlib stream)
    let stored = unhex("7801010500faff68656c6c6f062c0215");
    check(sealed_zlib_uncompress(&stored, 5) == Some(b"hello".to_vec()), "zlib stored block inflate");

    // deflate byte identity vs libz compress2 level 1
    // (python zlib, libz 1.3): exact bytes for small
    // shapes, length+sha256 pins for larger synthetic
    // corpora (random / low-entropy / skewed / text /
    // sparse / periodic / runs, up to 150000 bytes,
    // crossing the 64KiB window slide and the 16383-
    // tally block flush).
    check(sealed_zlib_compress(b"") == unhex("7801030000000001"), "zlib deflate libz empty bytes");
    check(sealed_zlib_compress(b"a") == unhex("78014b040000620062"), "zlib deflate libz one byte bytes");
    check(sealed_zlib_compress(&seg_plain) == libz_bytes, "zlib deflate libz seg bytes");
    let mut alpha8: Vec<u8> = Vec::new();
    let mut ai: usize = 0;
    while ai < 65536 {
        alpha8.push(97 + (((ai * 1103515245 + 12345) >> 16) % 8) as u8);
        ai += 1;
    }
    check_zlib_libz(&alpha8[..20000], 573, "c411d385532bb171411b5b307a31b96893b0a2eff91bdf79fe5cde90f31d60b2", "zlib deflate libz alpha8 20000");
    check_zlib_libz(&alpha8, 1521, "db5c672ddd29d7702cec6eb6379fe9355a32339da1582e940ec44d1d06338833", "zlib deflate libz alpha8 65536");
    let mut skew: Vec<u8> = Vec::new();
    let mut si: usize = 0;
    while si < 65536 {
        let v = ((si * 1103515245 + 12345) >> 16) % 256;
        skew.push((v * v / 256) as u8);
        si += 1;
    }
    check_zlib_libz(&skew[..32767], 3073, "4b599efe53243f5f7d7dd54c640b40779a8fafacc7cbd20ed1db7885510c1f4d", "zlib deflate libz skew 32767");
    check_zlib_libz(&skew, 4720, "a9885034b712da4d32aa68583aa0a03a107f9c55015161b4a5917c04efd395f2", "zlib deflate libz skew 65536");
    let words: [&[u8]; 8] = [b"the ", b"quick ", b"brown ", b"fox ", b"duck ", b"database ", b"session ", b"message "];
    let mut text: Vec<u8> = Vec::new();
    let mut wi: usize = 0;
    while text.len() < 50000 {
        text.extend_from_slice(words[wi % 8]);
        wi += 1;
    }
    text.truncate(50000);
    check_zlib_libz(&text, 392, "47958bbbfe33735f4e66f7e8b6acfe50a5e367cc9cf6f2589f12b6efd4008160", "zlib deflate libz text 50000");
    check_zlib_libz(&randish, 6227, "12c683ff06f673d3695a6c11c41408fe827d34ea221c0b1b2ee54488cab1df87", "zlib deflate libz randish 70000");
    let mut periodic: Vec<u8> = Vec::new();
    while periodic.len() < 150000 {
        periodic.extend_from_slice(&randish[..1000]);
    }
    periodic.truncate(150000);
    check_zlib_libz(&periodic, 2694, "8acd483e1470cee38498521457eb62d61749b365513490ce4fe8ef7b16b90014", "zlib deflate libz periodic 150000");
    let mut sparse: Vec<u8> = vec![0; 65536];
    let mut spi: usize = 0;
    while spi < 65536 {
        sparse[spi] = ((spi * 7) & 0xff) as u8;
        spi += 97;
    }
    check_zlib_libz(&sparse, 1731, "fded5e3f4671968b40081881fd770c86f9da5ad659fca269d20860819be0561f", "zlib deflate libz sparse 65536");
    let mut runs: Vec<u8> = Vec::new();
    let mut rui: usize = 0;
    while runs.len() < 40000 {
        let byte = ((rui * 1103515245 + 12345) >> 16) as u8;
        let mut rj: usize = 0;
        while rj < (rui * 37) % 300 + 1 {
            runs.push(byte);
            rj += 1;
        }
        rui += 1;
    }
    runs.truncate(40000);
    check_zlib_libz(&runs, 898, "8725dbffaa89156d4106d52186ed2154db413e98765b92f2631a34b5719dbcdc", "zlib deflate libz runs 40000");
    check_zlib_libz(&vec![0; 65536], 307, "1dbc168f9ab0df944051b8a1402dd3955add4fc997e7fc2f71a64b2c872a67f0", "zlib deflate libz zero 65536");
    let mut alpha2: Vec<u8> = Vec::new();
    let mut a2i: usize = 0;
    while a2i < 100000 {
        alpha2.push(97 + (((a2i * 1103515245 + 12345) >> 16) % 2) as u8);
        a2i += 1;
    }
    check_zlib_libz(&alpha2, 2116, "17690d7c7f3534bd8295bfe1d6146b3c93fded61a9d1a744798832bf91d08b53", "zlib deflate libz alpha2 100000");

    // CSPRNG shape (values never asserted)
    let r1 = sealed_random_bytes(16).expect("urandom 16");
    let r2 = sealed_random_bytes(16).expect("urandom 16 again");
    check(r1.len() == 16 && r2.len() == 16 && r1 != r2, "csprng urandom shape");

    // seal/unseal execution, all modes, synthetic
    // plain with a compressible segment unit
    let mut plain_big: Vec<u8> = Vec::new();
    plain_big.extend_from_slice(b"DUCKDB7\n");
    let unit_len = seg_plain.len() as u32;
    plain_big.extend_from_slice(&unit_len.to_be_bytes());
    plain_big.extend_from_slice(&seg_plain);
    plain_big.extend_from_slice(&[0; 8]);
    plain_big.extend_from_slice(&[0, 0, 0, 2]);
    plain_big.extend_from_slice(b"ab");
    plain_big.extend_from_slice(&[0; 8]);
    let fixed_nonces: Vec<Vec<u8>> = vec![vec![0x11; 12], vec![0x22; 12], vec![0x33; 12], vec![0x44; 12], vec![0x55; 12], vec![0x66; 12]];
    let sealed_uk = sealed_seal_bytes_with(
        &SealedMode::UserKey, Some("synth-pass"), None, 1000,
        &plain_big, &salt, &fixed_nonces,
    ).expect("seal user-key deterministic");
    check(sealed_uk.iters == 1000 && sealed_uk.key.is_some(), "seal user-key out shape");
    let info_uk = sealed_info_bytes(&sealed_uk.bytes).expect("info user-key");
    check(info_uk.compressed >= 1, "seal segment compressed");
    check(sealed_unseal_bytes(Some("synth-pass"), None, &sealed_uk.bytes).expect("unseal user-key") == plain_big, "seal/unseal user-key roundtrip");
    match sealed_unseal_bytes(Some("wrong-pass"), None, &sealed_uk.bytes) {
        Err(e) => check(e.kind == "corrupt" && e.message == sealed_key_error_message(), "wrong pass unified corrupt"),
        Ok(_) => check(false, "wrong pass unified corrupt"),
    }
    match sealed_unseal_bytes(None, None, &sealed_uk.bytes) {
        Err(e) => check(e.kind == "corrupt", "missing pass unified corrupt"),
        Ok(_) => check(false, "missing pass unified corrupt"),
    }
    let mut tampered = sealed_uk.bytes.clone();
    let tpos = tampered.len() - 40;
    tampered[tpos] ^= 1;
    check(sealed_unseal_bytes(Some("synth-pass"), None, &tampered).is_err(), "tampered envelope refuse");
    // machine + machine+user-key, random salt/nonces
    let sealed_m = sealed_seal_bytes(&SealedMode::Machine, None, Some("synth-machine"), 1000, &plain_big).expect("seal machine");
    check(sealed_unseal_bytes(None, Some("synth-machine"), &sealed_m).expect("unseal machine") == plain_big, "seal/unseal machine roundtrip");
    check(sealed_unseal_bytes(None, Some("other-machine"), &sealed_m).is_err(), "foreign machine refuse");
    let sealed_mu = sealed_seal_bytes(&SealedMode::MachineUserKey, Some("synth-pass"), Some("synth-machine"), 1000, &plain_big).expect("seal machine+user");
    check(sealed_unseal_bytes(Some("synth-pass"), Some("synth-machine"), &sealed_mu).expect("unseal machine+user") == plain_big, "seal/unseal machine+user roundtrip");
    check(sealed_unseal_bytes(Some("synth-pass"), None, &sealed_mu).is_err(), "machine+user missing machine refuse");
    // none mode execution now compresses segments too
    let sealed_none = sealed_seal_bytes(&SealedMode::NoneMode, None, None, 0, &plain_big).expect("seal none exec");
    check(sealed_unseal_bytes(None, None, &sealed_none).expect("unseal none exec") == plain_big, "seal/unseal none roundtrip");
    check(sealed_info_bytes(&sealed_none).expect("info none exec").compressed >= 1, "none segment compressed");
    // plaintext passthrough + already sealed + not duck
    check(sealed_unseal_bytes(None, None, &plain_big).expect("plain passthrough") == plain_big, "unseal plaintext passthrough");
    match sealed_seal_bytes(&SealedMode::NoneMode, None, None, 0, &sealed_none) {
        Err(e) => check(e.kind == "other" && e.message == sealed_already_sealed_message(), "seal already sealed other"),
        Ok(_) => check(false, "seal already sealed other"),
    }
    match sealed_seal_bytes(&SealedMode::UserKey, None, None, 1000, &plain_big) {
        Err(e) => check(e.kind == "other", "seal missing factor other"),
        Ok(_) => check(false, "seal missing factor other"),
    }
    // journal append execution on the user-key envelope
    let delta = b"journal-delta-bytes".to_vec();
    let jexec = sealed_build_journal_frame_exec(
        sealed_uk.key.as_deref(), 1, plain_big.len() as u64,
        &delta, Some(&vec![0x77; 12]),
    ).expect("journal frame exec");
    let mut env_jexec = sealed_uk.bytes.clone();
    env_jexec.extend_from_slice(&jexec);
    let mut plain_jexec = plain_big.clone();
    plain_jexec.extend_from_slice(&delta);
    check(sealed_unseal_bytes(Some("synth-pass"), None, &env_jexec).expect("unseal journal exec") == plain_jexec, "journal exec roundtrip");
    // big compressible journal delta (>4096 rule)
    let big_delta = vec![b'z'; 6000];
    let jbig = sealed_build_journal_frame_exec(
        sealed_uk.key.as_deref(), 1, plain_big.len() as u64,
        &big_delta, Some(&vec![0x78; 12]),
    ).expect("journal big exec");
    check(jbig[0] & 1 != 0, "journal big compressed flag");
    let mut env_jbig = sealed_uk.bytes.clone();
    env_jbig.extend_from_slice(&jbig);
    let mut plain_jbig = plain_big.clone();
    plain_jbig.extend_from_slice(&big_delta);
    check(sealed_unseal_bytes(Some("synth-pass"), None, &env_jbig).expect("unseal journal big") == plain_jbig, "journal big roundtrip");

    // session file execution in a synthetic tmp dir
    let sess_dir = std::env::var("S6_SESS_DIR").unwrap_or_else(|_| "/tmp".to_string());
    let db_path = format!("{}/sess.duck", sess_dir);
    let _ = std::fs::remove_file(&db_path);
    let factors = sealed_factors_of_config(SealedConfig {
        has_mode: true,
        mode: SealedMode::MachineUserKey,
        passphrase: Some("synth-pass".to_string()),
        machine_id: "synth-machine".to_string(),
    });
    let mut sess = sealed_open_session_with(&factors, false, &db_path)
        .expect("open fresh session").expect("fresh session some");
    check(!sess.has_base, "fresh session no base");
    std::fs::write(&sess.work_path, &plain_big).expect("write work");
    sealed_commit_work(&mut sess, &db_path).expect("commit reseal");
    check(sess.has_base && sess.journal_frames == 0, "commit reseal state");
    check(sealed_is_sealed_bytes(&std::fs::read(&db_path).expect("read sealed")), "commit wrote envelope");
    // append growth -> journal frame commit
    let mut grown = plain_big.clone();
    grown.extend_from_slice(b"growth-delta");
    std::fs::write(&sess.work_path, &grown).expect("grow work");
    sealed_commit_work(&mut sess, &db_path).expect("commit journal");
    check(sess.journal_frames == 1, "commit journal state");
    // zero growth noop, then reload verifies
    sealed_commit_work(&mut sess, &db_path).expect("commit noop");
    sealed_reload_work(&mut sess, &db_path).expect("reload work");
    check(std::fs::read(&sess.work_path).expect("read work") == grown, "reload plaintext identical");
    // torn journal tail: append garbage, reopen recovers
    {
        use std::io::Write;
        let mut f = std::fs::OpenOptions::new().append(true).open(&db_path).expect("open append torn");
        f.write_all(&[8 | 2, 0, 0]).expect("write torn"); // journal+encrypted flags, incomplete header
    }
    let sess2 = sealed_open_session_with(&factors, false, &db_path)
        .expect("reopen torn").expect("reopen torn some");
    check(std::fs::read(&sess2.work_path).expect("read work2") == grown, "torn tail recovered plaintext");
    check(sess2.journal_frames == 1, "torn tail journal count kept");
    sealed_cleanup_session(&sess2);
    // wrong factor reopen refuses corrupt
    let bad_factors = sealed_factors_of_config(SealedConfig {
        has_mode: true,
        mode: SealedMode::MachineUserKey,
        passphrase: Some("wrong-pass".to_string()),
        machine_id: "synth-machine".to_string(),
    });
    match sealed_open_session_with(&bad_factors, false, &db_path) {
        Err(e) => check(e.kind == "corrupt", "session wrong factor corrupt"),
        Ok(_) => check(false, "session wrong factor corrupt"),
    }
    sealed_cleanup_session(&sess);
    // attach decision shapes
    match sealed_attach_decision(false, false, true, false) {
        SealedAttachDecision::ReadonlyMissing => check(true, "attach readonly missing"),
        _ => check(false, "attach readonly missing"),
    }
    match sealed_attach_decision(true, false, false, true) {
        SealedAttachDecision::PlainAttach => check(true, "attach plain stays plain"),
        _ => check(false, "attach plain stays plain"),
    }

    // tokenizer emit forms == span forms (batch 3)
    let emit_opts = tok_default_u61_options();
    let emit_text = "Hello, 世界 cats 数据库".as_bytes();
    let mut emitted: Vec<Vec<u8>> = Vec::new();
    tok_tokenize_emit(0, &emit_opts, false, 1, emit_text, &mut |t: &[u8]| {
        emitted.push(t.to_vec());
    });
    let span_tokens: Vec<Vec<u8>> = tok_tokenize_spans(emit_text)
        .iter().map(|s| s.0.clone()).collect();
    check(emitted == span_tokens, "tokenizer emit == spans");
    let mut emitted_porter: Vec<Vec<u8>> = Vec::new();
    tok_tokenize_emit(1, &emit_opts, false, 1, b"cats relational", &mut |t: &[u8]| {
        emitted_porter.push(t.to_vec());
    });
    check(emitted_porter == vec![b"cat".to_vec(), b"relat".to_vec()], "tokenizer emit porter stems");
    let mut emitted_spans: Vec<(Vec<u8>, usize, usize)> = Vec::new();
    tok_tokenize_spans_emit(2, &emit_opts, false, 0, b"Ab cd", &mut |t: &[u8], lo: usize, hi: usize| {
        emitted_spans.push((t.to_vec(), lo, hi));
    });
    check(emitted_spans == tok_tokenize_spans_ascii(b"Ab cd"), "tokenizer spans emit ascii");

    // --- batch 4: streaming session IO ---
    // Big synthetic duck plaintext: one segment unit
    // over two 64KiB chunks, one small unit, and a
    // torn tail over one chunk (stream segment flag
    // rides the first tail chunk only).
    let mut big_plain: Vec<u8> = Vec::new();
    big_plain.extend_from_slice(b"DUCKDB7\n");
    let seg_len: usize = 150000;
    let mut seg: Vec<u8> = Vec::new();
    seg.push(b'T');
    let mut si: usize = 0;
    while si < seg_len - 1 {
        seg.push(b'a' + (si % 26) as u8);
        si += 1;
    }
    big_plain.extend_from_slice(&(seg_len as u32).to_be_bytes());
    big_plain.extend_from_slice(&seg);
    big_plain.extend_from_slice(&[0u8; 8]);
    big_plain.extend_from_slice(&2u32.to_be_bytes());
    big_plain.extend_from_slice(b"ab");
    big_plain.extend_from_slice(&[0u8; 8]);
    let tail_len: usize = 70000;
    big_plain.extend_from_slice(&999999u32.to_be_bytes());
    let mut ti: usize = 0;
    while ti < tail_len {
        big_plain.push(b'x');
        ti += 1;
    }
    let big_src = format!("{}/big.duck", sess_dir);
    let big_sealed = format!("{}/big.sealed", sess_dir);
    let big_out = format!("{}/big.out", sess_dir);
    std::fs::write(&big_src, &big_plain).expect("write big plain");
    // seal_file streams; unseal_file streams back
    sealed_seal_file(
        &SealedMode::MachineUserKey,
        Some("synth-pass"),
        Some("synth-machine"),
        1000,
        &big_src,
        &big_sealed,
    ).expect("stream seal big");
    check(
        sealed_is_sealed_bytes(
            &std::fs::read(&big_sealed).expect("read big sealed"),
        ),
        "stream seal envelope",
    );
    sealed_unseal_file(
        Some("synth-pass"),
        Some("synth-machine"),
        &big_sealed,
        &big_out,
    ).expect("stream unseal big");
    check(
        std::fs::read(&big_out).expect("read big out") == big_plain,
        "stream seal/unseal big roundtrip",
    );
    // bytes API reads the stream envelope identically
    let big_env = std::fs::read(&big_sealed).expect("read env");
    check(
        sealed_unseal_bytes(
            Some("synth-pass"),
            Some("synth-machine"),
            &big_env,
        ).expect("bytes unseal stream env") == big_plain,
        "bytes unseal of stream envelope",
    );
    // info stream == info bytes on the same envelope
    let info_s = sealed_info_stream(&big_sealed).expect("info stream");
    let info_b = sealed_info_bytes(&big_env).expect("info bytes");
    check(
        info_s.frames == info_b.frames
            && info_s.compressed == info_b.compressed
            && info_s.bytes == info_b.bytes
            && info_s.journal_frames == info_b.journal_frames
            && info_s.torn_bytes == info_b.torn_bytes
            && info_s.iters == info_b.iters,
        "info stream == info bytes",
    );
    check(info_s.frames >= 5, "info stream chunk frames");
    // in-place seal/unseal (src == dst) via temp+rename
    let inplace = format!("{}/inplace.duck", sess_dir);
    std::fs::write(&inplace, &big_plain).expect("write inplace");
    sealed_seal_file(
        &SealedMode::UserKey,
        Some("synth-pass"),
        None,
        1000,
        &inplace,
        &inplace,
    ).expect("inplace seal");
    sealed_unseal_file(
        Some("synth-pass"),
        None,
        &inplace,
        &inplace,
    ).expect("inplace unseal");
    check(
        std::fs::read(&inplace).expect("read inplace") == big_plain,
        "inplace stream roundtrip",
    );
    // failed stream unseal leaves dst byte-identical
    let keep = format!("{}/keep.duck", sess_dir);
    std::fs::write(&keep, b"keep-me").expect("write keep");
    match sealed_unseal_file(
        Some("wrong-pass"),
        Some("synth-machine"),
        &big_sealed,
        &keep,
    ) {
        Err(e) => check(e.kind == "corrupt", "stream wrong factor corrupt"),
        Ok(()) => check(false, "stream wrong factor corrupt"),
    }
    check(
        std::fs::read(&keep).expect("read keep") == b"keep-me".to_vec(),
        "failed unseal dst untouched",
    );
    // plaintext passthrough + already sealed + not duck
    let pass_out = format!("{}/pass.out", sess_dir);
    sealed_unseal_file(None, None, &big_src, &pass_out)
        .expect("stream passthrough");
    check(
        std::fs::read(&pass_out).expect("read pass") == big_plain,
        "stream plaintext passthrough",
    );
    match sealed_seal_file(
        &SealedMode::NoneMode,
        None,
        None,
        0,
        &big_sealed,
        &pass_out,
    ) {
        Err(e) => check(
            e.kind == "other"
                && e.message == sealed_already_sealed_message(),
            "stream seal already sealed",
        ),
        Ok(()) => check(false, "stream seal already sealed"),
    }
    let notduck = format!("{}/notduck.bin", sess_dir);
    std::fs::write(&notduck, b"hello world, not a duck")
        .expect("write notduck");
    match sealed_seal_file(
        &SealedMode::NoneMode,
        None,
        None,
        0,
        &notduck,
        &pass_out,
    ) {
        Err(e) => check(
            e.kind == "other"
                && e.message == sealed_not_duck_message(),
            "stream seal not duck",
        ),
        Ok(()) => check(false, "stream seal not duck"),
    }
    // pinned-mode mismatch refuses before plaintext
    {
        let pin_out_path = format!("{}/pin.out", sess_dir);
        let mut pin_out = std::fs::File::create(&pin_out_path)
            .expect("create pin out");
        match sealed_unseal_stream(
            Some("synth-pass"),
            Some("synth-machine"),
            Some(&SealedMode::Machine),
            None,
            &big_sealed,
            &mut pin_out,
        ) {
            Err(e) => check(e.kind == "corrupt", "pinned mismatch corrupt"),
            Ok(_) => check(false, "pinned mismatch corrupt"),
        }
        drop(pin_out);
        check(
            std::fs::read(&pin_out_path).expect("read pin out").is_empty(),
            "pinned mismatch no plaintext",
        );
    }
    // read_work_range exact + shrink refusal
    check(
        sealed_read_work_range(&big_src, 8, 4).expect("range read")
            == (seg_len as u32).to_be_bytes().to_vec(),
        "read work range exact",
    );
    match sealed_read_work_range(&big_src, big_plain.len() - 2, 10) {
        Err(e) => check(
            e.kind == "other"
                && e.message == "work file shrank mid-commit",
            "read work range shrink other",
        ),
        Ok(_) => check(false, "read work range shrink other"),
    }
    // rebind: identical copy renamed over (new inode)
    // commits; different same-size content refuses.
    let db2 = format!("{}/rebind.duck", sess_dir);
    let _ = std::fs::remove_file(&db2);
    let mut sess3 = sealed_open_session_with(&factors, false, &db2)
        .expect("open rebind session").expect("rebind session some");
    std::fs::write(&sess3.work_path, &plain_big).expect("write work3");
    sealed_commit_work(&mut sess3, &db2).expect("commit rebind base");
    let copy_path = format!("{}/rebind-copy.duck", sess_dir);
    std::fs::copy(&db2, &copy_path).expect("copy sealed");
    std::fs::rename(&copy_path, &db2).expect("rename copy over");
    let mut grown3 = plain_big.clone();
    grown3.extend_from_slice(b"after-rebind");
    std::fs::write(&sess3.work_path, &grown3).expect("grow work3");
    sealed_commit_work(&mut sess3, &db2).expect("commit after rebind");
    check(sess3.journal_frames == 1, "rebind journal continues");
    sealed_reload_work(&mut sess3, &db2).expect("reload after rebind");
    check(
        std::fs::read(&sess3.work_path).expect("read work3") == grown3,
        "rebind plaintext identical",
    );
    // same-size tampered copy over the top refuses
    // (rebind proof fails authentication)
    let mut tampered = std::fs::read(&db2).expect("read db2");
    let tpos = tampered.len() - 1;
    tampered[tpos] ^= 1;
    std::fs::write(&copy_path, &tampered).expect("write tampered");
    std::fs::rename(&copy_path, &db2).expect("rename tampered over");
    match sealed_commit_work(&mut sess3, &db2) {
        Err(e) => check(e.kind == "other", "foreign same-size refuse"),
        Ok(()) => check(false, "foreign same-size refuse"),
    }
    sealed_cleanup_session(&sess3);
    // scrub_env_key child-env shape (putenv semantics)
    check(!sealed_scrub_env_key(), "scrub in-process std gap pinned");
    let env_in: Vec<(String, String)> = vec![
        ("A".to_string(), "1".to_string()),
        ("OPENCODE_DUCK_KEY".to_string(), "synth".to_string()),
        ("B".to_string(), "2".to_string()),
    ];
    let env_out = sealed_child_env_scrubbed(&env_in);
    check(
        env_out == vec![
            ("A".to_string(), "1".to_string()),
            ("OPENCODE_DUCK_KEY".to_string(), String::new()),
            ("B".to_string(), "2".to_string()),
        ],
        "child env scrub present-empty",
    );
    let env_absent = sealed_child_env_scrubbed(&vec![
        ("A".to_string(), "1".to_string()),
    ]);
    check(
        env_absent == vec![
            ("A".to_string(), "1".to_string()),
            ("OPENCODE_DUCK_KEY".to_string(), String::new()),
        ],
        "child env scrub adds empty",
    );
    let env_exec = sealed_scrubbed_env_exec();
    check(
        env_exec.iter().any(|(k, v)| {
            k == "OPENCODE_DUCK_KEY" && v.is_empty()
        }),
        "scrubbed env exec has empty key",
    );
    // hostname shape: raw nodename, no trailing newline
    let host = sealed_hostname();
    check(!host.ends_with('\n'), "hostname no trailing newline");
    if let Ok(raw) = std::fs::read("/proc/sys/kernel/hostname") {
        let want = String::from_utf8_lossy(&raw)
            .trim_end_matches('\n')
            .to_string();
        check(host == want, "hostname == proc nodename");
    }
    // stat granularity: stable pair, nsec matters
    let st_a = sealed_stat(&big_src).expect("stat a");
    let st_b = sealed_stat(&big_src).expect("stat b");
    check(sealed_stat_stable(&st_a, &st_b), "stat stable same file");
    let st_c = SealedStat {
        ino: st_a.ino,
        len: st_a.len,
        mtime: st_a.mtime,
        mtime_nsec: st_a.mtime_nsec + 1,
        ctime: st_a.ctime,
        ctime_nsec: st_a.ctime_nsec,
    };
    check(!sealed_stat_stable(&st_a, &st_c), "stat nsec granularity");
    check(sealed_stat("/nonexistent-s6-path").is_none(), "stat missing none");
    // tokenizer table accessors (dedup source)
    check(
        tok_table_counts() == (408, 25, 628, 824, 872, 2716),
        "tokenizer table counts pinned",
    );
    check(
        tok_fold_table(0).len() == tok_fold_rd0().len()
            && tok_fold_table(1).len() == tok_fold_rd1().len()
            && tok_fold_table(2).len() == tok_fold_rd2().len()
            && tok_fold_table(99).len() == tok_fold_rd2().len(),
        "fold table accessor branch",
    );
    check(
        tok_token_ranges()[0] == (0x30, 0x39)
            && tok_dropped_marks()[0] == 0x300
            && !tok_category_ranges().is_empty(),
        "table accessor heads",
    );
    // accessor slices agree with the tok_* searches
    let mut agree = true;
    let mut cp: u32 = 0;
    while cp < 0x30000 {
        let in_table = tok_token_ranges()
            .iter()
            .any(|(a, b)| cp >= *a && cp <= *b);
        let expect = if cp < 128 {
            (cp >= 0x30 && cp <= 0x39)
                || (cp >= 0x41 && cp <= 0x5a)
                || (cp >= 0x61 && cp <= 0x7a)
        } else {
            in_table
        };
        if tok_is_token_cp(cp) != expect {
            agree = false;
            break;
        }
        cp += 37;
    }
    check(agree, "token ranges accessor agrees");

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
OUT="$(S6_SESS_DIR="$TMP" "$TMP/s6-test")"
echo "$OUT"
echo "test_s6_sealed: $(echo "$OUT" | grep -c '^ok ') checks ok"

# ---- deflate vs libz differential (synthetic) ----
# Rattle sealed_zlib_compress must equal python zlib
# (libz) compress level 1 byte-for-byte on every
# corpus: sizes crossing block-flush (16383 tallies)
# and window-slide boundaries, entropy shapes incl.
# per-byte skewed choices (the final code-length run
# shape) and far-distance matches.
python3 - "$TMP" <<'PYEOF'
import os, random, subprocess, sys, zlib
tmp = sys.argv[1]
rng = random.Random(20270102)
cases = []
for size in [0, 1, 3, 100, 4096, 16383, 16384, 20000, 32767, 65536, 70000, 150000]:
    cases.append(bytes(rng.randrange(256) for _ in range(size)))
    cases.append(bytes(rng.choice(b"abcdefgh") for _ in range(size)))
    cases.append(bytes(rng.choice(b"ab") for _ in range(size)))
    cases.append(bytes(rng.choices(range(256), weights=[256 - i for i in range(256)], k=size)))
    words = [b"the ", b"duck ", b"database ", b"session ", b"message "]
    t = b""
    while len(t) < size:
        t += rng.choice(words)
    cases.append(t[:size])
for seed in range(8):
    r2 = random.Random(seed)
    cases.append(bytes(r2.choices(range(256), weights=[256 - i for i in range(256)])[0] for _ in range(32767)))
for dist in [4097, 32506, 32768, 40000]:
    base = bytearray(rng.randrange(256) for _ in range(dist + 100))
    base[dist:dist + 50] = base[0:50]
    cases.append(bytes(base))
ok = 0
for i, data in enumerate(cases):
    src = os.path.join(tmp, "z-in.bin")
    dst = os.path.join(tmp, "z-out.bin")
    open(src, "wb").write(data)
    subprocess.run([os.path.join(tmp, "s6-test"), "zlib-comp", src, dst], check=True)
    got = open(dst, "rb").read()
    exp = zlib.compress(data, 1)
    if got != exp:
        print(f"FAIL zlib libz differential case {i} len={len(data)} exp={len(exp)} got={len(got)}")
        sys.exit(1)
    ok += 1
print(f"ok zlib deflate libz differential {ok}/{len(cases)} byte-identical")
PYEOF

# ---- OCaml oracle differential (synthetic only) ----
# Cross seal/unseal with the built OCaml duck binary:
# OCaml-sealed (libcrypto AES-GCM + libz) must unseal
# in Rattle byte-identical, and Rattle-sealed (pure
# AES-GCM/PBKDF2/deflate) must unseal in OCaml.
DUCK="${DUCK:-$PWD/../_build/default/bin/duck_main.exe}"
if [ ! -x "$DUCK" ]; then
    echo "ocaml oracle differential skipped (no duck binary)"
    exit 0
fi
python3 - "$TMP" <<'PYEOF'
import os, struct, sys
tmp = sys.argv[1]
seg = b"T" + b"abcd" * 2000
plain = b"DUCKDB7\n"
plain += struct.pack(">I", len(seg)) + seg + b"\0" * 8
plain += struct.pack(">I", 2) + b"ab" + b"\0" * 8
open(os.path.join(tmp, "plain.duck"), "wb").write(plain)
PYEOF
export DUCK_MACHINE_ID="synth-machine"
for MODE in none user-key machine machine+user-key; do
    cp "$TMP/plain.duck" "$TMP/ocaml-$MODE.duck"
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$DUCK" seal "$TMP/ocaml-$MODE.duck" >/dev/null
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$TMP/s6-test" unseal "$TMP/ocaml-$MODE.duck" "$TMP/rattle-out-$MODE.duck" >/dev/null
    cmp "$TMP/plain.duck" "$TMP/rattle-out-$MODE.duck"
    echo "ok differential ocaml-seal rattle-unseal $MODE"
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$TMP/s6-test" seal "$TMP/plain.duck" "$TMP/rattle-$MODE.duck" >/dev/null
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$DUCK" unseal "$TMP/rattle-$MODE.duck" "$TMP/ocaml-out-$MODE.duck" >/dev/null
    cmp "$TMP/plain.duck" "$TMP/ocaml-out-$MODE.duck"
    echo "ok differential rattle-seal ocaml-unseal $MODE"
    # sealed-info agreement on mode/frames/compressed
    OINFO="$("$DUCK" sealed-info "$TMP/rattle-$MODE.duck")"
    echo "info rattle-sealed $MODE: $OINFO"
done
# big-file differential: segment unit + torn tail
# over the 64KiB stream chunk, both directions,
# plus in-place conversion on the OCaml side shape.
python3 - "$TMP" <<'PYEOF'
import os, struct, sys
tmp = sys.argv[1]
seg = b"T" + bytes(97 + (i % 26) for i in range(149999))
plain = b"DUCKDB7\n"
plain += struct.pack(">I", len(seg)) + seg + b"\0" * 8
plain += struct.pack(">I", 2) + b"ab" + b"\0" * 8
plain += struct.pack(">I", 999999) + b"x" * 70000
open(os.path.join(tmp, "big-plain.duck"), "wb").write(plain)
PYEOF
for MODE in none user-key machine machine+user-key; do
    cp "$TMP/big-plain.duck" "$TMP/big-ocaml-$MODE.duck"
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$DUCK" seal "$TMP/big-ocaml-$MODE.duck" >/dev/null
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$TMP/s6-test" unseal "$TMP/big-ocaml-$MODE.duck" "$TMP/big-rattle-out-$MODE.duck" >/dev/null
    cmp "$TMP/big-plain.duck" "$TMP/big-rattle-out-$MODE.duck"
    echo "ok differential big ocaml-seal rattle-unseal $MODE"
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$TMP/s6-test" seal "$TMP/big-plain.duck" "$TMP/big-rattle-$MODE.duck" >/dev/null
    OPENCODE_DUCK_SEALED_MODE="$MODE" OPENCODE_DUCK_KEY="synth-pass" \
        "$DUCK" unseal "$TMP/big-rattle-$MODE.duck" "$TMP/big-ocaml-out-$MODE.duck" >/dev/null
    cmp "$TMP/big-plain.duck" "$TMP/big-ocaml-out-$MODE.duck"
    echo "ok differential big rattle-seal ocaml-unseal $MODE"
    OINFO="$("$DUCK" sealed-info "$TMP/big-rattle-$MODE.duck")"
    echo "info big rattle-sealed $MODE: $OINFO"
done
# wrong passphrase: OCaml refuses Rattle-sealed too
if OPENCODE_DUCK_KEY="wrong-pass" "$DUCK" unseal "$TMP/rattle-user-key.duck" "$TMP/should-not-exist.duck" 2>/dev/null; then
    echo "FAIL differential wrong pass accepted"
    exit 1
fi
echo "ok differential ocaml wrong-pass refuse"
echo "test_s6_sealed: differential ok"

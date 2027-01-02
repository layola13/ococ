#!/bin/bash
# S6 sealed+tokenizer synthetic test (copy batches 1-2).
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
OUT="$("$TMP/s6-test")"
echo "$OUT"
echo "test_s6_sealed: $(echo "$OUT" | grep -c '^ok ') checks ok"

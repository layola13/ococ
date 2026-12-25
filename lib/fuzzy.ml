(* fuzzysort 3.1.0 (the version opencode pins) go/single scoring,
   transcribed 1:1 from the algorithm as ported in
   packages/cli-rs/crates/ui/src/fuzzy.rs, which mirrors fuzzysort's
   prepare/algorithm/algorithmSpaces/normalize/denormalize and its
   fastpriorityqueue heap tie order. Strings are compared as UTF-16
   code units, accents folded (Fuzzy_accents), then lowercased.
   Scores handed to [score_fn] are fuzzysort's normalized scores:
   1 is a perfect match, 0 is no match; [threshold] and [limit]
   behave as fuzzysort's options of the same name. *)

let neg = Float.neg_infinity

(* --- UTF-8 decode / encode, JS whitespace, lowercase --- *)

let decode = Tui_util.decode

let codepoints s =
  let rec go i acc =
    if i >= String.length s then List.rev acc
    else
      let cp, step = decode s i in
      go (i + step) (cp :: acc)
  in
  go 0 []

let encode_cp buf cp =
  if cp < 0x80 then Buffer.add_char buf (Char.chr cp)
  else if cp < 0x800 then begin
    Buffer.add_char buf (Char.chr (0xC0 lor (cp lsr 6)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3F)))
  end
  else if cp < 0x10000 then begin
    Buffer.add_char buf (Char.chr (0xE0 lor (cp lsr 12)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3F)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3F)))
  end
  else begin
    Buffer.add_char buf (Char.chr (0xF0 lor (cp lsr 18)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 12) land 0x3F)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3F)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3F)))
  end

(* JavaScript white space, as \s and String.prototype.trim see it. *)
let is_js_whitespace cp =
  (cp >= 0x09 && cp <= 0x0D)
  || cp = 0x20 || cp = 0xA0 || cp = 0x1680
  || (cp >= 0x2000 && cp <= 0x200A)
  || cp = 0x2028 || cp = 0x2029 || cp = 0x202F || cp = 0x205F
  || cp = 0x3000 || cp = 0xFEFF

(* String.prototype.toLowerCase / Rust str::to_lowercase: the
   Unicode default case conversion. Every code point whose
   lowercase is a single different code point, as (first, last,
   delta, step) ranges -- a dialog filter typed in lowercase
   must find a title in Armenian, Cherokee, Coptic, Georgian,
   Greek Extended and the rest, not only Latin/Greek/Cyrillic.
   The one multi-code-point mapping is the dotted capital I.
   Contextual final sigma is not reproduced: U+03A3 folds to
   U+03C3 in both needle and title. *)
let lowercase_ranges =
  [|
    (0x41,0x5a,32,1); (0xc0,0xd6,32,1); (0xd8,0xde,32,1); (0x100,0x12e,1,2); (0x132,0x136,1,2);
    (0x139,0x147,1,2); (0x14a,0x176,1,2); (0x178,0x178,-121,1); (0x179,0x17d,1,2); (0x181,0x181,210,1);
    (0x182,0x184,1,2); (0x186,0x186,206,1); (0x187,0x187,1,1); (0x189,0x18a,205,1); (0x18b,0x18b,1,1);
    (0x18e,0x18e,79,1); (0x18f,0x18f,202,1); (0x190,0x190,203,1); (0x191,0x191,1,1); (0x193,0x193,205,1);
    (0x194,0x194,207,1); (0x196,0x196,211,1); (0x197,0x197,209,1); (0x198,0x198,1,1); (0x19c,0x19c,211,1);
    (0x19d,0x19d,213,1); (0x19f,0x19f,214,1); (0x1a0,0x1a4,1,2); (0x1a6,0x1a6,218,1); (0x1a7,0x1a7,1,1);
    (0x1a9,0x1a9,218,1); (0x1ac,0x1ac,1,1); (0x1ae,0x1ae,218,1); (0x1af,0x1af,1,1); (0x1b1,0x1b2,217,1);
    (0x1b3,0x1b5,1,2); (0x1b7,0x1b7,219,1); (0x1b8,0x1b8,1,1); (0x1bc,0x1bc,1,1); (0x1c4,0x1c4,2,1);
    (0x1c5,0x1c5,1,1); (0x1c7,0x1c7,2,1); (0x1c8,0x1c8,1,1); (0x1ca,0x1ca,2,1); (0x1cb,0x1db,1,2);
    (0x1de,0x1ee,1,2); (0x1f1,0x1f1,2,1); (0x1f2,0x1f4,1,2); (0x1f6,0x1f6,-97,1); (0x1f7,0x1f7,-56,1);
    (0x1f8,0x21e,1,2); (0x220,0x220,-130,1); (0x222,0x232,1,2); (0x23a,0x23a,10795,1); (0x23b,0x23b,1,1);
    (0x23d,0x23d,-163,1); (0x23e,0x23e,10792,1); (0x241,0x241,1,1); (0x243,0x243,-195,1); (0x244,0x244,69,1);
    (0x245,0x245,71,1); (0x246,0x24e,1,2); (0x370,0x372,1,2); (0x376,0x376,1,1); (0x37f,0x37f,116,1);
    (0x386,0x386,38,1); (0x388,0x38a,37,1); (0x38c,0x38c,64,1); (0x38e,0x38f,63,1); (0x391,0x3a1,32,1);
    (0x3a3,0x3ab,32,1); (0x3cf,0x3cf,8,1); (0x3d8,0x3ee,1,2); (0x3f4,0x3f4,-60,1); (0x3f7,0x3f7,1,1);
    (0x3f9,0x3f9,-7,1); (0x3fa,0x3fa,1,1); (0x3fd,0x3ff,-130,1); (0x400,0x40f,80,1); (0x410,0x42f,32,1);
    (0x460,0x480,1,2); (0x48a,0x4be,1,2); (0x4c0,0x4c0,15,1); (0x4c1,0x4cd,1,2); (0x4d0,0x52e,1,2);
    (0x531,0x556,48,1); (0x10a0,0x10c5,7264,1); (0x10c7,0x10c7,7264,1); (0x10cd,0x10cd,7264,1); (0x13a0,0x13ef,38864,1);
    (0x13f0,0x13f5,8,1); (0x1c90,0x1cba,-3008,1); (0x1cbd,0x1cbf,-3008,1); (0x1e00,0x1e94,1,2); (0x1e9e,0x1e9e,-7615,1);
    (0x1ea0,0x1efe,1,2); (0x1f08,0x1f0f,-8,1); (0x1f18,0x1f1d,-8,1); (0x1f28,0x1f2f,-8,1); (0x1f38,0x1f3f,-8,1);
    (0x1f48,0x1f4d,-8,1); (0x1f59,0x1f5f,-8,2); (0x1f68,0x1f6f,-8,1); (0x1f88,0x1f8f,-8,1); (0x1f98,0x1f9f,-8,1);
    (0x1fa8,0x1faf,-8,1); (0x1fb8,0x1fb9,-8,1); (0x1fba,0x1fbb,-74,1); (0x1fbc,0x1fbc,-9,1); (0x1fc8,0x1fcb,-86,1);
    (0x1fcc,0x1fcc,-9,1); (0x1fd8,0x1fd9,-8,1); (0x1fda,0x1fdb,-100,1); (0x1fe8,0x1fe9,-8,1); (0x1fea,0x1feb,-112,1);
    (0x1fec,0x1fec,-7,1); (0x1ff8,0x1ff9,-128,1); (0x1ffa,0x1ffb,-126,1); (0x1ffc,0x1ffc,-9,1); (0x2126,0x2126,-7517,1);
    (0x212a,0x212a,-8383,1); (0x212b,0x212b,-8262,1); (0x2132,0x2132,28,1); (0x2160,0x216f,16,1); (0x2183,0x2183,1,1);
    (0x24b6,0x24cf,26,1); (0x2c00,0x2c2f,48,1); (0x2c60,0x2c60,1,1); (0x2c62,0x2c62,-10743,1); (0x2c63,0x2c63,-3814,1);
    (0x2c64,0x2c64,-10727,1); (0x2c67,0x2c6b,1,2); (0x2c6d,0x2c6d,-10780,1); (0x2c6e,0x2c6e,-10749,1); (0x2c6f,0x2c6f,-10783,1);
    (0x2c70,0x2c70,-10782,1); (0x2c72,0x2c72,1,1); (0x2c75,0x2c75,1,1); (0x2c7e,0x2c7f,-10815,1); (0x2c80,0x2ce2,1,2);
    (0x2ceb,0x2ced,1,2); (0x2cf2,0x2cf2,1,1); (0xa640,0xa66c,1,2); (0xa680,0xa69a,1,2); (0xa722,0xa72e,1,2);
    (0xa732,0xa76e,1,2); (0xa779,0xa77b,1,2); (0xa77d,0xa77d,-35332,1); (0xa77e,0xa786,1,2); (0xa78b,0xa78b,1,1);
    (0xa78d,0xa78d,-42280,1); (0xa790,0xa792,1,2); (0xa796,0xa7a8,1,2); (0xa7aa,0xa7aa,-42308,1); (0xa7ab,0xa7ab,-42319,1);
    (0xa7ac,0xa7ac,-42315,1); (0xa7ad,0xa7ad,-42305,1); (0xa7ae,0xa7ae,-42308,1); (0xa7b0,0xa7b0,-42258,1); (0xa7b1,0xa7b1,-42282,1);
    (0xa7b2,0xa7b2,-42261,1); (0xa7b3,0xa7b3,928,1); (0xa7b4,0xa7c2,1,2); (0xa7c4,0xa7c4,-48,1); (0xa7c5,0xa7c5,-42307,1);
    (0xa7c6,0xa7c6,-35384,1); (0xa7c7,0xa7c9,1,2); (0xa7d0,0xa7d0,1,1); (0xa7d6,0xa7d8,1,2); (0xa7f5,0xa7f5,1,1);
    (0xff21,0xff3a,32,1); (0x10400,0x10427,40,1); (0x104b0,0x104d3,40,1); (0x10570,0x1057a,39,1); (0x1057c,0x1058a,39,1);
    (0x1058c,0x10592,39,1); (0x10594,0x10595,39,1); (0x10c80,0x10cb2,64,1); (0x118a0,0x118bf,32,1); (0x16e40,0x16e5f,32,1);
    (0x1e900,0x1e921,34,1);
  |]

let lowercase_cp cp =
  if cp = 0x130 then [ 0x69; 0x307 ]
  else begin
    let rec find lo hi =
      if lo > hi then cp
      else begin
        let mid = (lo + hi) / 2 in
        let first, last, delta, step = lowercase_ranges.(mid) in
        if cp < first then find lo (mid - 1)
        else if cp > last then find (mid + 1) hi
        else if (cp - first) mod step = 0 then cp + delta
        else cp
      end
    in
    [ find 0 (Array.length lowercase_ranges - 1) ]
  end

(* Rust str::to_lowercase / JS toLowerCase are context-sensitive
   for Greek sigma: a word-final capital sigma (U+03A3) lowers to
   U+03C2, elsewhere to U+03C3. Word-final is the Unicode
   Final_Sigma condition: preceded by a cased letter and not
   followed by one, ignoring case-ignorable characters on both
   sides. The dialogs reach it through dialogs/model.rs tier
   (title/provider/search lowercase), dialogs/session_list.rs
   local search, and ui/fuzzy.rs lower_info. *)
(* The Unicode Cased property (Lu/Ll/Lt plus Other_Lowercase and
   Other_Uppercase) and Case_Ignorable property (Mn/Me/Cf/Lm plus
   the MidLetter/MidNumLet/Single_Quote word-break characters),
   as ranges. Deriving Cased from the lowercase table missed the
   cased letters with no case mapping of their own -- the Greek
   symbol letters (U+03D0 beta symbol), IPA and modifier small
   letters, mathematical and squared capitals, ligatures -- so a
   sigma after one read as non-final where JS toLowerCase (and
   Rust to_lowercase) makes it final, and one before one read as
   final where it is not. Case_Ignorable likewise covered only a
   few combining blocks, so a mark outside them (a Devanagari
   nukta, a Hebrew point past the listed ranges) broke the scan
   instead of being skipped. *)
let cased_ranges =
  [|
    (0x41,0x5a); (0x61,0x7a); (0xaa,0xaa); (0xb5,0xb5); (0xba,0xba); (0xc0,0xd6);
    (0xd8,0xf6); (0xf8,0x1ba); (0x1bc,0x1bf); (0x1c4,0x293); (0x295,0x2b8); (0x2c0,0x2c1);
    (0x2e0,0x2e4); (0x345,0x345); (0x370,0x373); (0x376,0x377); (0x37a,0x37d); (0x37f,0x37f);
    (0x386,0x386); (0x388,0x38a); (0x38c,0x38c); (0x38e,0x3a1); (0x3a3,0x3f5); (0x3f7,0x481);
    (0x48a,0x52f); (0x531,0x556); (0x560,0x588); (0x10a0,0x10c5); (0x10c7,0x10c7); (0x10cd,0x10cd);
    (0x10d0,0x10fa); (0x10fc,0x10ff); (0x13a0,0x13f5); (0x13f8,0x13fd); (0x1c80,0x1c88); (0x1c90,0x1cba);
    (0x1cbd,0x1cbf); (0x1d00,0x1dbf); (0x1e00,0x1f15); (0x1f18,0x1f1d); (0x1f20,0x1f45); (0x1f48,0x1f4d);
    (0x1f50,0x1f57); (0x1f59,0x1f59); (0x1f5b,0x1f5b); (0x1f5d,0x1f5d); (0x1f5f,0x1f7d); (0x1f80,0x1fb4);
    (0x1fb6,0x1fbc); (0x1fbe,0x1fbe); (0x1fc2,0x1fc4); (0x1fc6,0x1fcc); (0x1fd0,0x1fd3); (0x1fd6,0x1fdb);
    (0x1fe0,0x1fec); (0x1ff2,0x1ff4); (0x1ff6,0x1ffc); (0x2071,0x2071); (0x207f,0x207f); (0x2090,0x209c);
    (0x2102,0x2102); (0x2107,0x2107); (0x210a,0x2113); (0x2115,0x2115); (0x2119,0x211d); (0x2124,0x2124);
    (0x2126,0x2126); (0x2128,0x2128); (0x212a,0x212d); (0x212f,0x2134); (0x2139,0x2139); (0x213c,0x213f);
    (0x2145,0x2149); (0x214e,0x214e); (0x2160,0x217f); (0x2183,0x2184); (0x24b6,0x24e9); (0x2c00,0x2ce4);
    (0x2ceb,0x2cee); (0x2cf2,0x2cf3); (0x2d00,0x2d25); (0x2d27,0x2d27); (0x2d2d,0x2d2d); (0xa640,0xa66d);
    (0xa680,0xa69d); (0xa722,0xa787); (0xa78b,0xa78e); (0xa790,0xa7ca); (0xa7d0,0xa7d1); (0xa7d3,0xa7d3);
    (0xa7d5,0xa7d9); (0xa7f2,0xa7f6); (0xa7f8,0xa7fa); (0xab30,0xab5a); (0xab5c,0xab69); (0xab70,0xabbf);
    (0xfb00,0xfb06); (0xfb13,0xfb17); (0xff21,0xff3a); (0xff41,0xff5a); (0x10400,0x1044f); (0x104b0,0x104d3);
    (0x104d8,0x104fb); (0x10570,0x1057a); (0x1057c,0x1058a); (0x1058c,0x10592); (0x10594,0x10595); (0x10597,0x105a1);
    (0x105a3,0x105b1); (0x105b3,0x105b9); (0x105bb,0x105bc); (0x10780,0x10780); (0x10783,0x10785); (0x10787,0x107b0);
    (0x107b2,0x107ba); (0x10c80,0x10cb2); (0x10cc0,0x10cf2); (0x118a0,0x118df); (0x16e40,0x16e7f); (0x1d400,0x1d454);
    (0x1d456,0x1d49c); (0x1d49e,0x1d49f); (0x1d4a2,0x1d4a2); (0x1d4a5,0x1d4a6); (0x1d4a9,0x1d4ac); (0x1d4ae,0x1d4b9);
    (0x1d4bb,0x1d4bb); (0x1d4bd,0x1d4c3); (0x1d4c5,0x1d505); (0x1d507,0x1d50a); (0x1d50d,0x1d514); (0x1d516,0x1d51c);
    (0x1d51e,0x1d539); (0x1d53b,0x1d53e); (0x1d540,0x1d544); (0x1d546,0x1d546); (0x1d54a,0x1d550); (0x1d552,0x1d6a5);
    (0x1d6a8,0x1d6c0); (0x1d6c2,0x1d6da); (0x1d6dc,0x1d6fa); (0x1d6fc,0x1d714); (0x1d716,0x1d734); (0x1d736,0x1d74e);
    (0x1d750,0x1d76e); (0x1d770,0x1d788); (0x1d78a,0x1d7a8); (0x1d7aa,0x1d7c2); (0x1d7c4,0x1d7cb); (0x1df00,0x1df09);
    (0x1df0b,0x1df1e); (0x1df25,0x1df2a); (0x1e030,0x1e06d); (0x1e900,0x1e943); (0x1f130,0x1f149); (0x1f150,0x1f169);
    (0x1f170,0x1f189);
  |]

let case_ignorable_ranges =
  [|
    (0x27,0x27); (0x2e,0x2e); (0x3a,0x3a); (0xad,0xad); (0xb7,0xb7); (0x2b0,0x2c1);
    (0x2c6,0x2d1); (0x2e0,0x2e4); (0x2ec,0x2ec); (0x2ee,0x2ee); (0x300,0x36f); (0x374,0x374);
    (0x37a,0x37a); (0x387,0x387); (0x483,0x489); (0x559,0x559); (0x591,0x5bd); (0x5bf,0x5bf);
    (0x5c1,0x5c2); (0x5c4,0x5c5); (0x5c7,0x5c7); (0x600,0x605); (0x610,0x61a); (0x61c,0x61c);
    (0x640,0x640); (0x64b,0x65f); (0x670,0x670); (0x6d6,0x6dd); (0x6df,0x6e8); (0x6ea,0x6ed);
    (0x70f,0x70f); (0x711,0x711); (0x730,0x74a); (0x7a6,0x7b0); (0x7eb,0x7f5); (0x7fa,0x7fa);
    (0x7fd,0x7fd); (0x816,0x82d); (0x859,0x85b); (0x890,0x891); (0x898,0x89f); (0x8c9,0x902);
    (0x93a,0x93a); (0x93c,0x93c); (0x941,0x948); (0x94d,0x94d); (0x951,0x957); (0x962,0x963);
    (0x971,0x971); (0x981,0x981); (0x9bc,0x9bc); (0x9c1,0x9c4); (0x9cd,0x9cd); (0x9e2,0x9e3);
    (0x9fe,0x9fe); (0xa01,0xa02); (0xa3c,0xa3c); (0xa41,0xa42); (0xa47,0xa48); (0xa4b,0xa4d);
    (0xa51,0xa51); (0xa70,0xa71); (0xa75,0xa75); (0xa81,0xa82); (0xabc,0xabc); (0xac1,0xac5);
    (0xac7,0xac8); (0xacd,0xacd); (0xae2,0xae3); (0xafa,0xaff); (0xb01,0xb01); (0xb3c,0xb3c);
    (0xb3f,0xb3f); (0xb41,0xb44); (0xb4d,0xb4d); (0xb55,0xb56); (0xb62,0xb63); (0xb82,0xb82);
    (0xbc0,0xbc0); (0xbcd,0xbcd); (0xc00,0xc00); (0xc04,0xc04); (0xc3c,0xc3c); (0xc3e,0xc40);
    (0xc46,0xc48); (0xc4a,0xc4d); (0xc55,0xc56); (0xc62,0xc63); (0xc81,0xc81); (0xcbc,0xcbc);
    (0xcbf,0xcbf); (0xcc6,0xcc6); (0xccc,0xccd); (0xce2,0xce3); (0xd00,0xd01); (0xd3b,0xd3c);
    (0xd41,0xd44); (0xd4d,0xd4d); (0xd62,0xd63); (0xd81,0xd81); (0xdca,0xdca); (0xdd2,0xdd4);
    (0xdd6,0xdd6); (0xe31,0xe31); (0xe34,0xe3a); (0xe46,0xe4e); (0xeb1,0xeb1); (0xeb4,0xebc);
    (0xec6,0xec6); (0xec8,0xece); (0xf18,0xf19); (0xf35,0xf35); (0xf37,0xf37); (0xf39,0xf39);
    (0xf71,0xf7e); (0xf80,0xf84); (0xf86,0xf87); (0xf8d,0xf97); (0xf99,0xfbc); (0xfc6,0xfc6);
    (0x102d,0x1030); (0x1032,0x1037); (0x1039,0x103a); (0x103d,0x103e); (0x1058,0x1059); (0x105e,0x1060);
    (0x1071,0x1074); (0x1082,0x1082); (0x1085,0x1086); (0x108d,0x108d); (0x109d,0x109d); (0x10fc,0x10fc);
    (0x135d,0x135f); (0x1712,0x1714); (0x1732,0x1733); (0x1752,0x1753); (0x1772,0x1773); (0x17b4,0x17b5);
    (0x17b7,0x17bd); (0x17c6,0x17c6); (0x17c9,0x17d3); (0x17d7,0x17d7); (0x17dd,0x17dd); (0x180b,0x180f);
    (0x1843,0x1843); (0x1885,0x1886); (0x18a9,0x18a9); (0x1920,0x1922); (0x1927,0x1928); (0x1932,0x1932);
    (0x1939,0x193b); (0x1a17,0x1a18); (0x1a1b,0x1a1b); (0x1a56,0x1a56); (0x1a58,0x1a5e); (0x1a60,0x1a60);
    (0x1a62,0x1a62); (0x1a65,0x1a6c); (0x1a73,0x1a7c); (0x1a7f,0x1a7f); (0x1aa7,0x1aa7); (0x1ab0,0x1ace);
    (0x1b00,0x1b03); (0x1b34,0x1b34); (0x1b36,0x1b3a); (0x1b3c,0x1b3c); (0x1b42,0x1b42); (0x1b6b,0x1b73);
    (0x1b80,0x1b81); (0x1ba2,0x1ba5); (0x1ba8,0x1ba9); (0x1bab,0x1bad); (0x1be6,0x1be6); (0x1be8,0x1be9);
    (0x1bed,0x1bed); (0x1bef,0x1bf1); (0x1c2c,0x1c33); (0x1c36,0x1c37); (0x1c78,0x1c7d); (0x1cd0,0x1cd2);
    (0x1cd4,0x1ce0); (0x1ce2,0x1ce8); (0x1ced,0x1ced); (0x1cf4,0x1cf4); (0x1cf8,0x1cf9); (0x1d2c,0x1d6a);
    (0x1d78,0x1d78); (0x1d9b,0x1dff); (0x200b,0x200f); (0x2018,0x2019); (0x2024,0x2024); (0x2027,0x2027);
    (0x202a,0x202e); (0x2060,0x2064); (0x2066,0x206f); (0x2071,0x2071); (0x207f,0x207f); (0x2090,0x209c);
    (0x20d0,0x20f0); (0x2c7c,0x2c7d); (0x2cef,0x2cf1); (0x2d6f,0x2d6f); (0x2d7f,0x2d7f); (0x2de0,0x2dff);
    (0x2e2f,0x2e2f); (0x3005,0x3005); (0x302a,0x302d); (0x3031,0x3035); (0x303b,0x303b); (0x3099,0x309a);
    (0x309d,0x309e); (0x30fc,0x30fe); (0xa015,0xa015); (0xa4f8,0xa4fd); (0xa60c,0xa60c); (0xa66f,0xa672);
    (0xa674,0xa67d); (0xa67f,0xa67f); (0xa69c,0xa69f); (0xa6f0,0xa6f1); (0xa717,0xa71f); (0xa770,0xa770);
    (0xa788,0xa788); (0xa7f2,0xa7f4); (0xa7f8,0xa7f9); (0xa802,0xa802); (0xa806,0xa806); (0xa80b,0xa80b);
    (0xa825,0xa826); (0xa82c,0xa82c); (0xa8c4,0xa8c5); (0xa8e0,0xa8f1); (0xa8ff,0xa8ff); (0xa926,0xa92d);
    (0xa947,0xa951); (0xa980,0xa982); (0xa9b3,0xa9b3); (0xa9b6,0xa9b9); (0xa9bc,0xa9bd); (0xa9cf,0xa9cf);
    (0xa9e5,0xa9e6); (0xaa29,0xaa2e); (0xaa31,0xaa32); (0xaa35,0xaa36); (0xaa43,0xaa43); (0xaa4c,0xaa4c);
    (0xaa70,0xaa70); (0xaa7c,0xaa7c); (0xaab0,0xaab0); (0xaab2,0xaab4); (0xaab7,0xaab8); (0xaabe,0xaabf);
    (0xaac1,0xaac1); (0xaadd,0xaadd); (0xaaec,0xaaed); (0xaaf3,0xaaf4); (0xaaf6,0xaaf6); (0xab5c,0xab5f);
    (0xab69,0xab69); (0xabe5,0xabe5); (0xabe8,0xabe8); (0xabed,0xabed); (0xfb1e,0xfb1e); (0xfe00,0xfe0f);
    (0xfe20,0xfe2f); (0xfe52,0xfe52); (0xfeff,0xfeff); (0xff07,0xff07); (0xff0e,0xff0e); (0xff1a,0xff1a);
    (0xff70,0xff70); (0xff9e,0xff9f); (0xfff9,0xfffb); (0x101fd,0x101fd); (0x102e0,0x102e0); (0x10376,0x1037a);
    (0x10780,0x10785); (0x10787,0x107b0); (0x107b2,0x107ba); (0x10a01,0x10a03); (0x10a05,0x10a06); (0x10a0c,0x10a0f);
    (0x10a38,0x10a3a); (0x10a3f,0x10a3f); (0x10ae5,0x10ae6); (0x10d24,0x10d27); (0x10eab,0x10eac); (0x10efd,0x10eff);
    (0x10f46,0x10f50); (0x10f82,0x10f85); (0x11001,0x11001); (0x11038,0x11046); (0x11070,0x11070); (0x11073,0x11074);
    (0x1107f,0x11081); (0x110b3,0x110b6); (0x110b9,0x110ba); (0x110bd,0x110bd); (0x110c2,0x110c2); (0x110cd,0x110cd);
    (0x11100,0x11102); (0x11127,0x1112b); (0x1112d,0x11134); (0x11173,0x11173); (0x11180,0x11181); (0x111b6,0x111be);
    (0x111c9,0x111cc); (0x111cf,0x111cf); (0x1122f,0x11231); (0x11234,0x11234); (0x11236,0x11237); (0x1123e,0x1123e);
    (0x11241,0x11241); (0x112df,0x112df); (0x112e3,0x112ea); (0x11300,0x11301); (0x1133b,0x1133c); (0x11340,0x11340);
    (0x11366,0x1136c); (0x11370,0x11374); (0x11438,0x1143f); (0x11442,0x11444); (0x11446,0x11446); (0x1145e,0x1145e);
    (0x114b3,0x114b8); (0x114ba,0x114ba); (0x114bf,0x114c0); (0x114c2,0x114c3); (0x115b2,0x115b5); (0x115bc,0x115bd);
    (0x115bf,0x115c0); (0x115dc,0x115dd); (0x11633,0x1163a); (0x1163d,0x1163d); (0x1163f,0x11640); (0x116ab,0x116ab);
    (0x116ad,0x116ad); (0x116b0,0x116b5); (0x116b7,0x116b7); (0x1171d,0x1171f); (0x11722,0x11725); (0x11727,0x1172b);
    (0x1182f,0x11837); (0x11839,0x1183a); (0x1193b,0x1193c); (0x1193e,0x1193e); (0x11943,0x11943); (0x119d4,0x119d7);
    (0x119da,0x119db); (0x119e0,0x119e0); (0x11a01,0x11a0a); (0x11a33,0x11a38); (0x11a3b,0x11a3e); (0x11a47,0x11a47);
    (0x11a51,0x11a56); (0x11a59,0x11a5b); (0x11a8a,0x11a96); (0x11a98,0x11a99); (0x11c30,0x11c36); (0x11c38,0x11c3d);
    (0x11c3f,0x11c3f); (0x11c92,0x11ca7); (0x11caa,0x11cb0); (0x11cb2,0x11cb3); (0x11cb5,0x11cb6); (0x11d31,0x11d36);
    (0x11d3a,0x11d3a); (0x11d3c,0x11d3d); (0x11d3f,0x11d45); (0x11d47,0x11d47); (0x11d90,0x11d91); (0x11d95,0x11d95);
    (0x11d97,0x11d97); (0x11ef3,0x11ef4); (0x11f00,0x11f01); (0x11f36,0x11f3a); (0x11f40,0x11f40); (0x11f42,0x11f42);
    (0x13430,0x13440); (0x13447,0x13455); (0x16af0,0x16af4); (0x16b30,0x16b36); (0x16b40,0x16b43); (0x16f4f,0x16f4f);
    (0x16f8f,0x16f9f); (0x16fe0,0x16fe1); (0x16fe3,0x16fe4); (0x1aff0,0x1aff3); (0x1aff5,0x1affb); (0x1affd,0x1affe);
    (0x1bc9d,0x1bc9e); (0x1bca0,0x1bca3); (0x1cf00,0x1cf2d); (0x1cf30,0x1cf46); (0x1d167,0x1d169); (0x1d173,0x1d182);
    (0x1d185,0x1d18b); (0x1d1aa,0x1d1ad); (0x1d242,0x1d244); (0x1da00,0x1da36); (0x1da3b,0x1da6c); (0x1da75,0x1da75);
    (0x1da84,0x1da84); (0x1da9b,0x1da9f); (0x1daa1,0x1daaf); (0x1e000,0x1e006); (0x1e008,0x1e018); (0x1e01b,0x1e021);
    (0x1e023,0x1e024); (0x1e026,0x1e02a); (0x1e030,0x1e06d); (0x1e08f,0x1e08f); (0x1e130,0x1e13d); (0x1e2ae,0x1e2ae);
    (0x1e2ec,0x1e2ef); (0x1e4eb,0x1e4ef); (0x1e8d0,0x1e8d6); (0x1e944,0x1e94b); (0xe0001,0xe0001); (0xe0020,0xe007f);
    (0xe0100,0xe01ef);
  |]

let in_ranges ranges cp =
  let rec find lo hi =
    if lo > hi then false
    else begin
      let mid = (lo + hi) / 2 in
      let first, last = ranges.(mid) in
      if cp < first then find lo (mid - 1)
      else if cp > last then find (mid + 1) hi
      else true
    end
  in
  find 0 (Array.length ranges - 1)

let is_cased_cp cp = in_ranges cased_ranges cp

let is_case_ignorable_cp cp = in_ranges case_ignorable_ranges cp

let lowercase_cps cps =
  if not (List.mem 0x3A3 cps) then List.concat_map lowercase_cp cps
  else begin
    let arr = Array.of_list cps in
    let count = Array.length arr in
    let cased_before index =
      let rec go at =
        if at < 0 then false
        else if is_case_ignorable_cp arr.(at) then go (at - 1)
        else is_cased_cp arr.(at)
      in
      go (index - 1)
    in
    let cased_after index =
      let rec go at =
        if at >= count then false
        else if is_case_ignorable_cp arr.(at) then go (at + 1)
        else is_cased_cp arr.(at)
      in
      go (index + 1)
    in
    List.concat
      (List.mapi
         (fun index cp ->
           if cp = 0x3A3 && cased_before index
              && not (cased_after index)
           then [ 0x3C2 ]
           else lowercase_cp cp)
         cps)
  end

(* Rust char::to_uppercase, for dialogs/model.rs modality: the
   full mappings that expand or have no lowercase counterpart,
   else the smallest code point whose lowercase is this one
   (so the digraphs take their all-caps form, not titlecase). *)
let uppercase_cp cp =
  match cp with
  | 0xDF -> [ 0x53; 0x53 ] (* sharp s -> SS *)
  | 0x3C2 -> [ 0x3A3 ] (* final sigma *)
  | 0xB5 -> [ 0x39C ] (* micro sign -> Mu *)
  | 0x17F -> [ 0x53 ] (* long s *)
  | 0x131 -> [ 0x49 ] (* dotless i *)
  | 0x1F0 -> [ 0x4A; 0x30C ] (* j with caron *)
  | 0x345 -> [ 0x399 ] (* ypogegrammeni *)
  | 0x390 -> [ 0x3AA; 0x301; 0x399 ]
  | 0x3B0 -> [ 0x3AB; 0x301; 0x3A5 ]
  | 0x587 -> [ 0x535; 0x552 ] (* Armenian ech-yiwn *)
  | 0x149 -> [ 0x2BC; 0x4E ] (* n preceded by apostrophe *)
  | 0x1E9B -> [ 0x1E60 ] (* long s with dot above *)
  | 0xFB00 -> [ 0x46; 0x46 ]
  | 0xFB01 -> [ 0x46; 0x49 ]
  | 0xFB02 -> [ 0x46; 0x4C ]
  | 0xFB03 -> [ 0x46; 0x46; 0x49 ]
  | 0xFB04 -> [ 0x46; 0x46; 0x4C ]
  | 0xFB05 | 0xFB06 -> [ 0x53; 0x54 ]
  | _ ->
      let best = ref None in
      Array.iter
        (fun (first, last, delta, step) ->
          let source = cp - delta in
          if
            source >= first && source <= last
            && (source - first) mod step = 0
          then
            match !best with
            | Some kept when kept <= source -> ()
            | _ -> best := Some source)
        lowercase_ranges;
      (match !best with Some source -> [ source ] | None -> [ cp ])

let remove_accents s =
  if String.for_all (fun c -> Char.code c < 0x80) s then s
  else begin
    let buf = Buffer.create (String.length s) in
    List.iter
      (fun cp ->
        let rec find lo hi =
          if lo > hi then None
          else
            let mid = (lo + hi) / 2 in
            let key, value = Fuzzy_accents.fold.(mid) in
            if cp = key then Some value
            else if cp < key then find lo (mid - 1)
            else find (mid + 1) hi
        in
        match find 0 (Array.length Fuzzy_accents.fold - 1) with
        | Some folded -> Buffer.add_string buf folded
        | None -> encode_cp buf cp)
      (codepoints s);
    Buffer.contents buf
  end

let utf16_units cps =
  let units = ref [] in
  List.iter
    (fun cp ->
      if cp < 0x10000 then units := cp :: !units
      else begin
        let v = cp - 0x10000 in
        units := (0xDC00 lor (v land 0x3FF)) :: (0xD800 lor (v lsr 10)) :: !units
      end)
    cps;
  Array.of_list (List.rev !units)

let lower_units text =
  (* ui/fuzzy.rs lower_info: remove_accents(text).to_lowercase(),
     a whole-string lowercase, final sigma included *)
  remove_accents text |> codepoints |> lowercase_cps |> utf16_units

let lower_info text =
  let lower = lower_units text in
  let bitflags = ref 0 in
  let space = ref false in
  Array.iter
    (fun code ->
      if code = 32 then space := true
      else begin
        let bit =
          if code >= 97 && code <= 122 then code - 97
          else if code >= 48 && code <= 57 then 26
          else if code <= 127 then 30
          else 31
        in
        bitflags := !bitflags lor (1 lsl bit)
      end)
    lower;
  (lower, !bitflags, !space)

type search = {
  lower : int array;
  bitflags : int;
  contains_space : bool;
  spaces : search list;
}

type prepared = { lower : int array; bitflags : int; next : int array }

let trim_js s =
  let cps = codepoints s in
  let rec drop = function
    | cp :: rest when is_js_whitespace cp -> drop rest
    | rest -> rest
  in
  let kept = drop cps |> List.rev |> drop |> List.rev in
  let buf = Buffer.create (String.length s) in
  List.iter (encode_cp buf) kept;
  Buffer.contents buf

(* JS s.replace(/\s+/g, " "): every run of JS whitespace becomes
   one space, leading/trailing runs included. *)
let collapse_js_whitespace s =
  let buf = Buffer.create (String.length s) in
  let in_run = ref false in
  List.iter
    (fun cp ->
      if is_js_whitespace cp then begin
        if not !in_run then Buffer.add_char buf ' ';
        in_run := true
      end
      else begin
        encode_cp buf cp;
        in_run := false
      end)
    (codepoints s);
  Buffer.contents buf

(* Rust char::is_whitespace (the Unicode White_Space property):
   JS whitespace except U+FEFF, plus U+0085. The cli-rs dialogs
   trim and split with it (str::trim / split_whitespace). *)
let is_rust_whitespace cp =
  (cp >= 0x09 && cp <= 0x0D)
  || cp = 0x20 || cp = 0x85 || cp = 0xA0 || cp = 0x1680
  || (cp >= 0x2000 && cp <= 0x200A)
  || cp = 0x2028 || cp = 0x2029 || cp = 0x202F || cp = 0x205F
  || cp = 0x3000

let trim_rust s =
  let cps = codepoints s in
  let rec drop = function
    | cp :: rest when is_rust_whitespace cp -> drop rest
    | rest -> rest
  in
  let kept = drop cps |> List.rev |> drop |> List.rev in
  let buf = Buffer.create (String.length s) in
  List.iter (encode_cp buf) kept;
  Buffer.contents buf

let split_rust_whitespace s =
  let buf = Buffer.create 16 in
  let words = ref [] in
  let flush () =
    if Buffer.length buf > 0 then begin
      words := Buffer.contents buf :: !words;
      Buffer.clear buf
    end
  in
  List.iter
    (fun cp -> if is_rust_whitespace cp then flush () else encode_cp buf cp)
    (codepoints s);
  flush ();
  List.rev !words

let split_js_whitespace s =
  let buf = Buffer.create 16 in
  let words = ref [] in
  let flush () =
    if Buffer.length buf > 0 then begin
      words := Buffer.contents buf :: !words;
      Buffer.clear buf
    end
  in
  List.iter
    (fun cp -> if is_js_whitespace cp then flush () else encode_cp buf cp)
    (codepoints s);
  flush ();
  List.rev !words

let prepare_search text : search =
  let text = trim_js text in
  let lower, bitflags, contains_space = lower_info text in
  let spaces =
    if not contains_space then []
    else begin
      let seen = ref [] in
      split_js_whitespace text
      |> List.filter_map (fun word ->
             if word = "" || List.mem word !seen then None
             else begin
               seen := word :: !seen;
               Some
                 {
                   lower = lower_units word;
                   bitflags = 0;
                   contains_space = false;
                   spaces = [];
                 }
             end)
    end
  in
  { lower; bitflags; contains_space; spaces }

let next_beginnings target =
  let codes = remove_accents target |> codepoints |> utf16_units in
  let beginnings = ref [] in
  let was_upper = ref false in
  let was_alnum = ref false in
  Array.iteri
    (fun i code ->
      let upper = code >= 65 && code <= 90 in
      let alnum =
        upper || (code >= 97 && code <= 122) || (code >= 48 && code <= 57)
      in
      if (upper && not !was_upper) || (not !was_alnum) || not alnum then
        beginnings := i :: !beginnings;
      was_upper := upper;
      was_alnum := alnum)
    codes;
  let beginnings = Array.of_list (List.rev !beginnings) in
  let len = Array.length codes in
  let next = Array.make len 0 in
  let last_i = ref 0 in
  let last () =
    if !last_i < Array.length beginnings then Some beginnings.(!last_i)
    else None
  in
  (* fuzzysort: last starts at beginnings[0], last_i at 0, and the
     first slot already advances past it. *)
  let current = ref (last ()) in
  for i = 0 to len - 1 do
    match !current with
    | Some l when l > i -> next.(i) <- l
    | _ ->
        incr last_i;
        current := last ();
        next.(i) <- Option.value !current ~default:len
  done;
  next

let prepare target =
  let lower, bitflags, _ = lower_info target in
  { lower; bitflags; next = next_beginnings target }

(* Prepared-target cache for [go]: a dialog filter re-scores
   the same option titles on every keystroke, and preparing
   (decode/lowercase/accent-fold/next-beginnings) each title
   again dominated that cost on large lists (13.5k git
   entries). Prepared values are read-only in the algorithm
   (the spaces path copies [next] before mutating), so
   sharing them is safe. Bounded: the whole cache drops
   when it grows past the cap instead of retaining every
   title ever scored. *)
let prepare_cache : (string, prepared) Hashtbl.t = Hashtbl.create 1024

let prepare_cached target =
  match Hashtbl.find_opt prepare_cache target with
  | Some prepared -> prepared
  | None ->
      if Hashtbl.length prepare_cache >= 32768 then
        Hashtbl.clear prepare_cache;
      let prepared = prepare target in
      Hashtbl.replace prepare_cache target prepared;
      prepared

let find_sub haystack needle from =
  let h = Array.length haystack and n = Array.length needle in
  if n = 0 then Some (min from h)
  else begin
    let rec go i =
      if i > h - n then None
      else begin
        let rec eq j = j = n || (haystack.(i + j) = needle.(j) && eq (j + 1)) in
        if eq 0 then Some i else go (i + 1)
      end
    in
    go from
  end

(* algorithm: score of one search against one target, plus the match
   indexes it scored. *)
let single search codes next =
  let search_len = Array.length search in
  let target_len = Array.length codes in
  if search_len = 0 || target_len = 0 then None
  else begin
    let simple = Array.make search_len 0 in
    let rec scan search_i target_i =
      if target_i >= target_len then false
      else if search.(search_i) = codes.(target_i) then begin
        simple.(search_i) <- target_i;
        if search_i + 1 = search_len then true
        else scan (search_i + 1) (target_i + 1)
      end
      else scan search_i (target_i + 1)
    in
    if not (scan 0 0) then None
    else begin
      let strict = Array.make search_len 0 in
      let success = ref false in
      let search_i = ref 0 in
      let target_i = ref (if simple.(0) = 0 then 0 else next.(simple.(0) - 1)) in
      let backtracks = ref 0 in
      if !target_i <> target_len then begin
        let stop = ref false in
        while not !stop do
          if !target_i >= target_len then begin
            if !search_i = 0 then stop := true
            else begin
              incr backtracks;
              if !backtracks > 200 then stop := true
              else begin
                decr search_i;
                target_i := next.(strict.(!search_i))
              end
            end
          end
          else if search.(!search_i) = codes.(!target_i) then begin
            strict.(!search_i) <- !target_i;
            incr search_i;
            if !search_i = search_len then begin
              success := true;
              stop := true
            end
            else incr target_i
          end
          else target_i := next.(!target_i)
        done
      end;
      let substring =
        ref (if search_len <= 1 then None else find_sub codes search simple.(0))
      in
      let substring_beginning =
        ref
          (match !substring with
           | Some i -> i = 0 || next.(i - 1) = i
           | None -> false)
      in
      (match !substring with
       | Some found when not !substring_beginning ->
           let i = ref 0 in
           let searching = ref true in
           while !searching && !i < Array.length next do
             if
               !i > found
               && (let rec eq s =
                     s = search_len
                     || (!i + s < target_len
                         && codes.(!i + s) = search.(s)
                         && eq (s + 1))
                   in
                   eq 0)
             then begin
               substring := Some !i;
               substring_beginning := true;
               searching := false
             end
             else i := next.(!i)
           done
       | _ -> ());
      let is_substring = Option.is_some !substring in
      let score_of matches =
        let score = ref 0.0 in
        let groups = ref 0.0 in
        for i = 1 to search_len - 1 do
          if matches.(i) - matches.(i - 1) <> 1 then begin
            score := !score -. float_of_int matches.(i);
            groups := !groups +. 1.0
          end
        done;
        let unmatched =
          float_of_int (matches.(search_len - 1) - matches.(0) - (search_len - 1))
        in
        score := !score -. ((12.0 +. unmatched) *. !groups);
        if matches.(0) <> 0 then
          score := !score -. (float_of_int (matches.(0) * matches.(0)) *. 0.2);
        if not !success then score := !score *. 1000.0
        else begin
          let unique = ref 1 in
          let i = ref next.(0) in
          while !i < target_len do
            incr unique;
            i := next.(!i)
          done;
          if !unique > 24 then
            score := !score *. (float_of_int (!unique - 24) *. 10.0)
        end;
        let longer = float_of_int (target_len - search_len) /. 2.0 in
        score := !score -. longer;
        let bonus = 1.0 +. float_of_int (search_len * search_len) in
        if is_substring then score := !score /. bonus;
        if !substring_beginning then score := !score /. bonus;
        !score -. longer
      in
      let best =
        match (!success, !substring) with
        | false, Some start -> Array.init search_len (fun i -> start + i)
        | false, None -> simple
        | true, Some start when !substring_beginning ->
            Array.init search_len (fun i -> start + i)
        | true, _ -> strict
      in
      Some (score_of best, best)
    end
  end

(* algorithmSpaces; only the score is kept. *)
let spaces (search : search) (target : prepared) partial_match partial =
  let count = List.length search.spaces in
  let moved = ref None in
  let score = ref 0.0 in
  let first_seen = ref 0 in
  let any = ref false in
  let failed = ref false in
  List.iteri
    (fun i (word : search) ->
      if not !failed then begin
        partial.(i) <- neg;
        let next =
          match !moved with Some m -> m | None -> target.next
        in
        match single word.lower target.lower next with
        | None -> if not partial_match then failed := true
        | Some (result, indexes) ->
            any := true;
            if
              i <> count - 1
              && (let rec consecutive j =
                    j >= Array.length indexes
                    || (indexes.(j) - indexes.(j - 1) = 1 && consecutive (j + 1))
                  in
                  consecutive 1)
            then begin
              let beginning = indexes.(Array.length indexes - 1) + 1 in
              let m =
                match !moved with
                | Some m -> m
                | None ->
                    let m = Array.copy target.next in
                    moved := Some m;
                    m
              in
              let replace = m.(beginning - 1) in
              let at = ref (beginning - 1) in
              while !at >= 0 && m.(!at) = replace do
                m.(!at) <- beginning;
                decr at
              done
            end;
            score := !score +. (result /. float_of_int count);
            partial.(i) <- result /. float_of_int count;
            if indexes.(0) < !first_seen then
              score :=
                !score -. (float_of_int (!first_seen - indexes.(0)) *. 2.0);
            first_seen := indexes.(0)
      end)
    search.spaces;
  if !failed then None
  else if partial_match && not !any then None
  else
    match single search.lower target.lower target.next with
    | Some (whole, _) when whole > !score ->
        if partial_match then
          Array.iteri
            (fun i _ -> partial.(i) <- whole /. float_of_int count)
            partial;
        Some whole
    | _ -> Some !score

let algorithm (search : search) target allow_spaces partial_match partial =
  if (not allow_spaces) && search.contains_space then
    spaces search target partial_match partial
  else
    match single search.lower target.lower target.next with
    | Some (score, _) -> Some score
    | None -> None

let normalize score =
  if score = neg then 0.0
  else if score > 1.0 then score
  else Float.exp ((((-.score +. 1.0) ** 0.04307) -. 1.0) *. -2.0)

let denormalize score =
  if score = 0.0 then neg
  else if score > 1.0 then score
  else 1.0 -. (((log score /. -2.0) +. 1.0) ** (1.0 /. 0.04307))

(* fastpriorityqueue as fuzzysort hacks it: a min-heap on the score,
   polled in this exact order, ties included. *)
type heap = { mutable items : (float * int) array; mutable len : int }

let heap_create () = { items = Array.make 16 (0.0, 0); len = 0 }

let heap_sift heap =
  let o = heap.len in
  let a = ref 0 in
  let v = heap.items.(0) in
  let c = ref 1 in
  while !c < o do
    let s = !c + 1 in
    a := !c;
    if s < o && fst heap.items.(s) < fst heap.items.(!c) then a := s;
    heap.items.((!a - 1) lsr 1) <- heap.items.(!a);
    c := 1 + (!a lsl 1)
  done;
  let rec up () =
    if !a > 0 then begin
      let f = (!a - 1) lsr 1 in
      if fst v < fst heap.items.(f) then begin
        heap.items.(!a) <- heap.items.(f);
        a := f;
        up ()
      end
    end
  in
  up ();
  heap.items.(!a) <- v

let heap_add heap item =
  if Array.length heap.items <= heap.len then begin
    let grown = Array.make (max 16 (2 * Array.length heap.items)) (0.0, 0) in
    Array.blit heap.items 0 grown 0 heap.len;
    heap.items <- grown
  end;
  let a = ref heap.len in
  heap.len <- heap.len + 1;
  let rec up () =
    if !a > 0 then begin
      let parent = (!a - 1) lsr 1 in
      if fst item < fst heap.items.(parent) then begin
        heap.items.(!a) <- heap.items.(parent);
        a := parent;
        up ()
      end
    end
  in
  up ();
  heap.items.(!a) <- item

let heap_poll heap =
  if heap.len = 0 then None
  else begin
    let top = heap.items.(0) in
    heap.len <- heap.len - 1;
    heap.items.(0) <- heap.items.(heap.len);
    heap_sift heap;
    Some top
  end

(* fuzzysort.go: [keys] gives each target's searchable strings
   (empty/missing keys match nothing), [score_fn] receives the
   per-key normalized scores, fuzzysort's own normalized score for
   the target (best key, with a bonus for matching several), and
   the target index. Returns matching indexes, best first. *)
let go ?(threshold = 0.0) ?(limit = max_int) ~keys ~score_fn search targets =
  if search = "" then []
  else begin
    let search = prepare_search search in
    let threshold = denormalize threshold in
    let heap = heap_create () in
    let partial = Array.make (List.length search.spaces) neg in
    let best = Array.make (List.length search.spaces) neg in
    List.iteri
      (fun index target ->
        let prepared =
          keys target
          |> List.map (function
               | Some key when key <> "" -> Some (prepare_cached key)
               | _ -> None)
        in
        let bitflags =
          List.fold_left
            (fun flags -> function
              | Some (p : prepared) -> flags lor p.bitflags
              | None -> flags)
            0 prepared
        in
        if search.bitflags land bitflags = search.bitflags then begin
          Array.fill best 0 (Array.length best) neg;
          let results = Array.make (List.length prepared) neg in
          List.iteri
            (fun key target ->
              match target with
              | None -> ()
              | Some target -> (
                  match
                    algorithm search target false search.contains_space partial
                  with
                  | None -> ()
                  | Some result ->
                      results.(key) <- result;
                      if search.contains_space then
                        for i = 0 to Array.length best - 1 do
                          if partial.(i) > -1000.0 && best.(i) > neg then begin
                            let tmp = (best.(i) +. partial.(i)) /. 4.0 in
                            if tmp > best.(i) then best.(i) <- tmp
                          end;
                          if partial.(i) > best.(i) then best.(i) <- partial.(i)
                        done))
            prepared;
          let matched =
            if search.contains_space then
              not (Array.exists (fun s -> s = neg) best)
            else not (Array.for_all (fun s -> s = neg) results)
          in
          if matched then begin
            let combined =
              if search.contains_space then
                Array.fold_left ( +. ) 0.0 best
              else
                Array.fold_left
                  (fun combined result ->
                    let bonus =
                      if result > -1000.0 && combined > neg then
                        max ((combined +. result) /. 4.0) combined
                      else combined
                    in
                    max bonus result)
                  neg results
            in
            let normalized = Array.map normalize results in
            let total =
              score_fn (Array.to_list normalized) (normalize combined) index
            in
            if total <> 0.0 && not (Float.is_nan total) then begin
              let total = denormalize total in
              if total >= threshold then begin
                if heap.len < limit then heap_add heap (total, index)
                else if limit > 0 && total > fst heap.items.(0) then begin
                  heap.items.(0) <- (total, index);
                  heap_sift heap
                end
              end
            end
          end
        end)
      targets;
    let out = Array.make heap.len 0 in
    for slot = Array.length out - 1 downto 0 do
      match heap_poll heap with
      | Some (_, index) -> out.(slot) <- index
      | None -> ()
    done;
    Array.to_list out
  end

(* fuzzysort.single: normalized score of one search in one target. *)
let single_score search target =
  if search = "" || target = "" then None
  else begin
    let search = prepare_search search in
    let partial = Array.make (List.length search.spaces) neg in
    match algorithm search (prepare target) false false partial with
    | Some score -> Some (normalize score)
    | None -> None
  end

(* a.localeCompare(b) for the root locale, as Bun's ICU orders
   ASCII: punctuation and symbols first in ICU's order, then
   digits, then letters without regard to case; ties go to
   lowercase first, then to code points. Other characters sort
   after letters by code point. Transcribed from
   packages/cli-rs/crates/api-types/src/js.rs locale_compare. *)
let locale_symbols = " _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$"

let locale_primary cp =
  let rec find i =
    if i >= String.length locale_symbols then None
    else if Char.code locale_symbols.[i] = cp then Some i
    else find (i + 1)
  in
  match find 0 with
  | Some index -> (0, index)
  | None ->
      if cp >= 0x30 && cp <= 0x39 then (1, cp)
      else if cp >= 0x41 && cp <= 0x5A then (2, cp + 32)
      else if cp >= 0x61 && cp <= 0x7A then (2, cp)
      else (3, cp)

let is_uppercase_cp cp =
  (cp >= 0x41 && cp <= 0x5A)
  || (cp >= 0xC0 && cp <= 0xDE && cp <> 0xD7)
  || (cp >= 0x391 && cp <= 0x3AB && cp <> 0x3A2)
  || (cp >= 0x410 && cp <= 0x42F)

let rec compare_lists compare a b =
  match (a, b) with
  | [], [] -> 0
  | [], _ -> -1
  | _, [] -> 1
  | x :: xs, y :: ys ->
      let c = compare x y in
      if c <> 0 then c else compare_lists compare xs ys

(* Precomputed locale_compare key: sorting a 10k+ file diff list
   with locale_compare re-decoded both paths on every comparison.
   Same ordering, decoded once per row. *)
type locale_key = string * string * string

let locale_key s =
  let cps = codepoints s in
  let primary = Buffer.create (List.length cps * 4) in
  let case = Buffer.create (List.length cps) in
  List.iter
    (fun cp ->
      let cls, value = locale_primary cp in
      Buffer.add_char primary (Char.chr cls);
      Buffer.add_char primary (Char.chr ((value lsr 16) land 0xFF));
      Buffer.add_char primary (Char.chr ((value lsr 8) land 0xFF));
      Buffer.add_char primary (Char.chr (value land 0xFF));
      Buffer.add_char case (if is_uppercase_cp cp then '\001' else '\000'))
    cps;
  (Buffer.contents primary, Buffer.contents case, s)

let compare_locale_key (a_primary, a_case, a) (b_primary, b_case, b) =
  let primary = String.compare a_primary b_primary in
  if primary <> 0 then primary
  else begin
    let case = String.compare a_case b_case in
    if case <> 0 then case else String.compare a b
  end

let locale_compare a b = compare_locale_key (locale_key a) (locale_key b)

(* Rust str::to_lowercase, via lowercase_cp, with the
   context-sensitive final sigma *)
let lowercase_string s =
  let buf = Buffer.create (String.length s) in
  s |> codepoints |> lowercase_cps |> List.iter (encode_cp buf);
  Buffer.contents buf

(* dialogs/theme_list.rs + dialogs/settings.rs values(): theme
   names sort_by_key(|name| name.to_lowercase()) -- a stable
   sort on the lowercased name, so "a-b" precedes "a_b" and
   equal-fold names keep registry order (not localeCompare). *)
let sort_lowercase names =
  List.stable_sort
    (fun a b -> String.compare (lowercase_string a) (lowercase_string b))
    names

(* localeCompare with sensitivity "base": only base letters count,
   case and accents ignored. *)
let locale_compare_base a b =
  let fold s =
    remove_accents s |> codepoints |> List.concat_map lowercase_cp
    |> List.map locale_primary
  in
  compare_lists
    (fun (a1, a2) (b1, b2) ->
      let c = compare a1 b1 in
      if c <> 0 then c else compare a2 b2)
    (fold a) (fold b)

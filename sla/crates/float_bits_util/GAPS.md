# float_bits_util GAPS

- P2-float_bits_util-1 (face148 volume convergence, parent
  ba147a7; xiaomao DM 79764): shared fb_scale_pow2 exact
  power-of-two scaling loop in src (subnormal + normal
  paths), harness fb_lit/fb_cat/fb_cat_lit/fb_num/
  fb_push_u8 helpers (lit/idx_str dropped). Signatures of
  f64_to_bits/f64_from_bits unchanged (many importing
  crates); str_util stays test-only dep. Runner
  toolchain/test_sla paths modernized, ocamlrun var,
  ORACLE_ONLY added. Trial fb_sign_bit/fb_hex_digit
  helpers raised volume (+10 lines), reverted.
  dump-sa float_bits_harness 1121 -> 1033 lines
  (-7.8%, 33914 -> 30933 B, -8.8%), peak f64_from_bits
  219 -> 173, over5000=0.
  Oracle 20 lines sha256 a0c57454 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 20/20
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

# filename_util GAPS

- P2-filename_util-1 (face147 volume convergence, parent
  7ba237c; xiaomao DM 79722): shared fn_lit/fn_cat/
  fn_cat_lit/fn_lit_cat/fn_push_u8/fn_push_str/fn_esc
  helpers in src reused by harness (harness esc/lit
  dropped, esc moved to src). Signatures of
  filename_concat/filename_dirname/str_split_on_char
  unchanged (many importing crates). Runner
  toolchain/test_sla paths modernized, ocamlrun var,
  ORACLE_ONLY added.
  dump-sa filename_util_harness 1907 -> 1249 lines
  (-34.5%, 61473 -> 39951 B, -35.0%), peak esc 756 ->
  str_from_vec 131, over5000=0.
  Oracle 31 lines sha256 b42759f1 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 31/31
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

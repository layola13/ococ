# file_mutation GAPS

- P2-file_mutation-1 (face140 volume convergence, parent
  151ead6): shared fm_lit/fm_cat/fm_cat_lit/fm_lit_cat/
  fm_eq_lit/fm_push_str/fm_push_u8/fm_push_entry/fm_esc
  helpers in src reused by harness (harness lit/esc
  dropped). Runner toolchain/test_sla paths modernized,
  ocamlrun oracle, ORACLE_ONLY added.
  dump-sa file_mutation_harness 5971 -> 4868 lines
  (-18.5%, 201400 -> 163526 B, -18.8%), peak esc 756 ->
  file_mutation_release 525, over5000=0.
  Oracle 17 lines sha256 1827380e double-run identical,
  interp diff runner PASS 0 diff, JS jitless 17/17
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

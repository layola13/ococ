# provider_packages GAPS

- P2-provider_packages-1 (face141 volume convergence, parent
  330b67f): shared pp_lit/pp_cat/pp_cat_lit/pp_lit_cat/
  pp_eq_lit/pp_push_str/pp_push_i64/pp_push_entry/
  pp_push_alias helpers in src reused by harness (harness
  lit dropped). Runner toolchain/test_sla paths modernized,
  ORACLE_ONLY added.
  dump-sa provider_packages_harness 5216 -> 4168 lines
  (-20.1%, 182585 -> 145935 B, -20.1%), peak main 978 ->
  pp_db 544, over5000=0.
  Oracle 281 lines sha256 3a18fbda double-run identical,
  interp diff runner PASS 0 diff, JS jitless 281/281
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface and
  the generated data literals, untouched. No semantic
  change; WIP, native rerun pending.

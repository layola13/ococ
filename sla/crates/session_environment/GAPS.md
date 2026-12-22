# session_environment GAPS

- P2-session_environment-1 (face143 volume convergence, parent
  9fbc735; confirmed Sunny's per xiaomao DM 79553): shared
  senv_lit/senv_cat/senv_cat_lit/senv_lit_cat/senv_push_u8/
  senv_push_pair/senv_vec_pair/senv_esc helpers in src reused
  by harness (harness lit/esc/push_pair dropped, esc moved
  into src). Runner toolchain/test_sla paths modernized,
  ocamlrun var, ORACLE_ONLY added.
  dump-sa session_environment_harness 3871 -> 3012 lines
  (-22.2%, 126313 -> 97646 B, -22.7%), peak esc 756 ->
  senv_push_pair 236, over5000=0.
  Oracle 25 lines sha256 0cefbd7b double-run identical,
  interp diff runner PASS 0 diff, JS jitless 25/25
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

# git_executable GAPS

- P2-git_executable-1 (face136 volume convergence, parent
  76cb4d7): shared git_lit/git_cat/git_cat_lit/git_push_str/
  git_eq_lit/git_bracket/git_singleton helpers in src reused
  by harness; git_candidate shared by first_candidate and
  darwin host loop; harness line2 shared printer. Runner
  toolchain/test_sla paths modernized, oracle via ocamlrun,
  ORACLE_ONLY added.
  dump-sa 6625 -> 5628 lines (-15.0%, 223358 -> 188567 B,
  -15.6%), peak run_resolve 692 -> 383, over5000=0.
  Oracle 114 lines sha256 45804fd3 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 114/114
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

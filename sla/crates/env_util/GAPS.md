# env_util GAPS

- P2-env_util-1 (face146 volume convergence, parent 6c311a7;
  xiaomao DM 79698): shared env_lit/env_cat/env_cat_lit/
  env_lit_cat/env_push_u8/env_push_pair/env_esc helpers in
  src reused by harness (harness esc/lit dropped, esc moved
  to src; assoc/sys cases share print_case). Signatures of
  env_assoc_opt/sys_getenv_opt/env_pair unchanged (many
  importing crates). Runner toolchain/test_sla paths
  modernized, ocamlrun var, ORACLE_ONLY added.
  dump-sa env_util_harness 2204 -> 1268 lines (-42.5%,
  70545 -> 39918 B, -43.4%), peak esc 756 ->
  env_assoc_opt 142, over5000=0.
  Oracle 8 lines sha256 2afb7e54 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 8/8
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

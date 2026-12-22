
- P2-debug_log-1 (face134 volume convergence, parent 2c67710):
  shared dl_cat/dl_cat_lit/dl_eq_lit/dl_push_u8/dl_push_line/
  dl_push_lit helpers; dl_table_contains for env-enabled and
  level lists; dl_table_prefix_match for redact prefix (9) and
  key (10) tables, first-match order preserved;
  dl_push_range/dl_push_str now take &Vec<u8> in place instead
  of by-value Vec threading. Runner toolchain/test_sla paths
  modernized (oracle via ocamlrun unchanged). dump-sa
  7575 -> 5164 lines (-31.8%, 258284 -> 176175 B), peak
  dl_init_decision 1107 -> 858, over5000=0. Oracle 82 lines
  sha256 5a879a16 double-run identical, JS jitless 82/82
  byte-identical to oracle and to pre-transform JS. No
  semantic change; WIP, native rerun pending.

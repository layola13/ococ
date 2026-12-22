# command_service GAPS

- P2-command_service-1 (face138 volume convergence, parent
  639036b): shared cs_lit/cs_cat/cs_cat_lit/cs_lit_cat/
  cs_eq_lit/cs_eq/cs_push_str/cs_push_u8/cs_push_def/
  cs_push_info/cs_esc helpers in src reused by harness (esc
  moved from harness into src, unused harness num dropped);
  command_service_has deduped onto command_service_find_index.
  Runner toolchain/test_sla paths modernized, oracle via
  ocamlrun, ORACLE_ONLY added.
  dump-sa command_service_harness 6198 -> 5387 lines (-13.1%,
  205064 -> 178542 B, -12.9%), peak esc 756 ->
  command_service_execute_with_callback_result 377,
  over5000=0.
  Oracle 8 lines sha256 1b471160 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 8/8
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

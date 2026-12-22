# tool_model_policy GAPS

- P2-tool_model_policy-1 (face145 volume convergence, parent
  3e6bd9c; muse group assignment relay 79672): shared
  pol_lit/pol_cat/pol_cat_lit/pol_num/pol_push_u8/
  pol_push_str/pol_eq helpers in src reused by harness
  (harness lit dropped); policy_add changed to &Vec<Str>
  in-place (was value-threaded Vec<Str> copy per call).
  Runner toolchain/test_sla paths modernized, ocamlrun
  var, ORACLE_ONLY added.
  dump-sa tool_model_policy_harness 3282 -> 2778 lines
  (-15.4%, 107209 -> 89611 B, -16.4%), peak
  policy_model_tools 601 -> 279, over5000=0.
  Oracle 28 lines sha256 4cf9854e double-run identical,
  interp diff runner PASS 0 diff, JS jitless 28/28
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface
  plus harness case tables, untouched. No semantic
  change; WIP, native rerun pending.

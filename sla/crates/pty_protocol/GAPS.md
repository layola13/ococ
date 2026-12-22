# pty_protocol GAPS

- P2-pty_protocol-1 (face144 volume convergence, parent
  0667f90; reassigned Sunny's per xiaomao DM 79578,
  plugin_ocaml yielded to xiaohuoji): shared
  ptp_lit/ptp_cat/ptp_cat_lit/ptp_lit_cat/ptp_num/
  ptp_push_u8/ptp_push_str/ptp_esc helpers in src reused
  by harness (harness lit/num/esc dropped, esc moved
  into src). Runner toolchain/test_sla paths modernized,
  ocamlrun var, ORACLE_ONLY added.
  dump-sa pty_protocol_harness 3418 -> 2386 lines
  (-30.2%, 109320 -> 74725 B, -31.6%), peak esc 756 ->
  pty_valid_utf8 264, over5000=0.
  Oracle 30 lines sha256 e225a6a2 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 30/30
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

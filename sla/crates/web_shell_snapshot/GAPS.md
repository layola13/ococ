# web_shell_snapshot GAPS

- P2-web_shell_snapshot-1 (face149 volume convergence,
  parent 23966a5; xiaomao DM 79782): the 35 wss_chunk_*
  fns + 5 wss_group_* fns + str_cat chain collapse into
  one base64 literal returned directly by
  web_shell_snapshot_gzip_base64; payload bytes unchanged
  (3448 chars, sha256 of canonical output unchanged).
  Public signatures web_shell_snapshot_gzip_base64 /
  web_shell_snapshot_raw_length unchanged (openapi imports
  both); chunk/group fns were crate-internal. Runner
  toolchain/test_sla paths modernized, ocamlrun var,
  ORACLE_ONLY added. Trial harness wss_lit/wss_cat_lit/
  wss_num/wss_line helpers raised volume (+90 lines,
  545 -> 635), reverted; harness unchanged.
  dump-sa web_shell_snapshot_harness 1115 -> 545 lines
  (-51.1%, 37209 -> 19703 B, -47.0%), peak str_from_vec
  131 -> 131, over5000=0.
  Oracle 3 lines sha256 5d18904b double-run identical,
  interp diff runner PASS 0 diff, JS jitless 3/3
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface
  plus print helpers, untouched. No semantic change;
  WIP, native rerun pending.

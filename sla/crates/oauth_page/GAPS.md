# oauth_page GAPS

- P2-oauth_page-1 (face139 volume convergence, parent
  21c1f90): shared oa_lit/oa_cat/oa_cat_lit/oa_lit_cat/
  oa_push_u8 helpers in src reused by harness (harness lit
  dropped). Runner toolchain/test_sla paths modernized,
  ORACLE_ONLY added (oracle already via ocamlrun).
  dump-sa oauth_page_harness 6036 -> 3621 lines (-40.0%,
  216059 -> 133854 B, -38.1%), peak weird_text 1187 ->
  oauth_json_escape_string 464, over5000=0.
  Oracle 9 lines sha256 3367cbcb double-run identical,
  interp diff runner PASS 0 diff, JS jitless 9/9
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util surface,
  untouched. No semantic change; WIP, native rerun pending.

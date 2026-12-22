# keyed_mutex GAPS

- P2-keyed_mutex-1 (face150, stacked on 59a7fc6): shared
  km_lit/km_cat_lit/km_print_i64/km_print_bool helpers in src
  reused by the harness (local lit/p_bool/line2/lineb deleted),
  km_owner_none/km_owner_is shared owner-match, km_dec_users
  shared by release/cancel_waiter, harness cancel_case /
  acquire_release shared cases, acquire_step outcome constants
  inlined (0/1/2). dump-sa 2821 -> 2725 lines (88976 -> 85993 B,
  -3.4%/-3.4%), fn-size over5000=0, peak km_push_entry 311
  unchanged. Trials reverted and disclosed: parallel-array
  entries (2821 -> 3413, keyed_mutex_make 304 -> 697 from the
  7-Vec return copy), queues split out of KmEntry (2759 ->
  2833), harness step_outcome/begin_step helpers (2742 ->
  2755). Remaining volume is the wide KmEntry/KmCancel element
  copy floor (km_push_entry 311, keyed_mutex_make 304,
  keyed_mutex_acquire_step ~302) plus imported str_util;
  public signatures unchanged. Oracle 15 lines sha 1ba4163d
  double-run identical, interp diff PASS, JS node --jitless
  15/15 0 diff byte-identical to oracle and pre-change JS.
  WIP, not PASS: native rerun pending xiaomao/bear serial queue.

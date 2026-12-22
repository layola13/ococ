# location GAPS

- P2-location-1 (face135 volume convergence, parent 957a24b):
  shared loc_lit/loc_cat/loc_cat_lit/loc_push_u8 helpers in src
  reused by harness (39 cat/push sites); harness print_tagged
  shared by is_dir/decision/bind_remote cases. Runner
  toolchain/test_sla paths modernized, oracle via ocamlrun.
  dump-sa 6722 -> 6106 lines (-9.2%, 222978 -> 201934 B),
  peak esc 756 -> str_split_on_char 504, over5000=0.
  Oracle 18 lines sha256 7d862fd6 double-run identical,
  interp diff runner PASS 0 diff, JS jitless 18/18
  byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported fs_util/str_util
  surface, untouched. No semantic change; WIP, native
  rerun pending.

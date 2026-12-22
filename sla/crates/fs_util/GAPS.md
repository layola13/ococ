# fs_util GAPS

- P2-fs_util-1 (face137 volume convergence, parent 0a9916c):
  shared fs_lit/fs_cat/fs_cat_lit/fs_lit_cat/fs_eq_lit/fs_eq/
  fs_push_str/fs_push_u8/fs_esc helpers in src reused by both
  harnesses (esc moved from harnesses into src); fs_kind_is
  shared by fs_is_dir/fs_is_file. Both runners toolchain/
  test_sla paths modernized, oracle via ocamlrun, ORACLE_ONLY
  added (fsstat runner also FIXTURE_OUT for the JS leg).
  dump-sa fs_util_harness 6386 -> 5721 lines (-10.4%,
  211051 -> 188289 B, -10.8%), fsstat_harness 5410 -> 4773
  lines (-11.8%, 176417 -> 154500 B, -12.4%), peak esc 756 ->
  str_split_on_char 504, over5000=0 both.
  Oracle fs_util 27 lines sha256 4d2fd43e double-run identical,
  fsstat 9 lines sha256 ea14dcdd double-run identical, interp
  diff runners PASS 0 diff before/after, JS jitless 27/27 and
  9/9 byte-identical to oracle and to pre-transform JS.
  Remaining volume is mostly imported str_util/filename_util
  surface, untouched. No semantic change; WIP, native rerun
  pending.

# openapi_snapshot GAPS

- P2-openapi_snapshot-1 (face151): data face lives in
  `sla/crates/openapi/src/openapi_snapshot_face.sla` (shared with
  the openapi crate, which consumes
  `openapi_snapshot_gzip_base64()` / `openapi_snapshot_raw_length()`
  with unchanged signatures). Face121 regrouped chunks
  100 -> 1000 chars (714 -> 72 chunk fns); face151 collapsed the
  72 chunk fns + 9 group fns + str_cat chain into one 71340-char
  base64 literal returned directly (face149 method). Payload
  byte-identical: sha256 of base64 text
  84023a92b0294d22873ccca58a9fd2efa46a0ef76f12ff81d871665c37aaf14d
  before and after. dump-sa (this crate's harness)
  2097 -> 932 lines (135259 -> 98967 B, -55.6%/-26.8%),
  fn-size over5000 0 -> 0, peak main 252 unchanged. Oracle
  731 lines sha256 873af9bc double-run identical before/after;
  interp 731/731 0 diff byte-identical; JS node --jitless
  (--fn-size-error 5000) 731/731 0 diff byte-identical. Openapi
  crate harness dump-sa still succeeds after the change.
  Remaining volume is the payload literal itself plus imported
  str_util; no further convergence without changing the data
  representation. Native object-mode rerun pending
  (xiaomao/bear serial queue), WIP not PASS.

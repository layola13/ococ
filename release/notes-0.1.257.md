ococ 0.1.257 (linux-x64, GitHub Actions built)

- q85 cxu-web tokens/analytics pricing-context perf:
  per-aggregation pricing ctx + entry memoization,
  40k-seed median 103.6-110.8ms -> 6.5-11.3ms,
  output byte-identical; drag first-motion probe
  caliber pinned (par784)
- q86 serve experimental.artifacts get/update/delete
  project-domain filtering (cross-project rows are
  not reachable, par785)
- q87 serve experimental.artifacts.view
  project-domain filtering (par786)
- bench cxu-web harness: spawn the cxu plugin
  web-backend via a shared harness so serve-only
  bench scripts no longer get 401 on /api/*

Registration count 1379. project.list section
remains parked and excluded; fs containment
section excluded.

Residuals: serve semantics derived from clone text,
not dual-serve captured; clone 2.5.1 against
aligned 2.6.6; real-device/browser unverified.

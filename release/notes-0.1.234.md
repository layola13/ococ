ococ 0.1.234 (linux-x64, GitHub Actions built)

- cxu-web boot crash fix: copied cxu front-end bundle was built
  with esbuild classic JSX transform, emitting bare
  React.createElement in files that do not import React;
  browser showed "React is not defined" (UI-RENDER). Build now
  uses jsx: automatic (tsconfig react-jsx), assets rebuilt.
  Headless DOM boot renders root (Checking session) with no
  React error; remaining React.createElement occurrences are
  TypeScript worker message strings only.
- Includes serve query-decode parity since 0.1.233
  (session message list, experimental job list, fs.list).

Lite16/lite10 bumped to 0.1.234 (version only; lite content is the
0.1.214 sync).

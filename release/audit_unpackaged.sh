#!/bin/sh
# Audit commits that are on a head ref but not in the last release.
#
# Usage:
#   release/audit_unpackaged.sh <base-ref> [head-ref]
#
# Prints one line per unpackaged commit with a coarse class
# (user-visible / release-tooling / docs / mixed), the files it
# touched, and whether it carried test or bench changes. Then
# prints summary flags:
#   - VERSION-NOT-BUMPED when lib/cli.ml still carries the base
#     release version (next package would be mislabelled)
#   - NO-TEST for user-visible commits with no test/bench file
#   - CI-UNWIRED for bench/*_check.py added but not referenced
#     from .github/workflows/
# Exit status: 0 when the audit ran (flags are findings, not
# failures); 2 on usage / unknown ref. Pass --strict to exit 1
# when any flag is raised.
set -eu

strict=0
if [ "${1:-}" = "--strict" ]; then strict=1; shift; fi
base="${1:-}"
head="${2:-HEAD}"
if [ -z "$base" ]; then
  echo "usage: audit_unpackaged.sh [--strict] <base-ref> [head-ref]" >&2
  exit 2
fi
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || {
  echo "audit_unpackaged: unknown base ref: $base" >&2; exit 2; }
git rev-parse --verify --quiet "$head^{commit}" >/dev/null || {
  echo "audit_unpackaged: unknown head ref: $head" >&2; exit 2; }

flags=0
count=$(git rev-list --count "$base..$head")
echo "unpackaged: $count commit(s) in $base..$head"

for c in $(git rev-list --reverse "$base..$head"); do
  subject=$(git log -1 --format=%s "$c")
  files=$(git diff-tree --no-commit-id --name-only -r "$c")
  nfiles=$(printf '%s\n' "$files" | grep -c . || true)
  has_test=$(printf '%s\n' "$files" | grep -Ec '^(test/|bench/|release/test_)' || true)
  user_files=$(printf '%s\n' "$files" | grep -Ec '^(lib/|plugins/|bin/)' || true)
  release_files=$(printf '%s\n' "$files" | grep -Ec '^(release/|\.github/)' || true)
  doc_files=$(printf '%s\n' "$files" | grep -Ec '^docs/' || true)
  if [ "$user_files" -gt 0 ] && [ "$release_files" -gt 0 ]; then
    class=mixed
  elif [ "$user_files" -gt 0 ]; then
    class=user-visible
  elif [ "$release_files" -gt 0 ]; then
    class=release-tooling
  elif [ "$doc_files" -gt 0 ] && [ "$doc_files" -eq "$nfiles" ]; then
    class=docs
  else
    class=other
  fi
  short=$(git rev-parse --short=8 "$c")
  echo "$short [$class] files=$nfiles tests=$has_test $subject"
  if [ "$class" = "user-visible" ] && [ "$has_test" -eq 0 ]; then
    echo "  FLAG NO-TEST $short touches lib/plugins/bin with no test/bench file"
    flags=$((flags + 1))
  fi
  for f in $files; do
    case "$f" in
      bench/*_check.py)
        if ! grep -rq "$(basename "$f")" .github/workflows/ 2>/dev/null; then
          echo "  FLAG CI-UNWIRED $f is not referenced from .github/workflows/"
          flags=$((flags + 1))
        fi
        ;;
    esac
  done
done

# Version still at the base release? lib/cli.ml carries the
# internal version in the --help banner: (opencode-fast X.Y.Z)
base_ver=$(git show "$base:lib/cli.ml" 2>/dev/null \
  | sed -n 's/.*opencode-fast \([0-9][0-9.]*\)).*/\1/p' | head -1)
head_ver=$(git show "$head:lib/cli.ml" 2>/dev/null \
  | sed -n 's/.*opencode-fast \([0-9][0-9.]*\)).*/\1/p' | head -1)
if [ -n "$base_ver" ] && [ "$base_ver" = "$head_ver" ] && [ "$count" -gt 0 ]; then
  echo "FLAG VERSION-NOT-BUMPED lib/cli.ml still says $head_ver (same as $base); bump before packaging"
  flags=$((flags + 1))
else
  echo "version: base=$base_ver head=$head_ver"
fi

echo "flags: $flags"
if [ "$strict" -eq 1 ] && [ "$flags" -gt 0 ]; then exit 1; fi
exit 0

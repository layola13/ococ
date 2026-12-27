#!/bin/sh
# Self-test for release/audit_unpackaged.sh on a fixture repo.
set -u
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$1" -eq 0 ]; then pass=$((pass+1)); echo "ok   $2";
       else fail=$((fail+1)); echo "FAIL $2"; fi; }

cd "$tmp"
git init -q -b main
git config user.name t; git config user.email t@localhost
mkdir -p lib release .github/workflows
printf 'let banner = "x (opencode-fast 0.1.204)"\n' > lib/cli.ml
cp "$here/audit_unpackaged.sh" release/
git add -A; git commit -qm base; git tag v-base

# user-visible commit with no test, then an unwired bench check
printf 'let x = 1\n' > lib/foo.ml
git add -A; git commit -qm 'feat: foo'
mkdir -p bench; printf '# check\n' > bench/foo_check.py
git add -A; git commit -qm 'bench: foo check'
out=$(sh release/audit_unpackaged.sh v-base HEAD)
printf '%s\n' "$out" | grep -q 'unpackaged: 2 commit'; ok $? "counts unpackaged"
printf '%s\n' "$out" | grep -q '\[user-visible\]'; ok $? "classifies user-visible"
printf '%s\n' "$out" | grep -q 'FLAG NO-TEST'; ok $? "flags no-test"
printf '%s\n' "$out" | grep -q 'FLAG CI-UNWIRED bench/foo_check.py'; ok $? "flags ci-unwired bench"
printf '%s\n' "$out" | grep -q 'FLAG VERSION-NOT-BUMPED.*0.1.204'; ok $? "flags version not bumped"
if sh release/audit_unpackaged.sh --strict v-base HEAD >/dev/null; then
  ok 1 "strict exits nonzero on flags"
else ok 0 "strict exits nonzero on flags"; fi

# bump version + wire bench + add test: flags clear
printf 'let banner = "x (opencode-fast 0.1.205)"\n' > lib/cli.ml
printf 'run: python3 bench/foo_check.py\n' > .github/workflows/test.yml
mkdir -p test; printf 'let () = ()\n' > test/test_foo.ml
printf 'let x = 2\n' > lib/foo.ml
git add -A; git commit -qm 'bump 0.1.205 + test'
out=$(sh release/audit_unpackaged.sh v-base HEAD)
# first commit still has NO-TEST historically; version flag must be gone
if printf '%s\n' "$out" | grep -q 'VERSION-NOT-BUMPED'; then
  ok 1 "version flag clears after bump"
else ok 0 "version flag clears after bump"; fi
printf '%s\n' "$out" | grep -q 'version: base=0.1.204 head=0.1.205'
ok $? "reports base/head versions"

# empty range and bad ref
out=$(sh release/audit_unpackaged.sh HEAD HEAD)
printf '%s\n' "$out" | grep -q 'unpackaged: 0 commit'; ok $? "empty range"
if sh release/audit_unpackaged.sh no-such-ref HEAD >/dev/null 2>&1; then
  ok 1 "bad ref exits nonzero"
else ok 0 "bad ref exits nonzero"; fi

echo "----"
echo "test_audit_unpackaged: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

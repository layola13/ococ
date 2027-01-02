#!/bin/bash
# Differential slice 15: frozen OCaml oracle vs Rattle
# port, byte for byte. Modules: x25519 / project_id /
# shell_select / codemode_fetch. Oracle uses a real FS
# fixture under /tmp/xhj_rattle15_fix and putenv; Rattle
# host closures run on the same fixture with a fake env.
# Shell_select's external uname_field is stubbed to
# "Linux" (platform=Unix, this host).
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
FIX=/tmp/xhj_rattle15_fix
rm -rf "$FIX"
mkdir -p "$FIX/repo1/.git" "$FIX/repo1/sub/deep" \
  "$FIX/repo2/.git" "$FIX/repo3/sub" "$FIX/repo4" \
  "$FIX/elsewhere/gitdir" "$FIX/repo5/.git" \
  "$FIX/repo6/.git" "$FIX/plain/nested" \
  "$FIX/bin1" "$FIX/bin2"
printf '[remote "origin"]\n\turl = https://github.com/Owner/Repo1.git\n' \
  > "$FIX/repo1/.git/config"
printf '[core]\n\tbare = false\n' > "$FIX/repo2/.git/config"
printf 'cached-id-123\n' > "$FIX/repo2/.git/opencode"
printf 'gitdir: ../elsewhere/gitdir\n' > "$FIX/repo4/.git"
printf '[remote "origin"]\n\turl = git@gitlab.com:Group/Repo4.git\n' \
  > "$FIX/elsewhere/gitdir/config"
printf '[remote "origin"]\n\turl = file:///tmp/repo5\n' \
  > "$FIX/repo5/.git/config"
printf '  \n' > "$FIX/repo5/.git/opencode"
printf '[remote "upstream"]\n\turl = https://example.com/up.git\n[remote "origin"]\n\tpushurl = https://example.com/push.git\n\turl = https://github.com/Owner/Repo6.git  \n[branch "main"]\n\turl = https://example.com/nope.git\n' \
  > "$FIX/repo6/.git/config"
for f in bin1/bash bin1/fish bin2/zsh bin2/bash; do
  printf '#!/bin/sh\n' > "$FIX/$f"
  chmod +x "$FIX/$f"
done
printf 'not exec\n' > "$FIX/bin1/noexec"
# repo3: real single-commit git repo, no origin/cache, so
# resolve falls to the root commit.
git init -q "$FIX/repo3"
printf 'hello\n' > "$FIX/repo3/file.txt"
git -C "$FIX/repo3" add file.txt
GIT_AUTHOR_NAME=xhj GIT_AUTHOR_EMAIL=xhj@example.com \
GIT_COMMITTER_NAME=xhj GIT_COMMITTER_EMAIL=xhj@example.com \
GIT_AUTHOR_DATE='2027-01-02T00:00:00+08:00' \
GIT_COMMITTER_DATE='2027-01-02T00:00:00+08:00' \
  git -C "$FIX/repo3" commit -qm init
cp "$LIB/json.ml" "$LIB/x25519.ml" "$LIB/project_id.ml" \
   "$LIB/which_util.ml" "$LIB/shell_select.ml" \
   "$LIB/codemode_fetch.ml" .
"$OCAMLC" -c uname_stub.c
"$OCAMLC" -custom -w -a -thread -I +unix -o oracle15 \
  unix.cma threads.cma json.ml x25519.ml project_id.ml \
  which_util.ml shell_select.ml codemode_fetch.ml \
  uname_stub.o oracle_main15.ml
./oracle15 > oracle15.out 2>&1
../build.sh ococ_rattle15 src/main15.rt ococ_rattle15
../ococ_rattle15 > rattle15.out 2>&1
diff oracle15.out rattle15.out
echo "DIFF_ZERO $(wc -l < oracle15.out) lines"
md5sum oracle15.out rattle15.out

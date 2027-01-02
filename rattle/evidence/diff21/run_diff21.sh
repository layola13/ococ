#!/bin/bash
# Differential slice 21: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: repository / provider_packages /
# repository_cache / reference (full). Oracle substitute:
# plugin_transform.ml is the verbatim State subset extract
# (header notes source lines); other .ml copied verbatim
# from cat-sla/lib below. The cache fragment uses a real
# git fixture at /tmp/xhj_rattle21_fix, reset here; the
# Rattle side mirrors it with a fake FS + fake git whose
# stderr bytes were captured from the oracle probe.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/repository.ml" "$LIB/provider_packages.ml" \
   "$LIB/repository_cache.ml" "$LIB/reference.ml" .
{ echo '(* Oracle stub: Plugin_transform.State verbatim from cat-sla lib/plugin_transform.ml lines 573-806 (frozen oracle); domain editors not needed by reference.ml. *)'
  sed -n '573,806p' "$LIB/plugin_transform.ml"; } > plugin_transform.ml
python3 gen_drivers.py
FIX=/tmp/xhj_rattle21_fix
rm -rf "$FIX"
mkdir -p "$FIX/origin" "$FIX/other" "$FIX/repos"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git -C "$FIX/origin" init -q -b main
printf 'v1\n' > "$FIX/origin/f.txt"
git -C "$FIX/origin" add .
git -C "$FIX/origin" commit -qm one
git -C "$FIX/origin" checkout -qb feature/x
printf 'feature\n' > "$FIX/origin/f.txt"
git -C "$FIX/origin" commit -qam feature
git -C "$FIX/origin" checkout -q main
git -C "$FIX/other" init -q -b main
printf 'other\n' > "$FIX/other/f.txt"
git -C "$FIX/other" add .
git -C "$FIX/other" commit -qm other
"$OCAMLC" -w -a -thread -I +unix -o oracle21 \
  unix.cma threads.cma json.ml repository.ml provider_packages.ml \
  plugin_transform.ml reference.ml repository_cache.ml \
  oracle_main21.ml
./oracle21 > oracle21.out 2>&1
../build.sh ococ_rattle21 src/main21.rt ococ_rattle21
../ococ_rattle21 > rattle21.out 2>&1
diff oracle21.out rattle21.out
echo "DIFF_ZERO $(wc -l < oracle21.out) lines"
md5sum oracle21.out rattle21.out

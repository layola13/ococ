#!/bin/bash
# Differential slice 14: frozen OCaml oracle vs Rattle
# port, byte for byte. Modules: ai_job_outcomes /
# drive_manifest / oauth_page / websocket (+ Project_id
# sha1_hex subset). Oracle drive resolve uses a real FS
# fixture under /tmp/xhj_rattle14_fix; Rattle mirrors with
# a fake FS. oauth_page tables regenerate from the oracle
# dump before building.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/ai_job_outcomes.ml" \
   "$LIB/drive_manifest.ml" "$LIB/oauth_page.ml" \
   "$LIB/project_id.ml" "$LIB/websocket.ml" .
"$OCAMLC" -w -a -thread -I +unix -o oracle14 unix.cma threads.cma \
  json.ml ai_job_outcomes.ml drive_manifest.ml oauth_page.ml \
  project_id.ml websocket.ml oracle_main14.ml
./oracle14 > oracle14.out 2>&1
"$OCAMLC" -w -a -thread -I +unix -o dump_oauth unix.cma threads.cma \
  json.ml oauth_page.ml dump_oauth.ml
python3 gen_oauth.py
../build.sh ococ_rattle14 src/main14.rt ococ_rattle14
../ococ_rattle14 > rattle14.out 2>&1
diff oracle14.out rattle14.out
echo "DIFF_ZERO $(wc -l < oracle14.out) lines"
md5sum oracle14.out rattle14.out

#!/bin/bash
# Differential slice 24: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: mime (full, completing the
# essence/base64 subsets) / drive_ui / runner_multistep
# (full). Oracle .ml copied verbatim from cat-sla/lib
# below, except: project_id.ml is the verbatim
# lib/project_id.ml 7-74 sha1_hex subset extract
# (drive_dep_project_id.ml), and runner_dep_*.ml are
# substitute stubs for message/permission/session/
# session_store/compaction/acp/session_runner (extracted
# subsets + scriptable harness, ranges in each file head)
# renamed to module names at compile time. The drive_ui
# oracle scripts use real socketpair/loopback sockets
# (ports 34463/65535 must be free) and take ~15s.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/websocket.ml" "$LIB/drive_ui.ml" \
   "$LIB/mime.ml" "$LIB/runner_multistep.ml" .
cp drive_dep_project_id.ml project_id.ml
for m in message permission session session_store compaction \
         acp session_runner; do
  cp "runner_dep_$m.ml" "$m.ml"
done
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle24 \
  unix.cma threads.cma json.ml project_id.ml websocket.ml \
  drive_ui.ml mime.ml message.ml permission.ml session.ml \
  session_store.ml compaction.ml acp.ml session_runner.ml \
  runner_multistep.ml oracle_main24.ml
./oracle24 > oracle24.out 2>&1
../build.sh ococ_rattle24 src/main24.rt ococ_rattle24
../ococ_rattle24 > rattle24.out 2>&1
diff oracle24.out rattle24.out
echo "DIFF_ZERO $(wc -l < oracle24.out) lines"
md5sum oracle24.out rattle24.out

#!/bin/bash
# S4 domain shard synthetic test: builds src/domain.rt
# against the precompiled Rattle std (.rti roots only, same
# shape as rattle/build.sh; never std source roots) and
# checks the 33-table definitions, the 428-op inventory
# shapes, and sync_rows classification (phase358 shape).
# Synthetic data only; OCaml side is read-only reference.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$RATTLE" build --crate-name duck_domain --output "$TMP/domain-test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  duck_domain=src/domain.rt,core,std
OUT="$("$TMP/domain-test")"
echo "$OUT"
# 33 known tables, 271 columns total (OCaml *_columns).
echo "$OUT" | grep -qx "tables 33"
echo "$OUT" | grep -qx "total_columns 271"
[ "$(echo "$OUT" | grep -c '^table ')" = 33 ]
echo "$OUT" | grep -qx "table kv 4 key,value,time_created,time_updated"
echo "$OUT" | grep -qx "table machine 3 id,key,time_created"
echo "$OUT" | grep -qx "table account_state 3 id,active_account_id,active_org_id"
echo "$OUT" | grep -q "^table session_v2 37 id,project_id,workspace_id,parent_id,"
echo "$OUT" | grep -qx "table instruction_blob 2 hash,value"
echo "$OUT" | grep -qx "table credential 9 id,integration_id,label,value,connector_id,method_id,active,time_created,time_updated"
echo "$OUT" | grep -qx "table env_secret 8 id,name,scope,scope_key,project_id,value,time_created,time_updated"
# Domain op inventory: 428 phase-84 wrapper entry points.
echo "$OUT" | grep -qx "domain_ops 428"
echo "$OUT" | grep -qx "op machine_insert_ignore arity 2 params \[~now_ms a2\] table machine"
echo "$OUT" | grep -qx "op session_message_list arity 5 params \[a1 ?desc ?limit ?type_ a5\] table session_message"
echo "$OUT" | grep -qx "op fk_account arity 1 params \[a1\] table account"
# column_default shapes.
echo "$OUT" | grep -qx "default time_created int 0"
echo "$OUT" | grep -qx "default title null"
# sync_rows phase358 classification + final state.
echo "$OUT" | grep -qx "sync added=f;modified=b;deleted=d,e;unchanged=2|a:1,b:22,c:3,f:6"
# Subset form never deletes; final keeps d,e plus added f.
echo "$OUT" | grep -qx "subset added=f;modified=b;deleted=;unchanged=2;final=6"
# Error messages verbatim from OCaml.
echo "$OUT" | grep -qx "dup_candidate err sync_rows: duplicate candidate key on defs"
echo "$OUT" | grep -qx "dup_existing err sync_rows: existing key is not unique on defs"
echo "$OUT" | grep -qx "dup_existing_subset added=z;unchanged=0"
echo "$OUT" | grep -qx "width err sync_rows: column count mismatch"
# Deleted keys in compare_cell order: Null < Int < Text.
echo "$OUT" | grep -qx "deleted_order NULL,2,10,t"
echo "$OUT" | grep -qx "domain self-test done"
echo "test_s4_domain: ok"

#!/bin/bash
# S4 domain shard synthetic test: builds src/domain.rt
# against the precompiled Rattle std (.rti roots only, same
# shape as rattle/build.sh; never std source roots) and
# checks the 33-table definitions, the 428-op inventory
# shapes, sync_rows classification (phase358 shape), and
# batch-2 op-body pure logic over in-memory rows: kv
# timestamp preservation (phase354/360), event_sequence
# claim/append/foreign/release/only_raise (phase357),
# generic CRUD + FK dispatch/cascade/set-null, sync
# apply + duplicate-candidate atomicity (phase362), and
# savepoint partial rollback (phase353 shape).
# Batch 3: 428 per-table op bodies + 28 record codecs +
# classified kinds; shared op sequence + final dump are
# diffed against an OCaml oracle program (same sequence
# through Duck_domain) when the OCaml toolchain and the
# prebuilt library are present, skipped otherwise.
# Batch 4: change feed wiring (domain write ops ->
# phase-23/260 feed), journal funnel + replay, lazy
# raise points, keyed probe visibility, attached
# schema qualified ops; b4 lines diffed vs OCaml oracle.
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
# Batch 2: kv upsert/batch/prefix (phase354/360 shapes).
echo "$OUT" | grep -qx "kv_many a=va3:1000:2000,b=vb1:2000:2000,c=vc1:2000:2000"
echo "$OUT" | grep -qx "kv_scan app/x=1 app/y=2"
echo "$OUT" | grep -qx "kv_delete_many 2"
echo "$OUT" | grep -qx "kv_empty true 0"
# Batch 2: event_sequence (phase357 shape).
echo "$OUT" | grep -qx "event claim=true seq=0 1 foreign=event_sequence owned by alice claim_bob=false rel=false true next=2"
echo "$OUT" | grep -qx "event_upsert kept=2 owner_none=true set=3 new=7"
echo "$OUT" | grep -qx "event_append_noowner 4 carol"
# Batch 2: FK registry/dispatch/orphan/parent-key/cascade/set-null.
echo "$OUT" | grep -qx "fk_registry 21"
echo "$OUT" | grep -qx "fk_dispatch session_message id cascade"
echo "$OUT" | grep -qx "fk_orphan FOREIGN KEY constraint failed: permission.project_id -> project"
echo "$OUT" | grep -qx "fk_parent_key FOREIGN KEY constraint failed: permission.project_id -> project"
echo "$OUT" | grep -qx "fk_cascade removed=1 permission=0"
echo "$OUT" | grep -qx "fk_set_null null"
echo "$OUT" | grep -qx "crud_put a:9 b:2 dup=UNIQUE constraint failed: defs.id"
# Batch 2: sync apply preconditions + atomic duplicate refusal.
echo "$OUT" | grep -qx "sync_no_index no declared index on defs.id (create_index first; change detection never scans rows)"
echo "$OUT" | grep -qx "sync_apply added=f modified=b deleted=d,e unchanged=2 rows=4"
echo "$OUT" | grep -qx "sync_dup_atomic err=sync_rows: duplicate candidate key on defs rows=4 same=true"
# Batch 2: savepoint partial rollback + errors (phase353 shape).
echo "$OUT" | grep -qx "savepoint 1:10,2:20,3:30|1:10,2:20,3:30,5:50|1:10,2:20,3:30|1:10,2:20,3:30,7:70"
echo "$OUT" | grep -qx "savepoint_err no such savepoint: nope|savepoint name must not be empty|cannot start a transaction within a transaction|save: cannot persist while a savepoint transaction is active (release the outermost savepoint first) final=1:10,2:20,3:30,7:70 commit=cannot commit - no transaction is active"
echo "$OUT" | grep -qx "batch2 checks 19 failed 0"
echo "$OUT" | grep -qx "domain self-test done"

echo "$OUT" | grep -qx "batch3 codecs 28 checks 56"
echo "$OUT" | grep -qx "batch3 checks 62 failed 0"
echo "$OUT" | grep -qx "batch4 checks 9 failed 0"
echo "$OUT" | grep -qx "batch4 trim seq 16400 dropped 8193 retained 8207 behind_err true edge 8207"
echo "$OUT" | grep -qx "batch4 lazy kind corrupt plain 0 meta 1 rows_err true delete Err(\"corrupt db file: segment\")"
if echo "$OUT" | grep -q "^batch4 FAIL"; then
  echo "batch4 self-test failures present" >&2
  exit 1
fi
if echo "$OUT" | grep -q "^batch3 FAIL"; then
  echo "batch3 self-test failures present" >&2
  exit 1
fi
# OCaml oracle differential: same op sequence through
# Duck_domain, seq tokens + final per-table dump diffed
# byte-for-byte. Optional: needs ocamlc (4.14.1) and the
# prebuilt _build library; skipped when absent/stale.
OCAMLC="${OCAMLC:-}"
if [ -z "$OCAMLC" ] && command -v ocamlc >/dev/null 2>&1; then
  OCAMLC="$(command -v ocamlc)"
fi
if [ -z "$OCAMLC" ] && [ -x "$HOME/workspace/tools/opamroot/4.14.1/bin/ocamlc" ]; then
  OCAMLC="$HOME/workspace/tools/opamroot/4.14.1/bin/ocamlc"
fi
REPO="$(cd .. && pwd)"
CMA="$REPO/_build/default/lib/ocaml_opencode_lib.cma"
if [ -n "$OCAMLC" ] && [ -f "$CMA" ]; then
  cat > "$TMP/oracle.ml" <<'ORACLE_EOF'
open Ocaml_opencode_lib
module D = Duck_db
module M = Duck_domain

let die = function Ok x -> x | Error e -> failwith e
let show_err = function
  | Ok () -> "Ok(())"
  | Error e -> Printf.sprintf "Err(%S)" e
let show_opt = function None -> "None" | Some s -> Printf.sprintf "Some(%S)" s

let () =
  let db = D.open_db () in
  die (D.kv_init db);
  die (D.event_sequence_init db);
  die (M.machine_init db);
  die (M.account_state_init db);
  die (M.permission_init db);
  die (M.session_message_init db);
  die (M.session_v2_init db);
  die (M.project_init db);
  die (M.workspace_init db);
  die (M.project_directory_init db);
  die (M.worktree_init db);
  die (M.space_init db);
  die (M.instruction_entry_init db);
  die (M.instruction_state_init db);
  die (M.session_inbox_init db);
  die (M.instruction_blob_init db);
  die (M.job_init db);
  die (M.account_init db);
  die (M.control_account_init db);
  die (M.event_init db);
  die (M.session_asset_init db);
  die (M.artifact_init db);
  die (M.automation_init db);
  die (M.blob_init db);
  die (M.blob_ref_init db);
  die (M.blob_v2_init db);
  die (M.blob_ref_v2_init db);
  die (M.codemode_repl_blob_init db);
  die (M.codemode_repl_blob_ref_init db);
  die (M.codemode_repl_session_init db);
  die (M.session_part_init db);
  die (M.credential_init db);
  die (M.env_secret_init db);
  die (M.machine_insert_ignore db ~now_ms:100L "m1");
  die (M.machine_insert_ignore db ~now_ms:200L "m1");
  die (M.machine_set_key db "m1" "k1");
  Printf.printf "seq machine [%s]\n"
    (String.concat "; "
       (List.map
          (fun (id, k) -> Printf.sprintf "(%S, %s)" id (show_opt k))
          (M.machine_all db)));
  die (M.project_ensure db ~id:"p1" ~worktree:"/w" ~now_ms:100L);
  die (M.project_upsert db ~id:"p1" ~worktree:"/w2" ~vcs:(Some "git")
         ~name:(Some "Name") ~now_ms:200L);
  let p = Option.get (M.project_get db "p1") in
  Printf.printf "seq project %s %s %s %Ld %Ld %Ld\n" p.pr_worktree
    (show_opt p.pr_vcs) (show_opt p.pr_name) p.pr_created p.pr_updated
    p.pr_active;
  let perm id created : M.permission_row =
    { p_id = id; p_project_id = "p1"; p_action = "act";
      p_resource = "res"; p_created = created; p_updated = created }
  in
  die (M.permission_insert_ignore db (perm "perm2" 50L));
  die (M.permission_insert_ignore db (perm "perm1" 40L));
  die (M.permission_insert_ignore db (perm "perm1" 99L));
  die (M.permission_update db ~id:"perm1" ~action:"act2"
         ~resource:"res2" ~now_ms:300L);
  let perms = M.permission_list db "p1" in
  Printf.printf "seq permission %s:%s:%Ld %s:%Ld\n"
    (List.nth perms 0).p_id (List.nth perms 0).p_action
    (List.nth perms 0).p_updated (List.nth perms 1).p_id
    (List.nth perms 1).p_created;
  let sv2 id =
    let cells = Array.make 37 D.Null in
    cells.(0) <- D.Text id;
    cells.(1) <- D.Text "p1";
    cells.(27) <- D.Int 100L;
    cells.(28) <- D.Int 100L;
    cells.(36) <- D.Int 0L;
    Array.to_list cells
  in
  die (M.session_v2_upsert db (sv2 "s1"));
  die (M.session_v2_upsert db (sv2 "s2"));
  Printf.printf "seq sv2 exists %b %b touch %b\n"
    (M.session_v2_exists db "s1") (M.session_v2_exists db "nope")
    (die (M.session_v2_touch db "s1" 500L));
  (match List.nth (Option.get (M.session_v2_get db "s1")) 28 with
   | D.Int v -> Printf.printf "seq sv2 updated %Ld\n" v
   | _ -> print_endline "seq sv2 updated ?");
  Printf.printf "seq sv2 width %s\n"
    (show_err (M.session_v2_upsert db [ D.Text "x" ]));
  let bad = sv2 "s3" in
  let bad = D.Int 3L :: List.tl bad in
  Printf.printf "seq sv2 badid %s\n" (show_err (M.session_v2_upsert db bad));
  let append1 =
    die (M.session_message_append db ~id:"m1" ~session_id:"s1"
           ~type_:"user" ~created:1000L ~data:"data1")
  in
  let append2 =
    die (M.session_message_append db ~id:"m2" ~session_id:"s1"
           ~type_:"assistant" ~created:1001L ~data:"data2")
  in
  Printf.printf "seq append %d %d\n" append1 append2;
  (match M.session_message_append db ~id:"m1" ~session_id:"s1"
           ~type_:"user" ~created:1002L ~data:"x" with
   | Ok n -> Printf.printf "seq append dup Ok(%d)\n" n
   | Error e -> Printf.printf "seq append dup Err(%S)\n" e);
  let m3 : D.session_message_row =
    { sm_id = "m3"; sm_session_id = "s1"; sm_type = "user"; sm_seq = 5;
      sm_created = 1003L; sm_updated = 1003L; sm_data = "data3" }
  in
  die (M.session_message_insert db m3);
  Printf.printf "seq insert dupseq %s\n"
    (show_err (M.session_message_insert db { m3 with sm_id = "m4" }));
  let listed = M.session_message_list db "s1" ~desc:true ~limit:2 () in
  Printf.printf "seq msg list %d %s %s\n" (List.length listed)
    (List.nth listed 0).sm_id (List.nth listed 1).sm_id;
  let users = M.session_message_list db "s1" ~type_:"user" () in
  Printf.printf "seq msg users %d %s %s\n" (List.length users)
    (List.nth users 0).sm_id (List.nth users 1).sm_id;
  Printf.printf "seq msg update %b seqof %s get %s\n"
    (die (M.session_message_update db ~session_id:"s1" ~id:"m2"
            ~type_:"assistant" ~updated:2000L ~data:"data2b"))
    (match M.session_message_seq_of db "s1" "m3" with
     | Some n -> Printf.sprintf "Some(%d)" n
     | None -> "None")
    (Option.get (M.session_message_get db "m1")).sm_data;
  let part ord data : M.session_part_row =
    { sp_message_id = "m1"; sp_session_id = "s1"; sp_ordinal = ord;
      sp_type = "text"; sp_call_id = None; sp_created = 1000L;
      sp_updated = 1000L; sp_data = data }
  in
  die (M.session_part_insert db (part 0 "a"));
  die (M.session_part_insert db (part 1 "b"));
  Printf.printf "seq part dup %s\n"
    (show_err (M.session_part_insert db (part 1 "b2")));
  die (M.session_part_replace_message db ~message_id:"m1"
         [ part 0 "a2"; part 2 "c" ]);
  let parts = M.session_part_list_message db "m1" in
  Printf.printf "seq part %d %d:%s %d:%s count %d\n" (List.length parts)
    (List.nth parts 0).sp_ordinal (List.nth parts 0).sp_data
    (List.nth parts 1).sp_ordinal (List.nth parts 1).sp_data
    (M.session_part_count db);
  Printf.printf "seq part mismatch %s\n"
    (show_err
       (M.session_part_replace_message db ~message_id:"m1"
          [ { (part 0 "z") with sp_message_id = "mX" } ]));
  let acct created : M.account_row =
    { ac_id = "a1"; ac_email = "a@x"; ac_url = "u";
      ac_access_token = "at"; ac_refresh_token = "rt";
      ac_token_expiry = Some 999L; ac_created = created;
      ac_updated = created }
  in
  die (M.account_insert db (acct 10L));
  Printf.printf "seq account dup %s\n"
    (show_err (M.account_insert db (acct 20L)));
  die (M.account_upsert db (acct 999L));
  Printf.printf "seq account created %Ld list %d\n"
    (Option.get (M.account_get db "a1")).ac_created
    (List.length (M.account_list db));
  die (M.account_state_set db (Some "a1") (Some "org1"));
  let show_state = function
    | None -> "None"
    | Some (a, o) ->
        Printf.sprintf "Some((%s, %s))" (show_opt a) (show_opt o)
  in
  let state0 = show_state (M.account_state_get db) in
  let clear2 = die (M.account_state_clear_active db "a2") in
  let clear1 = die (M.account_state_clear_active db "a1") in
  Printf.printf "seq acctstate %s clear2 %b clear1 %b after %s\n" state0
    clear2 clear1 (show_state (M.account_state_get db));
  let ctrl url : M.control_account_row =
    { ca_email = "c@x"; ca_url = url; ca_access_token = "at";
      ca_refresh_token = "rt"; ca_token_expiry = None; ca_active = 0L;
      ca_created = 10L; ca_updated = 10L }
  in
  die (M.control_account_insert db (ctrl "u1"));
  die (M.control_account_insert db (ctrl "u2"));
  let ctrl_dup = show_err (M.control_account_insert db (ctrl "u1")) in
  let set_u2 = die (M.control_account_set_active db "c@x" "u2") in
  let set_u9 = die (M.control_account_set_active db "c@x" "u9") in
  Printf.printf "seq ctrl dup %s setactive %b %b\n" ctrl_dup set_u2 set_u9;
  let ctrls = M.control_account_list db in
  Printf.printf "seq ctrl list %s:%Ld %s:%Ld\n" (List.nth ctrls 0).ca_url
    (List.nth ctrls 0).ca_active (List.nth ctrls 1).ca_url
    (List.nth ctrls 1).ca_active;
  let ws provider created : M.workspace_row =
    { ws_id = "w1"; ws_provider = provider; ws_binding = None;
      ws_created_at = created; ws_last_used_at = created }
  in
  die (M.workspace_upsert db (ws "prov1" 100L));
  die (M.workspace_upsert db (ws "prov2" 999L));
  let ws_provider = (Option.get (M.workspace_get db "w1")).ws_provider in
  let ws_created = (Option.get (M.workspace_get db "w1")).ws_created_at in
  let ws_touch = die (M.workspace_touch db "w1" 700L) in
  Printf.printf "seq workspace %s %Ld touch %b last %Ld\n" ws_provider
    ws_created ws_touch
    (Option.get (M.workspace_get db "w1")).ws_last_used_at;
  let pd dir created : M.project_directory_row =
    { pd_project_id = "p1"; pd_directory = dir; pd_type = None;
      pd_strategy = None; pd_created = created }
  in
  die (M.project_directory_upsert db (pd "/a" 10L));
  die (M.project_directory_upsert db (pd "/b" 20L));
  let pds = M.project_directory_list db "p1" in
  Printf.printf "seq pd %s %s get %Ld\n" (List.nth pds 0).pd_directory
    (List.nth pds 1).pd_directory
    (Option.get (M.project_directory_get db "p1" "/a")).pd_created;
  let wt1 =
    die (M.worktree_create db ~project_id:"p1" ~directory:"/a"
           ~strategy:None ~replace:false ~now_ms:10L)
  in
  let wt2 =
    die (M.worktree_create db ~project_id:"p1" ~directory:"/a"
           ~strategy:(Some "strat") ~replace:false ~now_ms:20L)
  in
  let wt3 =
    die (M.worktree_create db ~project_id:"p1" ~directory:"/a"
           ~strategy:None ~replace:false ~now_ms:30L)
  in
  let wt4 =
    die (M.worktree_create db ~project_id:"p1" ~directory:"/a"
           ~strategy:None ~replace:true ~now_ms:40L)
  in
  Printf.printf "seq worktree %b %b %b %b\n" wt1 wt2 wt3 wt4;
  let wt = Option.get (M.worktree_find db "p1" "/a") in
  Printf.printf "seq worktree row %s %Ld list %d\n" (show_opt wt.wt_strategy)
    wt.wt_created (List.length (M.worktree_list db "p1"));
  let sp key v rev : M.space_row =
    { sp_space = "sp"; sp_key = key; sp_value = v; sp_revision = rev }
  in
  die (M.space_upsert db (sp "k1" (Some "v1") 5L));
  die (M.space_set_value db ~space:"sp" ~key:"k1" ~value:(Some "v2"));
  die (M.space_set_value db ~space:"sp" ~key:"k2" ~value:None);
  die (M.space_upsert_batch db [ sp "k3" (Some "v3") 1L; sp "k1" (Some "v1b") 9L ]);
  Printf.printf "seq space k1 %s %Ld data %d\n"
    (show_opt (Option.get (M.space_get db "sp" "k1")).sp_value)
    (Option.get (M.space_get db "sp" "k1")).sp_revision
    (List.length (M.space_data_rows db));
  let purged = die (M.space_purge_tombstones db ~space:"sp" ~highest:0L) in
  Printf.printf "seq space purge %d meta %s\n" purged
    (show_opt (List.nth (M.space_meta_rows db) 0).sp_value);
  let ie created : M.instruction_entry_row =
    { ie_session_id = "s1"; ie_key = "key1"; ie_value = Some "val";
      ie_removed = false; ie_created = created; ie_updated = created }
  in
  die (M.instruction_entry_upsert db (ie 10L));
  die (M.instruction_entry_upsert db (ie 99L));
  die (M.instruction_entry_copy_session db ~parent_id:"s1" ~child_id:"s2"
         ~now_ms:500L);
  Printf.printf "seq ie created %Ld copy %d %Ld\n"
    (Option.get (M.instruction_entry_get db "s1" "key1")).ie_created
    (List.length (M.instruction_entry_list db "s2"))
    (List.nth (M.instruction_entry_list db "s2") 0).ie_created;
  die (M.instruction_state_save_current db "s1" "cur1");
  die (M.instruction_state_advance db "s1" 3);
  die (M.instruction_state_save_current db "s1" "cur2");
  let ist = Option.get (M.instruction_state_get db "s1") in
  Printf.printf "seq istate %d %d %s %s\n" ist.is_epoch_start
    ist.is_through_seq ist.is_initial ist.is_current;
  let inbox id seq ty : M.session_inbox_row =
    { si_id = id; si_session_id = "s1"; si_type = ty; si_payload = "pay";
      si_delivery = "pending"; si_wake = false; si_enqueued_seq = seq;
      si_created = 100L }
  in
  die (M.session_inbox_insert_ignore db (inbox "i1" 2 "synthetic"));
  die (M.session_inbox_insert_ignore db (inbox "i2" 1 "user"));
  die (M.session_inbox_insert_ignore db (inbox "i1" 9 "user"));
  die (M.session_inbox_insert_ignore db (inbox "i3" 1 "user"));
  let inb = M.session_inbox_list db in
  Printf.printf "seq inbox %d %s %s\n" (List.length inb)
    (List.nth inb 0).si_id (List.nth inb 1).si_id;
  die (M.session_inbox_set_delivery db "i1" "delivered");
  die (M.session_inbox_set_wake db ~session_id:"s1" ~id:"i1");
  die (M.session_inbox_set_wake db ~session_id:"s1" ~id:"i2");
  Printf.printf "seq inbox wake %b %b delivery %s\n"
    (Option.get (M.session_inbox_get db "i1")).si_wake
    (Option.get (M.session_inbox_get db "i2")).si_wake
    (Option.get (M.session_inbox_get db "i1")).si_delivery;
  die (M.instruction_blob_put db
         { ib_hash = "h1"; ib_value = Some "v" });
  die (M.instruction_blob_put db { ib_hash = "h1"; ib_value = None });
  Printf.printf "seq iblob %s all %d\n"
    (show_opt (Option.get (M.instruction_blob_get db "h1")).ib_value)
    (List.length (M.instruction_blob_all db));
  let job created : M.job_row =
    { jb_notification_id = "j1"; jb_id = "job1"; jb_session_id = "s1";
      jb_child_session_id = None; jb_kind = "kind"; jb_title = None;
      jb_status = "running"; jb_output = None; jb_error = None;
      jb_recovery = "none"; jb_created = created; jb_updated = created }
  in
  die (M.job_insert db (job 10L));
  Printf.printf "seq job dup %s\n" (show_err (M.job_insert db (job 20L)));
  die (M.job_upsert db (job 999L));
  let job_upd1 =
    die (M.job_update db "j1" ~status:"done" ~output:(Some "out")
           ~error:None ~now_ms:900L)
  in
  let job_upd2 =
    die (M.job_update db "nope" ~status:"done" ~output:None ~error:None
           ~now_ms:900L)
  in
  Printf.printf "seq job update %b %b created %Ld status %s\n" job_upd1
    job_upd2
    (Option.get (M.job_get db "j1")).jb_created
    (Option.get (M.job_get db "j1")).jb_status;
  die (D.event_sequence_put db "agg" 0 None);
  let ev id seq : M.event_row =
    { ev_id = id; ev_aggregate_id = "agg"; ev_seq = seq;
      ev_created = 100L; ev_type = "t"; ev_data = "d" }
  in
  die (M.event_insert db (ev "e2" 2L));
  die (M.event_insert db (ev "e1" 1L));
  Printf.printf "seq event dup %s list %s %s fk %s %s\n"
    (show_err (M.event_insert db (ev "e1" 3L)))
    (List.nth (M.event_list_aggregate db "agg") 0).ev_id
    (List.nth (M.event_list_aggregate db "agg") 1).ev_id
    (show_err (M.fk_event_sequence db "agg"))
    (show_err (M.fk_event_sequence db "nope"));
  let bv id : M.blob_v2_row =
    { bv2_id = id; bv2_session_id = Some "s1"; bv2_hash = "bh1";
      bv2_mime = "text/plain"; bv2_bytes = 3L; bv2_name = Some "n1";
      bv2_width = None; bv2_height = None; bv2_duration_ms = None;
      bv2_metadata = Some "meta"; bv2_created = 10L; bv2_updated = 10L }
  in
  die (M.blob_v2_insert db (bv "bv1"));
  let bv2_dup = show_err (M.blob_v2_insert db (bv "bv1")) in
  let bv2_upd =
    die (M.blob_v2_update db "bv1" ~name:(Some "n2") ~metadata:None
           ~updated:20L)
  in
  Printf.printf
    "seq bv2 dup %s update %b name %s meta %s hash %b %b\n" bv2_dup
    bv2_upd
    (show_opt (Option.get (M.blob_v2_get db "bv1")).bv2_name)
    (show_opt (Option.get (M.blob_v2_get db "bv1")).bv2_metadata)
    (M.blob_v2_hash_exists db "bh1") (M.blob_v2_hash_exists db "nope");
  let asset id blob : M.session_asset_row =
    { sa_id = id; sa_session_id = "s1"; sa_message_id = "m1";
      sa_seq = 1L; sa_position = 0L; sa_call_id = None; sa_source = "src";
      sa_type = "file"; sa_mime = "text/plain"; sa_name = None;
      sa_key = "key"; sa_blob_id = blob; sa_path = None;
      sa_environment_id = None; sa_bytes = Some 3L; sa_width = None;
      sa_height = None; sa_duration_ms = None; sa_text = None;
      sa_created = 10L; sa_updated = 10L }
  in
  die (M.session_asset_put db (asset "as1" None));
  die (M.session_asset_put db (asset "as2" (Some "bv1")));
  let asset_cleared = die (M.session_asset_clear_blob db "bv1") in
  Printf.printf "seq asset clear %d list %d blob %s\n" asset_cleared
    (List.length (M.session_asset_list_session db "s1"))
    (show_opt (Option.get (M.session_asset_get db "as2")).sa_blob_id);
  die (M.blob_put db
         { blo_hash = "bl1"; blo_mime = "text/plain"; blo_bytes = 3L;
           blo_width = None; blo_height = None; blo_data = "abc";
           blo_created = 10L });
  let bref seq : M.blob_ref_row =
    { bref_session_id = "s1"; bref_message_id = "m1"; bref_hash = "bl1";
      bref_seq = seq }
  in
  die (M.blob_ref_put db (bref 1L));
  die (M.blob_ref_put db (bref 2L));
  Printf.printf "seq bref %d %Ld bloblist %d\n"
    (List.length (M.blob_ref_list_session db "s1"))
    (List.nth (M.blob_ref_list_session db "s1") 0).bref_seq
    (List.length (M.blob_list db));
  die (M.blob_ref_v2_put db
         { br2_session_id = "s1"; br2_message_id = "m1";
           br2_blob_id = "bv1"; br2_seq = 1L });
  Printf.printf "seq br2 exists %b %b list %d\n"
    (M.blob_ref_v2_exists_blob db "bv1")
    (M.blob_ref_v2_exists_blob db "nope")
    (List.length (M.blob_ref_v2_list_session db "s1"));
  let art id updated : M.artifact_row =
    { art_id = id; art_project_id = "p1"; art_session_id = None;
      art_directory = "/d"; art_provider = "prov"; art_title = "t";
      art_entry = "e"; art_url = "u"; art_visibility = None;
      art_destination = None; art_manifest = None; art_receipt = None;
      art_created = 10L; art_updated = updated }
  in
  die (M.artifact_put db (art "art1" 10L));
  die (M.artifact_put db (art "art2" 20L));
  let aut id created : M.automation_row =
    { aut_id = id; aut_project_id = "p1"; aut_session_id = None;
      aut_directory = "/d"; aut_name = "n"; aut_trigger = None;
      aut_tz = "UTC"; aut_action = None; aut_status = "on";
      aut_next_due_at = None; aut_expires_at = None; aut_run_count = 0L;
      aut_failures = 0L; aut_last_run_at = None;
      aut_last_message_id = None; aut_last_outcome = None;
      aut_last_output = None; aut_timeout = None; aut_retry_at = None;
      aut_state = None; aut_event_position = None;
      aut_created = created; aut_updated = created }
  in
  die (M.automation_put db (aut "aut1" 10L));
  die (M.automation_put db (aut "aut2" 5L));
  Printf.printf "seq art %s %s aut %s %s\n"
    (List.nth (M.artifact_list db) 0).art_id
    (List.nth (M.artifact_list db) 1).art_id
    (List.nth (M.automation_list db) 0).aut_id
    (List.nth (M.automation_list db) 1).aut_id;
  let cblob hash : M.codemode_repl_blob_row =
    { crb_hash = hash; crb_bytes = 3L; crb_data = "abc" }
  in
  die (M.codemode_repl_blob_put db (cblob "ch1"));
  die (M.codemode_repl_blob_put db (cblob "ch2"));
  let cref session : M.codemode_repl_blob_ref_row =
    { crr_session_id = session; crr_hash = "ch1" }
  in
  die (M.codemode_repl_blob_ref_put db (cref "s1"));
  die (M.codemode_repl_blob_ref_put db (cref "s1"));
  die (M.codemode_repl_blob_ref_copy_session db ~source_id:"s1"
         ~target_id:"s2");
  let refs1 = List.length (M.codemode_repl_blob_ref_list_session db "s1") in
  let refs2 = List.length (M.codemode_repl_blob_ref_list_session db "s2") in
  let unref = die (M.codemode_repl_blob_delete_unreferenced db) in
  Printf.printf "seq codemode refs %d %d unref %d blobs %d\n" refs1 refs2
    unref (List.length (M.codemode_repl_blob_list db));
  let csess visible updated : M.codemode_repl_session_row =
    { crs_session_id = "s1"; crs_visible_seq = visible;
      crs_root_blob = "ch1"; crs_bytes = 3L; crs_metadata = None;
      crs_updated = updated }
  in
  die (M.codemode_repl_session_commit db (csess 5L 100L));
  die (M.codemode_repl_session_commit db (csess 3L 200L));
  Printf.printf "seq csess visible %Ld updated %Ld list %d\n"
    (Option.get (M.codemode_repl_session_get db "s1")).crs_visible_seq
    (Option.get (M.codemode_repl_session_get db "s1")).crs_updated
    (List.length (M.codemode_repl_session_list db));
  die (M.credential_put db
         { cr_id = "cr1"; cr_integration_id = Some "int1";
           cr_label = "lab"; cr_value = "val"; cr_connector_id = None;
           cr_method_id = None; cr_active = Some 1L; cr_created = 10L;
           cr_updated = 10L });
  let es id name : M.env_secret_row =
    { es_id = id; es_name = name; es_scope = "project";
      es_scope_key = "sk"; es_project_id = Some "p1"; es_value = "secret";
      es_created = 10L; es_updated = 10L }
  in
  die (M.env_secret_put db (es "es1" "n1"));
  die (M.env_secret_put db (es "es2" "n1"));
  die (M.env_secret_put db (es "es2" "n2"));
  let cred_n = List.length (M.credential_list_integration db "int1") in
  let env_n = List.length (M.env_secret_all db) in
  let env_key = (Option.get (M.env_secret_get_key db "sk" "n2")).es_id in
  let env_del = die (M.env_secret_delete_project db "p1") in
  Printf.printf "seq cred %d env all %d getkey %s delproj %b\n" cred_n
    env_n env_key env_del;
  Printf.printf "seq fk %s %s %s %s %s %s\n"
    (show_err (M.fk_project db "permission" "nope"))
    (show_err (M.fk_session db "session_message" "nope"))
    (show_err (M.fk_message db "session_part" "nope"))
    (show_err (M.fk_blob db "blob_ref" "nope"))
    (show_err (M.fk_blob_v2 db "blob_ref_v2" "nope"))
    (show_err (M.fk_account db "nope"));
  (match M.job_insert_classified db (job 30L) with
   | Error e ->
       Printf.printf "seq classified %s %s\n"
         (D.error_kind_to_string e.kind) e.message
   | Ok () -> print_endline "seq classified ok");
  let del1 = die (M.event_delete db "e1") in
  let del2 = die (M.session_inbox_delete db "i2") in
  let del3 = die (M.job_delete_session db "s1") in
  let del4 = die (M.permission_delete db "perm2") in
  let del5 = die (M.machine_delete db "m1") in
  Printf.printf "seq deletes %b %b %d %d %d\n" del1 del2 del3 del4 del5;
  let tables =
    [ "kv"; "machine"; "account_state"; "permission"; "event_sequence";
      "session_message"; "session_v2"; "project"; "workspace";
      "project_directory"; "worktree"; "space"; "instruction_entry";
      "instruction_state"; "session_inbox"; "instruction_blob"; "job";
      "account"; "control_account"; "event"; "session_asset";
      "artifact"; "automation"; "blob"; "blob_ref"; "blob_v2";
      "blob_ref_v2"; "codemode_repl_blob"; "codemode_repl_blob_ref";
      "codemode_repl_session"; "session_part"; "credential";
      "env_secret" ]
  in
  let cell = function
    | D.Null -> "NULL"
    | D.Int v -> Int64.to_string v
    | D.Text s -> s
  in
  List.iter
    (fun t ->
      List.iter
        (fun row ->
          Printf.printf "dump %s|%s\n" t
            (String.concat "|" (List.map cell row)))
        (die (D.select_all db t)))
    tables;
  (* batch 4: change feed / watched / rollback / keyed /
     attach / sync, same sequence as batch4_self_test *)
  let db4 = D.open_db () in
  die (D.kv_init db4);
  die (M.project_init db4);
  die (M.session_v2_init db4);
  die (M.session_message_init db4);
  die (M.session_part_init db4);
  D.watch_table_changes db4 "kv";
  die (M.project_ensure db4 ~id:"p1" ~worktree:"/w" ~now_ms:100L);
  die (D.kv_set db4 ~now_ms:1000L "a" "va1");
  let sv2 id =
    let cells = Array.make 37 D.Null in
    cells.(0) <- D.Text id;
    cells.(1) <- D.Text "p1";
    cells.(27) <- D.Int 100L;
    cells.(28) <- D.Int 100L;
    cells.(36) <- D.Int 0L;
    Array.to_list cells
  in
  die (M.session_v2_upsert db4 (sv2 "s1"));
  ignore
    (die
       (M.session_message_append db4 ~id:"m1" ~session_id:"s1"
          ~type_:"user" ~created:1000L ~data:"d1"));
  ignore
    (die
       (M.session_message_append db4 ~id:"m2" ~session_id:"s1"
          ~type_:"user" ~created:1001L ~data:"d2"));
  die
    (M.session_part_insert db4
       { M.sp_message_id = "m1"; sp_session_id = "s1";
         sp_ordinal = 0; sp_type = "text"; sp_call_id = None;
         sp_created = 1000L; sp_updated = 1000L; sp_data = "a" });
  ignore
    (die
       (M.session_message_update db4 ~session_id:"s1" ~id:"m2"
          ~type_:"user" ~updated:2000L ~data:"d2b"));
  ignore (die (M.session_v2_touch db4 "s1" 500L));
  die (D.kv_set db4 ~now_ms:2000L "a" "va2");
  ignore (die (M.session_message_delete db4 "m1"));
  let row_id = function
    | None -> "-"
    | Some (D.Text s :: _) -> s
    | Some (D.Int v :: _) -> Int64.to_string v
    | Some (D.Null :: _) -> "NULL"
    | Some [] -> "-"
  in
  let print_feed db since =
    match D.changes_since db since with
    | Ok changes ->
        List.iter
          (fun c ->
            Printf.printf "b4 feed %d %s %s->%s\n" c.D.ch_seq
              c.D.ch_table (row_id c.D.ch_old)
              (row_id c.D.ch_new))
          changes
    | Error () -> print_endline "b4 feed err"
  in
  print_feed db4 0;
  let seq = D.change_seq db4 in
  let since_self =
    match D.changes_since db4 seq with
    | Ok v -> List.length v
    | Error () -> -1
  in
  let since_ahead =
    match D.changes_since db4 (seq + 1) with
    | Ok _ -> "ok"
    | Error () -> "err"
  in
  let stamps =
    D.mutation_stamp db4
      [ "session_message"; "session_v2"; "kv"; "project";
        "session_part" ]
  in
  Printf.printf "b4 seq %d self %d ahead %s stamps %s\n" seq
    since_self since_ahead
    (String.concat " " (List.map string_of_int stamps));
  let pre = D.change_seq db4 in
  die (D.savepoint db4 "sp");
  ignore
    (die
       (M.session_message_append db4 ~id:"m3" ~session_id:"s1"
          ~type_:"user" ~created:1002L ~data:"d3"));
  let mid = D.change_seq db4 in
  die (D.rollback_to db4 "sp");
  let after = D.change_seq db4 in
  let stale =
    match D.changes_since db4 pre with
    | Ok _ -> "ok"
    | Error () -> "err"
  in
  let fresh =
    match D.changes_since db4 after with
    | Ok v -> List.length v
    | Error () -> -1
  in
  die (D.release db4 "sp");
  Printf.printf
    "b4 rollback pre %d mid %d after %d stale %s fresh %d\n"
    pre mid after stale fresh;
  die (D.create_index db4 "session_message" "id");
  let probe_none =
    D.keyed_rows_opt db4 "session_message" "id" (D.Text "m2")
  in
  let tmpdir = Filename.temp_file "b4" "" in
  Sys.remove tmpdir;
  Unix.mkdir tmpdir 0o700;
  let main_path = Filename.concat tmpdir "main.db" in
  die (D.save db4 main_path);
  let loaded =
    match D.load main_path with
    | Ok d -> d
    | Error e -> failwith e
  in
  let probe_some =
    D.keyed_rows_opt loaded "session_message" "id" (D.Text "m2")
  in
  let meta =
    D.keyed_meta_opt loaded "session_message" "id" (D.Text "m2")
  in
  Printf.printf "b4 keyed none %b some %d meta %d\n"
    (probe_none = None)
    (match probe_some with
     | Some (Ok rows) -> List.length rows
     | _ -> -1)
    (match meta with
     | Some (Ok rows) -> List.length rows
     | _ -> -1);
  let aux_path = Filename.concat tmpdir "aux.db" in
  die (D.attach_db db4 ~name:"aux" ~path:aux_path ());
  die (D.create_table_qualified db4 "aux.notes" [ "id"; "body" ]);
  die
    (D.insert_qualified db4 "aux.notes"
       [ D.Text "n1"; D.Text "hello" ]);
  die
    (D.insert_qualified db4 "main.kv"
       [ D.Text "b"; D.Text "vb"; D.Int 1L; D.Int 1L ]);
  let aux_rows = die (D.select_all_qualified db4 "aux.notes") in
  let dup_attach =
    D.attach_db db4 ~name:"AUX"
      ~path:(Filename.concat tmpdir "aux2.db") ()
  in
  let detach_main = D.detach_db db4 ~name:"main" in
  let no_schema = D.select_all_qualified db4 "nope.notes" in
  Printf.printf
    "b4 attach rows %d dup %s detach_main %s noschema %s\n"
    (List.length aux_rows) (show_err dup_attach)
    (show_err detach_main)
    (match no_schema with
     | Ok rows -> Printf.sprintf "Ok(%d)" (List.length rows)
     | Error e -> Printf.sprintf "Err(%S)" e);
  die (D.detach_db db4 ~name:"aux");
  let after_detach = D.select_all_qualified db4 "aux.notes" in
  Printf.printf "b4 detach after %s\n"
    (match after_detach with
     | Ok rows -> Printf.sprintf "Ok(%d)" (List.length rows)
     | Error e -> Printf.sprintf "Err(%S)" e);
  let sdb = D.open_db () in
  die (D.create_table sdb "defs" [ "id"; "v" ]);
  die (D.create_index sdb "defs" "id");
  D.watch_table_changes sdb "defs";
  die (D.insert sdb "defs" [ D.Text "a"; D.Int 1L ]);
  die (D.insert sdb "defs" [ D.Text "b"; D.Int 2L ]);
  let watermark = D.change_seq sdb in
  ignore
    (die
       (D.sync_rows sdb "defs" "id"
          [ [ D.Text "b"; D.Int 22L ]; [ D.Text "c"; D.Int 3L ] ]));
  print_feed sdb watermark;
  Printf.printf "b4 sync seq %d\n" (D.change_seq sdb)

ORACLE_EOF
  THREADS_DIR="$("$OCAMLC" -where)/threads"
  if "$OCAMLC" -I "$REPO/_build/default/lib" \
       -I "$REPO/_build/default/lib/.ocaml_opencode_lib.objs/byte" \
       -I "$THREADS_DIR" -o "$TMP/oracle" \
       unix.cma threads.cma "$CMA" "$TMP/oracle.ml" \
       2>"$TMP/oracle-build.err"; then
    CAML_LD_LIBRARY_PATH="$REPO/_build/default/lib" \
      "$TMP/oracle" > "$TMP/oracle.out"
    echo "$OUT" | grep -E '^(seq|dump|b4) ' > "$TMP/rattle-seq.out"
    diff "$TMP/oracle.out" "$TMP/rattle-seq.out"
    echo "ocaml oracle differential: ok ($(wc -l < "$TMP/oracle.out") seq/dump lines)"
  else
    echo "ocaml oracle differential: skipped (oracle build failed; stale _build?)"
    cat "$TMP/oracle-build.err" >&2
  fi
else
  echo "ocaml oracle differential: skipped (no ocamlc or prebuilt library)"
fi
echo "test_s4_domain: ok"

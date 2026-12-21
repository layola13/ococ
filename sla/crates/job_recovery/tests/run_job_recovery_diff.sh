#!/usr/bin/env bash
# job_recovery whole+object differential.
#
# Oracle: lib/job_recovery.ml + lib/json.ml extracted
# verbatim from git e5af7620 (181 baseline), compiled with
# tests/job_recovery_oracle.ml (ocamlopt, OCaml 4.14.1)
# against stub faces generated below (Message scripted
# now_ms clock queue; Background_jobs in-memory registry;
# Sqlite_store sql helpers verbatim with exec/query
# scripted queues logging every script, default Error --
# the s14pre stub behaviour when unscripted;
# Video_generation.video_path verbatim), run TWICE,
# byte-identical required. SLA:
# tests/job_recovery_harness.sla mirrors the oracle rows
# with the same scripts injected into JrWorld/JrTrackOps/
# JrSweepOps; dump-sa -> bear build-asm whole route and
# --object + runtime route. fn-size peak < 5000 and
# SA_HEAP_BYTES=1900000000 on every route.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/job_recovery"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-3-job_recovery}"
REV="${REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL job_recovery differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
git -C "$REPO_ROOT" show "$REV:lib/json.ml" > "$WORK/json.ml" \
  || fail "git extract json"
git -C "$REPO_ROOT" show "$REV:lib/job_recovery.ml" > "$WORK/job_recovery.ml" \
  || fail "git extract job_recovery"
cp "$CRATE/tests/job_recovery_oracle.ml" "$WORK/"
cat > "$WORK/message.ml" <<'MLEOF'
(* Oracle stub: Message.now_ms as a scripted clock queue
   (empty queue reads 0). Only the face job_recovery uses. *)
let clock : int64 list ref = ref []
let set_clock xs = clock := xs
let now_ms () =
  match !clock with
  | [] -> 0L
  | x :: rest ->
      clock := rest;
      x
MLEOF
cat > "$WORK/background_jobs.ml" <<'MLEOF'
(* Oracle stub: Background_jobs job/status shapes from
   lib/background_jobs.ml at e5af7620; register builds an
   in-memory job (dedup/prepend by id, as the original),
   settle flips status only from Running. started_at /
   completed_at are 0. (the SLA registry clock stays 0).
   No shell/event side effects. *)
type kind = Shell | Image | Video
type status = Running | Completed | Error_status | Cancelled
let kind_to_string = function
  | Shell -> "shell"
  | Image -> "image"
  | Video -> "video"
let status_to_string = function
  | Running -> "running"
  | Completed -> "completed"
  | Error_status -> "error"
  | Cancelled -> "cancelled"
type job = {
  id : string;
  session_id : string;
  kind : kind;
  command : string option;
  path : string option;
  model : string option;
  persistent : bool;
  notification_id : string option;
  mutable status : status;
  mutable body : string;
  mutable quiet_cancelled : bool;
  mutable claimed : bool;
  started_at : float;
  mutable completed_at : float option;
  cancel : unit -> unit;
  poll : unit -> (status * string) option;
  notice_metadata : (string * Json.t) list ref;
}
let counter = ref 0
let jobs : job list ref = ref []
let last_job : job option ref = ref None
let register ~session_id ~kind ?command ?path ?model ?id
    ?notification_id ?(persistent = false)
    ?(cancel = fun () -> ()) ?(poll = fun () -> None)
    ?(notice_metadata = ref []) () =
  let id =
    match id with
    | Some id -> id
    | None ->
        incr counter;
        Printf.sprintf "job_%s_%d" (kind_to_string kind) !counter
  in
  let job =
    { id; session_id; kind; command; path; model; persistent;
      notification_id; status = Running; body = "";
      quiet_cancelled = false; claimed = false; started_at = 0.;
      completed_at = None; cancel; poll; notice_metadata }
  in
  jobs := job :: List.filter (fun j -> j.id <> id) !jobs;
  last_job := Some job;
  job
let settle job status body =
  if job.status = Running then begin
    job.status <- status;
    job.body <- body;
    job.completed_at <- Some 0.
  end
MLEOF
cat > "$WORK/sqlite_store.ml" <<'MLEOF'
(* Oracle stub: Sqlite_store sql literal helpers copied
   from lib/sqlite_store.ml at e5af7620; exec/query are
   scripted queues logging every script (default Error
   when unscripted, the s14pre stub behaviour; no sqlite3
   subprocess). *)
let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf
let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let sql_text_opt = function None -> "NULL" | Some s -> sql_text s
let sql_int64 v = Int64.to_string v
type t = { path : string }
type error = Stub_error of string
let exec_script : bool list ref = ref []
let query_script : (bool * string option list list) list ref = ref []
let exec_log : string list ref = ref []
let query_log : string list ref = ref []
let exec _store script : (string list, error) result =
  exec_log := script :: !exec_log;
  match !exec_script with
  | [] -> Error (Stub_error "job_recovery oracle stub: no db")
  | true :: rest ->
      exec_script := rest;
      Ok []
  | false :: rest ->
      exec_script := rest;
      Error (Stub_error "job_recovery oracle stub: scripted error")
let query _store columns rest : (string option list list, error) result =
  query_log :=
    (String.concat "," columns ^ "|" ^ rest) :: !query_log;
  match !query_script with
  | [] -> Error (Stub_error "job_recovery oracle stub: no db")
  | (true, rows) :: rest_q ->
      query_script := rest_q;
      Ok rows
  | (false, _) :: rest_q ->
      query_script := rest_q;
      Error (Stub_error "job_recovery oracle stub: scripted error")
MLEOF
cat > "$WORK/video_generation.ml" <<'MLEOF'
(* Oracle stub: Video_generation.video_path copied
   verbatim from lib/video_generation.ml at e5af7620. *)
let video_path file index =
  if index = 0 then file
  else
    let windows =
      let len = String.length file in
      (len >= 3
       && ((file.[0] >= 'A' && file.[0] <= 'Z')
          || (file.[0] >= 'a' && file.[0] <= 'z'))
       && file.[1] = ':'
       && (file.[2] = '\\' || file.[2] = '/'))
      || (len >= 2 && file.[0] = '\\' && file.[1] = '\\')
      || (len >= 2 && file.[0] = '/' && file.[1] = '/')
    in
    let extension =
      if windows then
        let rec last_sep i =
          if i < 0 then -1
          else if file.[i] = '\\' || file.[i] = '/' then i
          else last_sep (i - 1)
        in
        let sep = last_sep (String.length file - 1) in
        let base =
          String.sub file (sep + 1) (String.length file - sep - 1)
        in
        if base = "." || base = ".." then ""
        else
          match String.rindex_opt base '.' with
          | Some 0 -> ""
          | Some dot -> String.sub base dot (String.length base - dot)
          | None -> ""
      else Filename.extension file
    in
    String.sub file 0 (String.length file - String.length extension)
    ^ Printf.sprintf "-%d" index ^ extension
MLEOF
step "build oracle"
timeout 300 "$OCAMLOPT" -thread -I "$WORK" -o "$WORK/oracle" unix.cmxa threads.cmxa \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/background_jobs.ml" \
  "$WORK/sqlite_store.ml" "$WORK/video_generation.ml" \
  "$WORK/job_recovery.ml" "$WORK/job_recovery_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
timeout 120 "$WORK/oracle" > "$EVIDENCE/oracle_run1.txt" 2> "$EVIDENCE/oracle_run1.err" \
  || { tail -5 "$EVIDENCE/oracle_run1.err"; fail "oracle run1"; }
timeout 120 "$WORK/oracle" > "$EVIDENCE/oracle_run2.txt" 2> "$EVIDENCE/oracle_run2.err" \
  || { tail -5 "$EVIDENCE/oracle_run2.err"; fail "oracle run2"; }
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"

# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/job_recovery_harness.sla") > "$WORK/unit.sa" \
  2> "$EVIDENCE/dump.err" \
  || { tail -5 "$EVIDENCE/dump.err"; fail "dump-sa"; }
python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PYEOF' \
  || fail "fn-size peak >= 5000"
import re, sys
peak, peak_fn, cur, cnt = 0, "", None, 0
for line in open(sys.argv[1]).read().splitlines():
    mm = re.match(r"@([A-Za-z_][\w]*)\(", line)
    if mm and line.rstrip().endswith(":"):
        if cur is not None and cnt > peak:
            peak, peak_fn = cnt, cur
        cur, cnt = mm.group(1), 0
    elif cur is not None and line.strip():
        cnt += 1
if cur is not None and cnt > peak:
    peak, peak_fn = cnt, cur
open(sys.argv[2], "w").write(f"fn-size peak {peak} ({peak_fn})\n")
print(f"fn-size peak {peak} ({peak_fn})")
sys.exit(0 if peak < 5000 else 1)
PYEOF

heap_patch() {
  python3 - "$1" <<'PYEOF'
import re, sys
s = open(sys.argv[1]).read()
s = re.sub(r"SA_HEAP_BYTES,\s*\d+", "SA_HEAP_BYTES, 1900000000", s)
open(sys.argv[1], "w").write(s)
PYEOF
}

run_sla() { # $1=bin $2=out
  timeout 120 "$1" > "$2" 2> "$2.err" \
    || { tail -5 "$2.err"; fail "run $1"; }
}

# ---- whole route ----
step "build-asm whole"
timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build_whole.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_whole.log"; fail "build whole"; }
heap_patch "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || fail "link whole"
run_sla "$WORK/unit.bin" "$EVIDENCE/sla_whole.txt"

# ---- object route ----
step "build-asm object"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
sig = "i64"
for line in lines:
    mm = re.match(r"@(?:fn )?main\(\) -> (\S+?):?$", line)
    if mm:
        sig = mm.group(1)
externs, seen = [], set()
for line in lines:
    if line.startswith("@extern "):
        name = line.split("(")[0]
        if name not in seen:
            seen.add(name)
            externs.append(line)
open(sys.argv[2], "w").write(
    "// generated: runtime externs + main real signature\n"
    f"@extern main() -> {sig}\n" + "\n".join(externs) + "\n")
PYEOF
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" > "$EVIDENCE/build_runtime.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_runtime.log"; fail "build runtime"; }
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" || fail "as runtime"
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" > "$EVIDENCE/build_object.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_object.log"; fail "build object"; }
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" \
  && ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "link object"
run_sla "$WORK/unit_object.bin" "$EVIDENCE/sla_object.txt"

# ---- verdict ----
ok=1
for side in sla_whole sla_object; do
  if ! diff -u "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/$side.txt" \
       > "$EVIDENCE/diff_$side.txt"; then
    ok=0
    echo "MISMATCH $side:"; head -60 "$EVIDENCE/diff_$side.txt"
  fi
done
lines=$(wc -l < "$EVIDENCE/oracle_run1.txt")
if [ "$ok" = 1 ]; then
  echo "PASS job_recovery whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"

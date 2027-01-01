#!/usr/bin/env bash
# Build the openairouter independent plugin executable.
# Copies lib/json.ml and lib/system_prompt.ml into a stage dir (the
# system prompt is reused verbatim so the free-model gateway sees the
# opencode prompt shape; only the Platform dependency is stubbed with
# the build machine's platform, matching native-runner builds).
set -euo pipefail
cd "$(dirname "$0")"

EXE="$(ocamlopt -config | sed -n 's/^ext_exe: *//p' | tr -d '\r')"
if [ -n "${OCOC_LIB:-}" ]; then
  LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then
  LIB="../../lib"
else
  LIB="./lib"
fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/system_prompt.ml" openairouter.ml "$stage/"
case "$(uname -s)" in
  Darwin) PLATFORM=darwin ;;
  Linux) PLATFORM=linux ;;
  MINGW*|MSYS*|CYGWIN*) PLATFORM=win32 ;;
  *) PLATFORM=linux ;;
esac
# system_prompt.ml's only Platform dependency:
#   let platform = Platform.node_platform
sed -i.bak "s/let platform = Platform.node_platform/let platform = \"$PLATFORM\"/" \
  "$stage/system_prompt.ml"
rm -f "$stage/system_prompt.ml.bak"
# The tail of system_prompt.ml (builtin_sources onwards) depends on
# lib/instructions.ml; openairouter only needs make/apply_optimize/
# builtin_instructions, so truncate before builtin_sources. Fail
# loudly if the upstream layout moved.
awk '/^\(\* Built-in instruction sources/{exit} {print}' \
  "$stage/system_prompt.ml" > "$stage/system_prompt.trunc.ml"
mv "$stage/system_prompt.trunc.ml" "$stage/system_prompt.ml"
if grep -q 'Instructions\.' "$stage/system_prompt.ml"; then
  echo "build.sh: system_prompt.ml layout changed; truncation point stale" >&2
  exit 1
fi
grep -q 'let builtin_instructions' "$stage/system_prompt.ml" || {
  echo "build.sh: builtin_instructions missing after truncation" >&2; exit 1; }
# identity / worktree_hint live after the truncation point but have no
# Instructions dependency; extract them verbatim so the system parts
# match the core assembly exactly.
# Strip CR first: a Windows (CRLF) checkout makes the blank
# line "\r", so the /^$/ range end never matches and both
# extractions run to EOF, duplicating later definitions
# (catalog_entry) in the staged file.
tr -d '\r' < "$LIB/system_prompt.ml" > "$stage/system_prompt.full.ml"
awk '/^let identity /,/^$/' "$stage/system_prompt.full.ml" >> "$stage/system_prompt.ml"
awk '/^let worktree_hint/,/^$/' "$stage/system_prompt.full.ml" >> "$stage/system_prompt.ml"
rm -f "$stage/system_prompt.full.ml"
grep -q 'let identity' "$stage/system_prompt.ml" || {
  echo "build.sh: identity extraction failed" >&2; exit 1; }
grep -q 'let worktree_hint' "$stage/system_prompt.ml" || {
  echo "build.sh: worktree_hint extraction failed" >&2; exit 1; }
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/openairouter$EXE" \
  unix.cmxa threads.cmxa str.cmxa json.ml system_prompt.ml openairouter.ml)
chmod +x "openairouter$EXE"
echo "built: openairouter$EXE"

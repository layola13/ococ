#!/usr/bin/env bash
# Release stage guard (duck-db phase 174 + 198).
#
# Usage: release/stage-guard.sh <stage-dir> <opencode-name> <duck-name> <sqrequest-name>
#
# Fails (exit 1, explicit message) when:
#   - a bundled sqlite3/sqlite3.exe is anywhere in the stage
#     (phase 174: never ship the fallback duck replaced), or
#   - any of the three staged binaries (opencode, the
#     standalone duck database binary, sqrequest) is missing
#     or not executable under <stage-dir>/package/bin
#     (phase 198: ococ auto-spawn prefers the sibling duck;
#     a stage without it is not the packaged shape, even
#     though ococ would still work via its self fallback).
# Kept as its own script so tests can run the guard directly
# on synthetic stages (positive and negative cases).
set -u

if [ $# -ne 4 ]; then
    echo "Usage: release/stage-guard.sh <stage-dir> <opencode-name> <duck-name> <sqrequest-name>" >&2
    exit 2
fi
stage="$1"
installed_binary="$2"
duck_installed="$3"
sq_installed="$4"

bundled_sqlite3=$(find "$stage" \( -name 'sqlite3' -o -name 'sqlite3.exe' \) -print)
if [ -n "$bundled_sqlite3" ]; then
    echo "Error: bundled sqlite3 in release stage: $bundled_sqlite3" >&2
    exit 1
fi
for staged_binary in "$installed_binary" "$duck_installed" "$sq_installed"; do
    if [ ! -x "$stage/package/bin/$staged_binary" ]; then
        echo "Error: release stage missing executable $staged_binary (stage must contain opencode, duck and sqrequest)" >&2
        exit 1
    fi
done
echo "Stage guard ok: $installed_binary, $duck_installed, $sq_installed present, no bundled sqlite3"

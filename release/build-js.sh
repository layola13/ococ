#!/usr/bin/env bash
# Build the JS-target artifact (compile-time target selection,
# muse ruling 2026-12-19 DM 68366; user order 2026-12-19, an
# explicit opt-in exception to the no-JS direction in AGENTS.md).
#
# Pipeline: OCaml -> SA (komodo ocaml-sa frontend) -> JS
# (ocaml-sci emit_js, sunny-js branch). The artifact is a plain
# .mjs run by a JS runtime (node); the default native build
# (release/build.sh) is unchanged, and `opencode --js` on a
# native binary only forward-launches this artifact.
#
# Usage:
#   OCAML_SA_FRONTEND=/path/to/ocaml-sa/bin/main.exe \
#   OCAML_SCI=/path/to/ocaml-sci/bin/main.exe \
#   release/build-js.sh [--out dist/opencode.mjs] [--sample NAME]
#
# Without --sample this compiles the ococ lib+bin units as one
# multi-file project. Full-program characterization (measured
# 2026-12-19): stock ocamlc compiles all lib units + bin/main.ml
# clean once the threads/notty include dirs, the synthesized
# Ocaml_opencode_lib wrapper and the vendored-library .cmi set
# are in place (all three handled below). The frontend first
# stopped at shell_select.ml:8 (ocaml_uname_field missing from
# its primitive table); komodo landed the row in frontend main
# ab65a43 and the frontend then emits the whole program as one
# 194382652-byte .sa, which the backend refuses at its default
# 64MiB SA_MAX_SOURCE_BYTES source cap -- the script raises the
# cap for the backend stages below. The proven surface is
# samples/js-sa/ (16 differential samples byte-exact vs stock
# OCaml); the script fails loud at whichever stage breaks
# instead of emitting a partial artifact. --sample NAME builds
# one samples/js-sa sample through the same pipeline (the
# proven path).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist/opencode.mjs"
SAMPLE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) OUT="${2:?--out requires a path argument}"; shift 2 ;;
        --sample) SAMPLE="${2:?--sample requires a name argument}"; shift 2 ;;
        -h|--help)
            sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "build-js.sh: unknown argument $1" >&2; exit 2 ;;
    esac
done

FRONTEND="${OCAML_SA_FRONTEND:-}"
BACKEND="${OCAML_SCI:-}"
if [[ -z "$FRONTEND" || ! -x "$FRONTEND" ]]; then
    echo "build-js.sh: set OCAML_SA_FRONTEND to the komodo ocaml-sa frontend binary (layola13/ocaml-sa, bin/main.exe)" >&2
    exit 1
fi
if [[ -z "$BACKEND" || ! -x "$BACKEND" ]]; then
    echo "build-js.sh: set OCAML_SCI to the ocaml-sci binary with emit_js (sunny-js branch, bin/main.exe)" >&2
    exit 1
fi

# The frontend and backend recurse over whole-program .sa files;
# the default 8MiB stack is not enough at ococ scale, and the
# backend check on the 194MB whole-program .sa overflows even
# 256MiB (measured 2026-12-19, frontend ab65a43).
ulimit -s 1048576 || true

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$(dirname "$OUT")"

if [[ -n "$SAMPLE" ]]; then
    SRC="$ROOT/samples/js-sa/$SAMPLE.ml"
    if [[ ! -f "$SRC" ]]; then
        # Multi-file sample (project_src/): units in dependency
        # order with stock-ocamlc .cmi files, as in run_diff.py.
        if [[ -d "$ROOT/samples/js-sa/${SAMPLE}_src" ]]; then
            cp "$ROOT/samples/js-sa/${SAMPLE}_src"/* "$WORK"/
            (cd "$WORK" && ocamlc -c ledger.mli ledger.ml report.ml main.ml)
            (cd "$WORK" && "$FRONTEND" -I . ledger.ml report.ml main.ml \
                -o "$WORK/$SAMPLE.sa")
        else
            echo "build-js.sh: no sample $SAMPLE under samples/js-sa/" >&2
            exit 1
        fi
    else
        "$FRONTEND" "$SRC" -o "$WORK/$SAMPLE.sa"
    fi
    "$BACKEND" check "$WORK/$SAMPLE.sa"
    "$BACKEND" build-js "$WORK/$SAMPLE.sa" -o "$OUT"
    echo "build-js.sh: wrote $OUT (sample $SAMPLE)"
    exit 0
fi

# Full program: every lib unit plus bin/main.ml, dependency order
# from ocamldep, .cmi files from stock ocamlc (the frontend
# type-checks through compiler-libs and needs them), one .sa,
# then emit_js. Proven end to end 2026-12-19 (461MB artifact,
# node --version/--help rc0, help matrix 21/21); deep smoke
# reaches the sqlite store spawn, where pipe/dup2/fcntl/
# lockf/waitpid now have real JS shapes but fork answers
# ENOSYS loud (no honest fork in synchronous JS), so the
# store spawn fails named instead of faking success.
cp "$ROOT"/lib/*.ml "$ROOT"/lib/*.mli "$WORK"/ 2>/dev/null || true
cp "$ROOT"/bin/main.ml "$WORK"/
# bin/main.ml addresses the dune wrapped library as
# Ocaml_opencode_lib.<Unit>; in this flat copy, synthesize the
# wrapper as module aliases over every lib unit (measured
# 2026-12-19: without it ocamlc dies "Unbound module
# Ocaml_opencode_lib" at main.ml). ocamldep then orders the
# wrapper after the units and main after the wrapper.
: > "$WORK/ocaml_opencode_lib.ml"
for f in "$ROOT"/lib/*.ml; do
    base="$(basename "$f" .ml)"
    mod="$(printf '%s' "$base" | sed 's/^./\U&/')"
    echo "module $mod = $mod" >> "$WORK/ocaml_opencode_lib.ml"
done
cd "$WORK"
# lib/dune links unix + threads + notty (+ uutf/uucp transitively);
# their .cmi files live in subdirs of `ocamlc -where`, so both
# ocamlc (for the .cmi files the frontend type-checks through)
# and the frontend need the same -I set. Missing it dies at
# file_mutation.ml with "Unbound module Mutex" (measured
# 2026-12-19, first full-program run).
WHERE="$(ocamlc -where)"
INCLUDES="-I ."
for sub in threads notty notty/unix notty/.private uutf uucp; do
    [[ -d "$WHERE/$sub" ]] && INCLUDES="$INCLUDES -I $WHERE/$sub"
done
# The frontend compiles vendored notty/uutf from its own
# libraries/ tree and refuses to start without their .cmi set
# (measured 2026-12-19: "program uses the vendored library unit
# Uutf but the library .cmi files have not been built"). Mirror
# compile.sh's prepare_libraries: build the .cmi set from the
# vendored .mli files, export OCAML_SA_LIBRARY_CMI, and put it
# first on the include path so ocamlc type-checks the project
# against the same interfaces the frontend will emit code for.
FE_ROOT="$(cd "$(dirname "$FRONTEND")/../../.." && pwd)"
if [[ -d "$FE_ROOT/libraries" ]]; then
    LIB_CMI="$WORK/ocaml-sa-libraries"
    mkdir -p "$LIB_CMI"
    for m in uutf/uutf notty/notty_uucp_data notty/notty_uucp \
             notty/notty_grapheme_cluster notty/notty notty/notty_unix; do
        ocamlc -c -no-keep-locs -I "$LIB_CMI" \
            -o "$LIB_CMI/$(basename "$m").cmi" \
            "$FE_ROOT/libraries/$m.mli"
    done
    export OCAML_SA_LIBRARY_CMI="$LIB_CMI"
    INCLUDES="-I $LIB_CMI $INCLUDES"
fi
# shellcheck disable=SC2046
ORDER="$(ocamldep -sort $(ls *.ml) 2>/dev/null || true)"
if [[ -z "$ORDER" ]]; then
    echo "build-js.sh: ocamldep could not order the ococ units" >&2
    exit 1
fi
# shellcheck disable=SC2086
ocamlc $INCLUDES -c $(ls *.mli 2>/dev/null) $ORDER
# shellcheck disable=SC2086
"$FRONTEND" $INCLUDES $ORDER -o "$WORK/opencode.sa"
# Whole-program .sa is ~194MB, over the backend's default 64MiB
# source cap (measured 2026-12-19, frontend ab65a43).
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
"$BACKEND" check "$WORK/opencode.sa"
if [ -n "${BUILD_JS_KEEP_SA:-}" ]; then cp "$WORK/opencode.sa" "$BUILD_JS_KEEP_SA"; fi
"$BACKEND" build-js "$WORK/opencode.sa" -o "$OUT"
echo "build-js.sh: wrote $OUT"

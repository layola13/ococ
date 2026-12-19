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
# multi-file project. That full-program JS build is NOT yet
# proven end to end (the proven surface is samples/js-sa/, 12
# differential samples byte-exact vs stock OCaml); the script
# fails loud at whichever stage breaks instead of emitting a
# partial artifact. --sample NAME builds one samples/js-sa
# sample through the same pipeline (the proven path).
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
# the default 8MiB stack is not enough at ococ scale.
ulimit -s 262144 || true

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
# then emit_js. Unproven at this scale; fail loud, no partials.
cp "$ROOT"/lib/*.ml "$ROOT"/lib/*.mli "$WORK"/ 2>/dev/null || true
cp "$ROOT"/bin/main.ml "$WORK"/
cd "$WORK"
# shellcheck disable=SC2046
ORDER="$(ocamldep -sort $(ls *.ml) 2>/dev/null || true)"
if [[ -z "$ORDER" ]]; then
    echo "build-js.sh: ocamldep could not order the ococ units" >&2
    exit 1
fi
# shellcheck disable=SC2086
ocamlc -c $(ls *.mli 2>/dev/null) $ORDER
# shellcheck disable=SC2086
"$FRONTEND" -I . $ORDER -o "$WORK/opencode.sa"
"$BACKEND" check "$WORK/opencode.sa"
"$BACKEND" build-js "$WORK/opencode.sa" -o "$OUT"
echo "build-js.sh: wrote $OUT"

#!/usr/bin/env bash
# Build the independent cxu-savmtool plugin executables:
# server + tui (thin: config/registration only) and cxu-savm
# (execution engine + native tree-sitter grammars, spawned
# on demand). OFF state loads no grammar anywhere.
set -euo pipefail
cd "$(dirname "$0")"

# Native Windows (mingw) ocamlopt emits <name>.exe and Windows
# only launches executables with their extension, so every
# output name carries the toolchain's ext_exe suffix (.exe on
# Win32, empty elsewhere); the host resolves server[.exe] /
# tui[.exe] to match (lib/plugin_ocaml.ml).
EXE="$(ocamlopt -config | sed -n 's/^ext_exe: *//p' | tr -d '\r')"
# in-repo lib preferred; packaged tarball carries ./lib
if [ -n "${OCOC_LIB:-}" ]; then LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then LIB="../../lib"
else LIB="./lib"; fi
# Paths handed to native tools (mingw cc, ocamlopt link of
# TS_OBJECTS) must not be cygwin paths: under the opam cygwin
# bash on Windows, mktemp -d is /tmp/tmp.XXX and the native
# cc1.exe cannot open it ("cc1.exe: fatal error:
# /tmp/tmp.XXX/savm_treesitter_fallback.c: No such file or
# directory", windows run 52068262299). cygpath -m gives the
# mixed C:/... form both cygwin bash and native tools accept;
# elsewhere this is the identity.
native_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    printf '%s\n' "$1"
  fi
}
stage="$(native_path "$(mktemp -d)")"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" savm_config.ml savm_treesitter.ml \
   savm_common.ml server.ml tui.ml cxu_savm.ml "$stage/"

# thin parts: no engine, no tree-sitter
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part$EXE" unix.cmxa \
    threads.cmxa str.cmxa json.ml plugin_sdk.ml savm_config.ml "$part.ml")
  chmod +x "$part$EXE"
done

# engine: native tree-sitter runtime + grammars. Sources are
# fetched pinned+sha256 into a cache outside the repo
# (fetch-treesitter.sh); generated parser.c is never
# committed. Fetch failure degrades loudly to a no-grammar
# stub: AST actions then use the labeled lexer fallback.
TS_OBJECTS=""
# mingw toolchain may only ship x86_64-w64-mingw32-gcc (no cc)
CC="${CC:-cc}"
command -v "$CC" >/dev/null 2>&1 || CC=x86_64-w64-mingw32-gcc
if TS_SOURCES="$(./fetch-treesitter.sh 2>"$stage/ts-fetch.log")"; then
  TS_INCLUDE="$(dirname "$(echo "$TS_SOURCES" | head -1)")/../include"
  ocaml_include="$(native_path "$(ocamlc -where)")"
  echo "build: tree-sitter grammars from cache (fetch-treesitter.sh)" >&2
  ts_i=0
  for src in $TS_SOURCES savm_treesitter_stubs.c; do
    ts_i=$((ts_i + 1))
    # Object name must not be derived from the full source
    # path: on Windows $src is the mixed D:/... cache form,
    # so flattening '/' to '_' leaves a "D:_a_..._parser.o"
    # file name whose colon is illegal in a Win32 path
    # component (parsed as an NTFS alternate data stream);
    # mingw cc exits 0 but no such object file exists, and
    # the link then fails on every grammar object (windows
    # run 52070412662, once the tar drive-colon fix let the
    # fetch actually extract). Index + basename is unique
    # (many parser.c/scanner.c), colon-free and short.
    obj="$stage/ts-$ts_i-$(basename "$src" .c).o"
    "$CC" -O2 -fPIC -I"$TS_INCLUDE" -I"$(dirname "$src")" \
      -I"$ocaml_include" -c "$src" -o "$obj"
    if [ ! -f "$obj" ]; then
      echo "build: ERROR compiler produced no object $obj for $src" >&2
      exit 1
    fi
    TS_OBJECTS="$TS_OBJECTS $obj"
  done
else
  echo "build: WARNING tree-sitter fetch failed; cxu-savm built WITHOUT grammars (AST actions degrade to labeled lexer fallback)" >&2
  cat "$stage/ts-fetch.log" >&2 || true
  cat > "$stage/savm_treesitter_fallback.c" <<'EOF'
#include <caml/mlvalues.h>
#include <caml/memory.h>
CAMLprim value caml_savm_ts_available(value unit) {
  CAMLparam1(unit);
  CAMLreturn(Val_emptylist);
}
CAMLprim value caml_savm_ts_parse(value language, value source) {
  CAMLparam2(language, source);
  CAMLreturn(Val_none);
}
EOF
  "$CC" -O2 -fPIC -I"$(native_path "$(ocamlc -where)")" \
    -c "$stage/savm_treesitter_fallback.c" \
    -o "$stage/savm_treesitter_fallback.o"
  TS_OBJECTS="$stage/savm_treesitter_fallback.o"
fi

(cd "$stage" && ocamlopt -thread -o "$OLDPWD/cxu-savm$EXE" unix.cmxa \
  threads.cmxa str.cmxa json.ml savm_config.ml savm_treesitter.ml \
  savm_common.ml cxu_savm.ml $TS_OBJECTS)
chmod +x "cxu-savm$EXE"
echo "built: server$EXE tui$EXE cxu-savm$EXE"
ls -la "server$EXE" "tui$EXE" "cxu-savm$EXE"

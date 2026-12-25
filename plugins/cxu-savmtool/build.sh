#!/usr/bin/env bash
# Build the independent cxu-savmtool plugin executables:
# server + tui (thin: config/registration only) and cxu-savm
# (execution engine + native tree-sitter grammars, spawned
# on demand). OFF state loads no grammar anywhere.
set -euo pipefail
cd "$(dirname "$0")"
# in-repo lib preferred; packaged tarball carries ./lib
if [ -n "${OCOC_LIB:-}" ]; then LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then LIB="../../lib"
else LIB="./lib"; fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" savm_config.ml savm_treesitter.ml \
   savm_common.ml server.ml tui.ml cxu_savm.ml "$stage/"

# thin parts: no engine, no tree-sitter
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part" unix.cmxa \
    threads.cmxa str.cmxa json.ml plugin_sdk.ml savm_config.ml "$part.ml")
  chmod +x "$part"
done

# engine: native tree-sitter runtime + grammars. Sources are
# fetched pinned+sha256 into a cache outside the repo
# (fetch-treesitter.sh); generated parser.c is never
# committed. Fetch failure degrades loudly to a no-grammar
# stub: AST actions then use the labeled lexer fallback.
TS_OBJECTS=""
if TS_SOURCES="$(./fetch-treesitter.sh 2>"$stage/ts-fetch.log")"; then
  TS_INCLUDE="$(dirname "$(echo "$TS_SOURCES" | head -1)")/../include"
  ocaml_include="$(ocamlc -where)"
  echo "build: tree-sitter grammars from cache (fetch-treesitter.sh)" >&2
  for src in $TS_SOURCES savm_treesitter_stubs.c; do
    obj="$stage/$(echo "$src" | tr '/' '_' | sed 's/\.c$/.o/')"
    cc -O2 -fPIC -I"$TS_INCLUDE" -I"$(dirname "$src")" \
      -I"$ocaml_include" -c "$src" -o "$obj"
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
  cc -O2 -fPIC -I"$(ocamlc -where)" \
    -c "$stage/savm_treesitter_fallback.c" \
    -o "$stage/savm_treesitter_fallback.o"
  TS_OBJECTS="$stage/savm_treesitter_fallback.o"
fi

(cd "$stage" && ocamlopt -thread -o "$OLDPWD/cxu-savm" unix.cmxa \
  threads.cmxa str.cmxa json.ml savm_config.ml savm_treesitter.ml \
  savm_common.ml cxu_savm.ml $TS_OBJECTS)
chmod +x cxu-savm
echo "built: server tui cxu-savm"
ls -la server tui cxu-savm

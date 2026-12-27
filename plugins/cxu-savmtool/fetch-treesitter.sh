#!/usr/bin/env bash
# Fetch pinned tree-sitter runtime + grammar sources for the
# cxu-savmtool AST actions. Generated parser.c files are NOT
# committed to the repo; they are downloaded from github.com
# (pre-approved host), sha256-verified, and cached outside
# the source tree. Prints the list of C sources to compile
# (one per line) on stdout; diagnostics on stderr.
# Exit non-zero on any fetch/verify failure so build.sh can
# degrade loudly to the lexer fallback instead of faking AST.
set -euo pipefail

CACHE="${CXU_TREESITTER_CACHE:-}"
if [ -z "$CACHE" ]; then
  if [ -d "$HOME/workspace" ]; then
    CACHE="$HOME/workspace/.cache/cxu-treesitter"
  else
    CACHE="$(cd "$(dirname "$0")" && pwd)/.treesitter-cache"
  fi
fi
# Under the opam cygwin bash on Windows the cache path is a
# cygwin path (/cygdrive/d/...), which the native curl.exe
# cannot write to and the native mingw cc cannot read the
# printed sources from (windows run 52068262299: fetch failed
# on the first tarball, then the fallback compile died on a
# /tmp path). cygpath -m gives the mixed C:/... form cygwin
# bash/tar/sha256sum and native curl/cc all accept; elsewhere
# this is the identity.
if command -v cygpath >/dev/null 2>&1; then
  CACHE="$(cygpath -m "$CACHE")"
fi
mkdir -p "$CACHE/dl" "$CACHE/src"

# macOS ships shasum, not sha256sum
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# name repo tag sha256
SPECS="
runtime tree-sitter/tree-sitter v0.25.10 ad5040537537012b16ef6e1210a572b927c7cdc2b99d1ee88d44a7dcdc3ff44c
bash tree-sitter/tree-sitter-bash v0.25.1 2e785a761225b6c433410ef9c7b63cfb0a4e83a35a19e0f2aec140b42c06b52d
javascript tree-sitter/tree-sitter-javascript v0.25.0 9712fc283d3dc01d996d20b6392143445d05867a7aad76fdd723824468428b86
typescript tree-sitter/tree-sitter-typescript v0.23.2 2c4ce711ae8d1218a3b2f899189298159d672870b5b34dff5d937bed2f3e8983
python tree-sitter/tree-sitter-python v0.25.0 4609a3665a620e117acf795ff01b9e965880f81745f287a16336f4ca86cf270c
rust tree-sitter/tree-sitter-rust v0.24.0 79c9eb05af4ebcce8c40760fc65405e0255e2d562702314b813a5dec1273b9a2
go tree-sitter/tree-sitter-go v0.25.0 2dc241b97872c53195e01b86542b411a3c1a6201d9c946c78d5c60c063bba1ef
json tree-sitter/tree-sitter-json v0.24.8 acf6e8362457e819ed8b613f2ad9a0e1b621a77556c296f3abea58f7880a9213
toml tree-sitter-grammars/tree-sitter-toml v0.7.0 7d52a7d4884f307aabc872867c69084d94456d8afcdc63b0a73031a8b29036dc
yaml tree-sitter-grammars/tree-sitter-yaml v0.7.2 aeaff5731bb8b66c7054c8aed33cd5edea5f4cd2ac71654f3f6c2ba2073d8fac
zig tree-sitter-grammars/tree-sitter-zig v1.1.2 612d67059faa90ec7691e5d786d70d8f7c2c8b15b83de901b9b801122ad4cf25
ocaml tree-sitter/tree-sitter-ocaml v0.24.2 f6d91b01940e6764c2d587b9932b954922f42c3204ae5470557d1b7c3977a7ee
c tree-sitter/tree-sitter-c v0.24.1 25dd4bb3dec770769a407e0fc803f424ce02c494a56ce95fedc525316dcf9b48
cpp tree-sitter/tree-sitter-cpp v0.23.4 7a2c55afe3028f4105f25762ea58cc16537d1f5a1dcd9cca90410b3cd5d46051
java tree-sitter/tree-sitter-java v0.23.5 cb199e0faae4b2c08425f88cbb51c1a9319612e7b96315a174a624db9bf3d9f0
c_sharp tree-sitter/tree-sitter-c-sharp v0.23.1 c0b008dca3c6820604bf0853b9668ba034f9750d89d170ba834261e94e2cd917
"

echo "$SPECS" | while read -r name repo tag sha; do
  [ -n "$name" ] || continue
  tarball="$CACHE/dl/$name-$tag.tar.gz"
  fetch() {
    echo "fetch-treesitter: downloading $repo $tag" >&2
    curl -sfL --max-time 300 -o "$tarball.tmp" \
      "https://codeload.github.com/$repo/tar.gz/refs/tags/$tag"
    mv "$tarball.tmp" "$tarball"
  }
  [ -f "$tarball" ] || fetch
  actual="$(sha256_of "$tarball")"
  if [ "$actual" != "$sha" ]; then
    # corrupt/partial cache entry: drop and retry once
    echo "fetch-treesitter: sha256 mismatch for $name $tag, refetching" >&2
    rm -f "$tarball"
    fetch
    actual="$(sha256_of "$tarball")"
    if [ "$actual" != "$sha" ]; then
      echo "fetch-treesitter: sha256 mismatch for $name $tag: $actual != $sha" >&2
      exit 1
    fi
    rm -f "$CACHE/src/.extracted-$name-$tag"
  fi
  marker="$CACHE/src/.extracted-$name-$tag"
  if [ ! -f "$marker" ]; then
    # Archive via stdin: on Windows CACHE is the mixed
    # D:/... form and GNU tar reads a leading "D:" in the
    # archive name as a remote host ("Cannot connect to D",
    # run 52069524965 -- grammars silently dropped to the
    # lexer fallback). -C takes a plain directory, no colon
    # parsing, so the mixed form is fine there.
    tar xzf - -C "$CACHE/src" < "$tarball"
    touch "$marker"
  fi
done

S="$CACHE/src"
# runtime amalgamation + grammar parser/scanner sources.
# Languages align with the cxu web reference bundle
# (bash/go/javascript/json/python/rust/toml/tsx/typescript/
# yaml/zig) plus c/cpp/java/c_sharp (mapped but unpackaged
# in the reference) and ocaml + ocaml_interface (.ml/.mli).
cat <<EOF
$S/tree-sitter-0.25.10/lib/src/lib.c
$S/tree-sitter-bash-0.25.1/src/parser.c
$S/tree-sitter-bash-0.25.1/src/scanner.c
$S/tree-sitter-javascript-0.25.0/src/parser.c
$S/tree-sitter-javascript-0.25.0/src/scanner.c
$S/tree-sitter-typescript-0.23.2/typescript/src/parser.c
$S/tree-sitter-typescript-0.23.2/typescript/src/scanner.c
$S/tree-sitter-typescript-0.23.2/tsx/src/parser.c
$S/tree-sitter-typescript-0.23.2/tsx/src/scanner.c
$S/tree-sitter-python-0.25.0/src/parser.c
$S/tree-sitter-python-0.25.0/src/scanner.c
$S/tree-sitter-rust-0.24.0/src/parser.c
$S/tree-sitter-rust-0.24.0/src/scanner.c
$S/tree-sitter-go-0.25.0/src/parser.c
$S/tree-sitter-json-0.24.8/src/parser.c
$S/tree-sitter-toml-0.7.0/src/parser.c
$S/tree-sitter-toml-0.7.0/src/scanner.c
$S/tree-sitter-yaml-0.7.2/src/parser.c
$S/tree-sitter-yaml-0.7.2/src/scanner.c
$S/tree-sitter-zig-1.1.2/src/parser.c
$S/tree-sitter-ocaml-0.24.2/grammars/ocaml/src/parser.c
$S/tree-sitter-ocaml-0.24.2/grammars/ocaml/src/scanner.c
$S/tree-sitter-ocaml-0.24.2/grammars/interface/src/parser.c
$S/tree-sitter-ocaml-0.24.2/grammars/interface/src/scanner.c
$S/tree-sitter-c-0.24.1/src/parser.c
$S/tree-sitter-cpp-0.23.4/src/parser.c
$S/tree-sitter-cpp-0.23.4/src/scanner.c
$S/tree-sitter-java-0.23.5/src/parser.c
$S/tree-sitter-c-sharp-0.23.1/src/parser.c
$S/tree-sitter-c-sharp-0.23.1/src/scanner.c
EOF
echo "fetch-treesitter: cache $CACHE" >&2
# (sources printed above; build.sh verifies each exists)

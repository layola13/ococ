#!/bin/sh
# $1 = ocaml system string; $2 = output sexp; $3 = version script path
# Linux: phase 220 version script + phase 221 --gc-sections (see bin/dune)
case "$1" in
  *linux*)
    printf '(-ccopt "-Wl,--gc-sections" -ccopt "-Wl,--version-script=%s")\n' "$3" > "$2" ;;
  *)
    printf '()\n' > "$2" ;;
esac

#!/bin/sh
# $1 = ocaml system string; $2 = output sexp; $3 = version script path
case "$1" in
  *linux*)
    printf '(-ccopt "-Wl,--version-script=%s")\n' "$3" > "$2" ;;
  *)
    printf '()\n' > "$2" ;;
esac

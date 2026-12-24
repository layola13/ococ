(* Lite build compile flags, selected by environment (same pattern
   as bin/link_flags.ml): OCC_LITE_COMPACT=1 adds ocamlopt -compact
   (no cross-module inlining of large functions; text shrinks,
   descriptor/frametable counts unchanged). release/build.sh sets
   it for the lite package; dev/test builds stay uncompacted so
   performance work measures the full build's codegen. *)
let () =
  match Sys.getenv_opt "OCC_LITE_COMPACT" with
  | Some ("1" | "true" | "yes") -> print_string "(:standard -compact)"
  | _ -> print_string "(:standard)"

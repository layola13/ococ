(* Lite build compile flags, selected by environment (same pattern
   as bin/link_flags.ml): OCC_LITE_COMPACT=1 adds ocamlopt -compact
   (no cross-module inlining of large functions; text shrinks,
   descriptor/frametable counts unchanged). release/build.sh sets
   it for the lite package; dev/test builds stay uncompacted so
   performance work measures the full build's codegen.

   arm64 exception (argv: architecture, from dune): -compact
   overflows the arm64 tbnz (+/-32KB) / b.cond (+/-1MB) branch
   range in the 1.38MB lib/tui_app.ml (camlasm fixup out of
   range on darwin-arm64 and linux-arm64 lite10), so arm64
   builds never get -compact. *)
let () =
  let arch = if Array.length Sys.argv > 1 then Sys.argv.(1) else "" in
  let arm64 = arch = "arm64" || arch = "aarch64" in
  match Sys.getenv_opt "OCC_LITE_COMPACT" with
  | Some ("1" | "true" | "yes") when not arm64 ->
      print_string "(:standard -compact)"
  | _ -> print_string "(:standard)"

(* C stub flags, selected by environment (see dune):
   - Win32: no -fPIC (mingw).
   - OCC_STATIC=1 (musl-static Android): SQ_STATIC_DECODE
     links brotli/zstd decoders directly instead of dlopen,
     which a static binary cannot do for bionic/musl .so files
     on Android. *)
let () =
  let arch = if Array.length Sys.argv > 1 then Sys.argv.(1) else "" in
  let win32 = Sys.os_type = "Win32" in
  let static =
    match Sys.getenv_opt "OCC_STATIC" with
    | Some ("1" | "true" | "yes") -> true
    | _ -> false
  in
  (* Explicit -O2 + hardening, mirroring lib/c_flags.ml:
     foreign_stubs flags replace the profile c_flags, so the
     stubs used to compile -O0 even in release builds. *)
  let termux =
    match Sys.getenv_opt "OCC_TERMUX" with
    | Some ("1" | "true" | "yes") -> true
    | _ -> false
  in
  let flags = [ "-D_GNU_SOURCE"; "-O2" ] in
  let flags = if win32 then flags else flags @ [ "-fPIC" ] in
  let flags =
    if (not win32) && (not static) && not termux then
      flags @ [ "-fstack-protector-strong"; "-D_FORTIFY_SOURCE=3" ]
    else flags
  in
  let flags =
    if (not win32) && (arch = "amd64" || arch = "x86_64") then
      flags @ [ "-fcf-protection=none" ]
    else flags
  in
  let flags =
    if static && not win32 then flags @ [ "-DSQ_STATIC_DECODE" ]
    else flags
  in
  Printf.printf "(%s)" (String.concat " " flags)

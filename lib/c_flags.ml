(* C stub flags for lib/*_stubs.c, selected by os/arch/env
   (see dune; argv: os_type architecture).

   -O2 is explicit: dune foreign_stubs (flags ...) replace the
   profile c_flags, so without it the stubs compiled at -O0
   even in release builds (third-party binary review, 0.1.191:
   ~95 -O0-signature functions, and _FORTIFY_SOURCE inert).
   -fstack-protector-strong + -D_FORTIFY_SOURCE=3 on glibc
   Linux only: musl-static (OCC_STATIC, Android) and bionic
   (OCC_TERMUX) headers do not take glibc fortify, and macOS
   clang caps fortify at 2.  -fcf-protection=none on x86_64:
   OCaml-generated code has no endbr64 and the binary carries
   no IBT GNU_PROPERTY, so CET is never enabled; emitting
   endbr64 in just the C stubs was a half-configured state
   that also fooled CET audit counts.  Enabling IBT instead
   would fault on indirect calls into OCaml code. *)
let enabled name =
  match Sys.getenv_opt name with
  | Some ("1" | "true" | "yes") -> true
  | _ -> false

let () =
  let os_type = if Array.length Sys.argv > 1 then Sys.argv.(1) else Sys.os_type in
  let arch = if Array.length Sys.argv > 2 then Sys.argv.(2) else "" in
  let win32 = os_type = "Win32" in
  let glibc_linux =
    (not win32) && (not (enabled "OCC_STATIC")) && not (enabled "OCC_TERMUX")
  in
  let flags = [ "-D_GNU_SOURCE"; "-O2" ] in
  (* OCC_STATIC_BUILD: pty_stubs.c glibc-2.31 forwarders must not
     be compiled into a static binary -- they redefine libc
     symbols (__libc_start_main, dlopen, ...) that libc.a also
     defines, so a glibc static link fails with duplicate
     symbols.  On musl __GLIBC__ is undefined and the section is
     already inert; this define makes glibc static-pie buildable
     too (lite 10M stage 4 experiment). *)
  let flags =
    if enabled "OCC_STATIC" then flags @ [ "-DOCC_STATIC_BUILD" ] else flags
  in
  let flags = if win32 then flags else flags @ [ "-fPIC" ] in
  let flags =
    if glibc_linux then
      flags @ [ "-fstack-protector-strong"; "-D_FORTIFY_SOURCE=3" ]
    else flags
  in
  let flags =
    if (not win32) && (arch = "amd64" || arch = "x86_64") then
      flags @ [ "-fcf-protection=none" ]
    else flags
  in
  Printf.printf "(%s)" (String.concat " " flags)

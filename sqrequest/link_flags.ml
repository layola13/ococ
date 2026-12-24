(* OCC_STATIC=1: musl-static arm64 Android build (Alpine CI),
   static-pie + lld + -z norelro like bin/link_flags.ml
   (ET_DYN + PT_PHDR for bionic linker64 under Play Termux,
   norelro so musl's entry re-relocation does not write into
   RELRO pages bionic already mprotected read-only -- the
   startup segfault; see the real-device failures recorded
   there), plus
   brotli/zstd decoder libraries linked directly
   (SQ_STATIC_DECODE in sq_stubs.c; a static binary cannot
   dlopen them on Android).

   The decoder archives must be appended at the END of the
   link line (ocamlopt -cc wrapper, see
   .github/scripts/android-cc-wrapper.sh): dune link_flags
   land before sq_stubs.o and lld single-pass archive
   resolution drops the members.  The build script exports
   OCC_CC_WRAPPER with the wrapper path. *)
let () =
  match
    (Sys.getenv_opt "OCC_STATIC", Sys.getenv_opt "OCC_CC_WRAPPER")
  with
  | Some ("1" | "true" | "yes"), Some wrapper ->
      Printf.printf "(-cc %s)" wrapper
  | Some ("1" | "true" | "yes"), None ->
      print_string
        "(-ccopt -static-pie -ccopt -fuse-ld=lld -ccopt -Wl,-z,norelro)"
  | _ ->
      (* Same size levers as bin/link_flags.ml for the CI
         release builds: Windows exclude-all-symbols, macOS
         dead-strip, Linux no-export-dynamic. *)
      let enabled name =
        match Sys.getenv_opt name with
        | Some ("1" | "true" | "yes") -> true
        | _ -> false
      in
      let flags = ref [] in
      (* OCC_NO_PIE mirrors bin/link_flags.ml (Linux x64 release
         branch linux-x64-nopie); the OCC_STATIC branch above
         already returned, and Termux/bionic rejects ET_EXEC. *)
      if enabled "OCC_NO_PIE" && not (enabled "OCC_TERMUX") then
        flags := "-ccopt -no-pie" :: !flags;
      if enabled "OCC_EXCLUDE_ALL_SYMBOLS" then
        flags := "-ccopt -- -ccopt -Wl,--exclude-all-symbols" :: !flags;
      if enabled "OCC_DEAD_STRIP" then
        flags := "-ccopt -Wl,-dead_strip" :: !flags;
      (* OCC_TERMUX wins: its branch below already carries
         --no-export-dynamic plus --as-needed. *)
      (* Same glibc-floor DT_NEEDED pins as bin/link_flags.ml:
         sq_stubs.c forwards dlopen/pthread_*/forkpty through
         dlvsym pinned at GLIBC_2.2.5, which on glibc <= 2.31
         live in libdl/libpthread/libutil, not libc.  Without
         these NEEDED entries sqrequest failed to load on
         <= 2.31 hosts despite its version table claiming a
         2.29 floor (third-party binary review, 0.1.191); the
         main binary already carried the pins, sqrequest did
         not. *)
      if enabled "OCC_NO_EXPORT_DYNAMIC" && not (enabled "OCC_TERMUX") then
        flags :=
          "-ccopt -Wl,--no-export-dynamic -ccopt -Wl,--no-as-needed \
           -cclib -l:libdl.so.2 -cclib -l:libpthread.so.0 \
           -cclib -l:libutil.so.1"
          :: !flags;
      (* Termux/bionic (OCC_TERMUX=1): same size lever as
         bin/link_flags.ml; -Wl,--no-export-dynamic alone
         (no glibc -l: pins, which do not exist on bionic). *)
      if enabled "OCC_TERMUX" then
        (* --as-needed (not --no-as-needed): drop DT_NEEDED
           entries with no undefined-symbol use. On Termux
           LDFLAGS=-landroid-shmem makes ld pull
           libandroid-shmem.so, whose own NEEDED chain drags
           in libandroid_runtime/libgui/libEGL (~25 MiB RSS)
           even though neither binary references any shmem
           symbol. --as-needed keeps libc/libm/libdl only. *)
        flags :=
          "-ccopt -Wl,--no-export-dynamic -ccopt -Wl,--as-needed"
          :: !flags;
      Printf.printf "(%s)" (String.concat " " (List.rev !flags))

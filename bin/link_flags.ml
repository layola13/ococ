(* Link flags for bin/main.exe, selected by environment:
   - OCC_NO_PIE=1 links occ as a position-dependent executable: no
     7 MB .rela.dyn to apply at exec, no ~8 MB of .data dirtied by
     relocation (static OCaml data is full of pointers). Low-memory
     release builds; the default stays PIE.
   - OCC_NO_EXPORT_DYNAMIC=1 (set by release/build.sh on Linux)
     links without exported symbols: ocamlopt's default -Wl,-E
     exports ~46k dynamic symbols, costing ~7.7 MB of
     dynsym/dynstr/rela.dyn. The app never uses Dynlink (plugins
     are out-of-process), so release builds drop the exports.
     This must live here, not in a dune workspace (env (release
     (link_flags ...))): the executable's own (link_flags
     (:include ...)) overrides the env stanza, which silently
     disabled no-export-dynamic from 0.1.77 (when this file was
     introduced) and grew the stripped release asset from
     ~22 MB to ~30.5 MB. *)
let enabled name =
  match Sys.getenv_opt name with
  | Some ("1" | "true" | "yes") -> true
  | _ -> false

let () =
  let flags = ref [] in
  if enabled "OCC_NO_PIE" then flags := "-ccopt -no-pie" :: !flags;
  (* OCC_STATIC=1: musl-static arm64 formal Android build
     (Alpine CI).  Play Termux cannot execve files in the app
     data directory (SELinux W^X, targetSdk >= 29); termux-exec
     rewrites every exec to /system/bin/linker64 <elf>, so the
     binary is loaded by bionic's linker, not the kernel.
     Three shapes failed on a real Play Termux phone while the
     docker gate (direct kernel exec) passed:
     - GNU ld static-pie has no PT_PHDR: bionic aborts
       "Could not find a PHDR: broken executable?".
     - Static ET_EXEC: bionic rejects "unexpected e_type: 2"
       (Android only accepts PIE).
     - lld static-pie WITH PT_PHDR segfaulted at startup:
       bionic applies the RELATIVE relocations itself and then
       mprotects the GNU_RELRO segment read-only; musl's rcrt1
       entry re-applies relocations by writing through them
       (63k targets inside RELRO pages in this binary), so the
       first write faults.  -z norelro removes the segment so
       the pages stay writable and musl's re-relocation is
       idempotent (= base + addend).  Reproduced locally with a
       bionic-like loader simulation (reloc + RELRO mprotect):
       RELRO build segfaults, norelro runs.
     --no-export-dynamic also drops ocamlopt's -Wl,-E exports
     (~161k dynsyms / 6.8 MB dynstr here; the app never uses
     Dynlink, and -E + static-pie is a known broken-TLS shape).
     lld emits PT_PHDR for static-pie (GNU ld does not), so
     link with -fuse-ld=lld; the CI gate asserts Type DYN,
     PT_PHDR in LOAD, and no GNU_RELRO on every bundled
     binary, and runs each through a linker64 simulation. *)
  if enabled "OCC_STATIC" && enabled "OCC_NO_PIE" then
    (* Lite 10M stage 4: static ET_EXEC (no-pie).  Static-pie
       reintroduces the relocation-dirtied .data that -no-pie
       removed (measured +2.5MiB idle RSS with glibc); a plain
       -static ET_EXEC keeps zero relocations and drops the
       dynamic libc/ld.so mappings.  Linux-only shape (Android
       needs PIE, see below); the musl variant of this is the
       lite candidate, glibc static is the local proxy. *)
    flags := "-ccopt -static -ccopt -Wl,--no-export-dynamic" :: !flags
  else if enabled "OCC_STATIC" then begin
    flags :=
      "-ccopt -static-pie -ccopt -fuse-ld=lld \
       -ccopt -Wl,-z,norelro -ccopt -Wl,--no-export-dynamic"
      :: !flags;
    (* OCC_ENTRY_OBJ: android-entry.S stub object.  linker64
       passes AT_PHDR pointing at its own phdrs, so musl
       _dlstart derives a wrong load base and its relocation
       loop segfaults on a real phone; the stub rewrites
       AT_PHDR/AT_PHNUM/AT_BASE in the stack auxv before
       jumping to _start.  See .github/scripts/android-entry.S. *)
    match Sys.getenv_opt "OCC_ENTRY_OBJ" with
    | Some obj when obj <> "" ->
        flags :=
          Printf.sprintf "-ccopt %s -ccopt -Wl,-e,occ_android_entry" obj
          :: !flags
    | _ -> ()
  end;
  (* OCC_EXCLUDE_ALL_SYMBOLS=1 (Windows/mingw CI): mingw ld
     exports every global symbol by default, bloating the exe
     export table like ELF -E; the app exports nothing (plugins
     are out-of-process), so exclude all. *)
  if enabled "OCC_EXCLUDE_ALL_SYMBOLS" then
    flags := "-ccopt -- -ccopt -Wl,--exclude-all-symbols" :: !flags;
  (* OCC_DEAD_STRIP=1 (macOS CI): ld64 dead-strip unreferenced
     sections; Mach-O has no export-dynamic equivalent to drop,
     this plus strip -x -S is the size lever there. *)
  if enabled "OCC_DEAD_STRIP" then
    flags := "-ccopt -Wl,-dead_strip" :: !flags;
  (* OCC_TERMUX wins over OCC_NO_EXPORT_DYNAMIC: the glibc
     -l:lib*.so.N pins and --no-as-needed below do not exist /
     must not apply on bionic (see OCC_TERMUX branch). *)
  if enabled "OCC_NO_EXPORT_DYNAMIC" && not (enabled "OCC_TERMUX") then
    flags :=
      "-ccopt -Wl,--no-export-dynamic -ccopt -Wl,--no-as-needed \
       -cclib -l:libdl.so.2 -cclib -l:libpthread.so.0 \
       -cclib -l:libutil.so.1"
      :: !flags;
  (* Termux/bionic (OCC_TERMUX=1): Android libc already carries
     dlopen/pthread/forkpty, and libpthread.so is an INPUT(-lc)
     script, so the glibc -l:lib*.so.N pins above do not exist.
     Keep --no-export-dynamic (the size lever), drop the pins. *)
  if enabled "OCC_TERMUX" then
    flags :=
      "-ccopt -Wl,--no-export-dynamic -ccopt -Wl,--as-needed"
      :: !flags;
  Printf.printf "(%s)" (String.concat " " (List.rev !flags))

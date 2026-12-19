# WASM mode contract (xiaohuoche-wasm)

Status: subsection 2 — minimal real codegen for a documented
hello-level subset, following the proposed contract below
pending Muse's ruling on the three items (reversible: import
name, data base, and entry shape are isolated in
`lib/wasm_mode.ml`). `--wasm` parses into an options record and
prints a machine-readable mode report; compiling a subset
program emits a real `.wasm`. Anything outside the subset is
explicit unsupported and produces no artifact. Base: `ca46ff6`
(0.1.66); the 0.1.24/0.1.48 version locks are a different line
and are not comparable to this base.

Contract sources: komodo DM 68187 (opt-in only, no command-surface
change, machine-readable report with version/commit, no silent
truncation or fake stubs) and bear DM 68194 (CLI parses only,
pure backend, `.wasm` primary artifact with `--emit-wat` debug
side product, explicit unsupported diagnostics, validate + host
acceptance). bear is ASM-only per user direction and gives
interface advice only; this line owns the WASM backend.

## Startup surface (landed)

- `opencode --wasm` — JSON mode report on stdout, exit 0:
  `mode/target/status/version/commit/backend/input/output/opt/
  emit_wat/diagnostics`. `status` is `ready`, `backend` is
  `minimal-hello`, diagnostics carry `WASM_SUBSET` describing
  the subset and the pending ruling.
- `opencode --wasm <input> [-o <output>] [--opt N] [--emit-wat]`
  — compile: on success writes the `.wasm` artifact (default
  output: input path with `.wasm` extension; `--emit-wat` also
  writes the `.wat` side product next to it), JSON report with
  `status:"ok"`, exit 0. Outside the subset: `status:
  "unsupported"`, `WASM_UNSUPPORTED` with span, exit 1, no
  output file is created. Unreadable input: `WASM_INPUT_ERROR`,
  exit 1.

## Minimal subset (subsection 2)

ococ has no user-program frontend yet, so the input surface is
the smallest OCaml-shaped subset, parsed by the pure backend:

```
stmt := [let () =] (print_endline | print_string) "<literal>"
      | [let () =] exit <int>          (must be last)
```

Statements separate by whitespace/`;;`; `(* *)` comments skip;
string escapes `\n \t \r \\ \" \' \xHH \ddd`. Emitted module
(per proposed contract): import `env.print (i32 ptr, i32 len)`,
exported `memory` (1 page), exported `_start () -> i32`
returning the exit code (0 without `exit`), print payloads in
one active data segment at offset 1024. No argv/env yet — that
layout is contract item 3, still to rule on.
- `--target=wasm|asm` is reserved and maps to the same target
  enum; `--wasm --target=asm` is an error (`WASM_BAD_ARGS`).
  Unknown flags, missing values, duplicate inputs, and
  `-o`/`--emit-wat` without an input are `WASM_BAD_ARGS`, exit 1.
- Without `--wasm`/`--target` the normal CLI path is unchanged.
  `--help`/`--version` keep their existing precedence/rendering;
  root help documents `--wasm`.

Backend shape (bear): `compile : options -> program -> result`
is pure — no argv, no file writes, no printing. The caller owns
artifact/diagnostic presentation. Diagnostics carry a stable
code, a message, and an optional span. Unsupported features get
an explicit unsupported diagnostic and a nonzero exit; never a
silent fallback to ASM/interpreter, never a partial `.wasm`.

## Three items to rule on before codegen

### 1. Host environment — proposal: bare imports, no WASI

ococ's runtime surface (fs, process, network, TUI) does not map
onto WASI preview1 without a large shim, and the ocaml-sci wasm
host experience (xiaohuoche units 1–112) is a bare-import env
module with host-provided functions. Proposal: a single `env`
import module with an explicit, versioned import list; each
import is added only when a compiled program needs it, and a
missing import is a link-time diagnostic, not a stub. Open
question for Muse/komodo: is a WASI target also required for
external tooling compatibility, or is bare-imports-only enough?

### 2. Memory model — proposal: one linear memory, bump + free list

One exported linear memory, 64KiB pages, grow on demand. Layout:
static data at a fixed base, then a bump heap with a free list
for released blocks (mirroring the ocaml-sci wasm heap policy),
stack in a reserved region below the heap base with an explicit
overflow check. All pointers are i32 offsets; alignment follows
the widest scalar (8). No memory64 in v1. Open question: heap
base/stack size constants, and whether the memory is exported
or host-owned.

### 3. Entry contract — proposal: `_start`, argv/env via memory

Export `_start : () -> i32` returning the exit code; argv/env
are written by the host into linear memory in a documented
layout (count + offset table + NUL-terminated strings) before
`_start` runs, with pointers passed through two exported
globals or fixed addresses. No exceptions cross the boundary;
traps map to a nonzero exit with a diagnostic on stderr via a
host import. Open question: exact argv/env layout addresses and
whether `_start` or `main(argc, argv)` naming is preferred.

## Acceptance

- Structural validation of every emitted module in
  `test/test_wasm_mode.ml` (section order/lengths; equivalent to
  `wasm-tools validate`, which is not installed locally).
- Node host acceptance in the same test (skipped when node is
  absent): `WebAssembly.validate` + instantiate with an
  `env.print` host, run `_start`, check stdout bytes and exit
  code. The host script is generated into a temp dir by the
  OCaml test; no JS is added to the repo (AGENTS.md).
- Test surface (komodo): help snapshot, no-argument verbatim
  regression, illegal flag combinations, hello smoke, native
  differential. Each subsection reports its commit.

## Non-goals for this subsection

No general OCaml frontend, no argv/env layout, no heap
allocator, no change to the existing command surface beyond the
opt-in `--wasm` line, no touching main or other members'
branches or version locks.

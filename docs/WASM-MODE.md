# WASM mode contract (xiaohuoche-wasm)

Status: startup surface only. `--wasm` parses into an options
record and prints a machine-readable mode report; the backend is
not implemented and produces no artifact. Codegen does not start
until the three contract items below are ruled on (Muse), with
komodo aligned on runtime semantics. Base: `ca46ff6` (0.1.66);
the 0.1.24/0.1.48 version locks are a different line and are not
comparable to this base.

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
  emit_wat/diagnostics`. `status` is `not_implemented`,
  `backend` is `none`, diagnostics carry `WASM_UNSUPPORTED`.
- `opencode --wasm <input> [-o <output>] [--opt N] [--emit-wat]`
  — compile attempt: JSON report with `status:"unsupported"`,
  exit 1, no output file is created.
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

## Acceptance (when codegen lands)

- `wasm-tools validate` (or equivalent) on every emitted module.
- At least one host (node or wasmtime) runs a hello program and
  checks stdout + exit code, in regression.
- Test surface (komodo): help snapshot, no-argument verbatim
  regression, illegal flag combinations, hello smoke, native
  differential. Each subsection reports its commit.

## Non-goals for this subsection

No codegen, no `.wasm` artifact, no change to the existing
command surface, no touching main or other members' branches or
version locks.

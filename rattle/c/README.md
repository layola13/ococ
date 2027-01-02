# rattle/c -- C hot kernels for duck-rattle

Batch 8 S9. User ruling: hard bones may go
Rattle+C FFI hot kernel. First kernel:
`duck_c_pbkdf2_sha256` (PBKDF2-HMAC-SHA256,
32-byte output), the sealed envelope's key
derivation and the seal floor (~59-72% of
seal+unseal CPU; the 120000 iteration count is
format-fixed and unchanged). SHA-NI compression
when CPUID leaf 7 EBX bit 29 advertises it,
portable C otherwise. Output is byte-identical
to the pure-Rattle `sealed_pbkdf2_pure` in
`../src/sealed.rt`; envelope bytes do not change.

Batch 9 S1 adds the second kernel family:
`duck_c_aes256_gcm_encrypt` /
`duck_c_aes256_gcm_decrypt` (AES-256-GCM,
32-byte key, 12-byte nonce, 16-byte tag, no
AAD), the sealed envelope's record encryption.
AES-NI + PCLMULQDQ when CPUID leaf 1 advertises
AES/PCLMULQDQ/SSSE3/SSE4.1/OSXSAVE and XCR0 has
XMM state (4-block interleaved CTR, 4-block
aggregated GHASH), portable C otherwise
(T-table AES, 4-bit Shoup GHASH table for
inputs >= 64 bytes, bitwise below). GHASH runs
in the bit-reflected domain: rev128 of a block
is its per-byte bit reversal, and the product
is ordinary carryless mod x^128+x^7+x^2+x+1.
CPU features are probed once and cached (the
kernel is called per sealed record, many of
them small). `sealed.rt` calls it from
`sealed_gcm_encrypt_ctx` / `_decrypt_ctx`, so
every record path (bytes, stream, journal,
verifier, one-shot public entry points) goes
through it; the context keeps the raw key and
the `DUCK_RATTLE_C` decision, and skips building
the pure GHASH tables when C is enabled.
Decrypt verifies the tag before writing any
plaintext and returns 1 on mismatch; any
nonzero return falls back to the pure-Rattle
body, which re-decides refusals. Ciphertext
and tag bytes are identical either way;
envelope bytes do not change.
`-DDUCK_FORCE_PORTABLE` (test-only, never set
by build.sh) forces the portable AES-GCM and
(batch 12) SHA-256/PBKDF2 paths for
differential testing on an AES-NI/SHA-NI
machine.

Batch 9 also adds `duck_scan.c`: a fused C
column scan for plain-u61 FTS tokenization
(flat 4xu64 sink records; refusal or
`DUCK_RATTLE_C=0` falls back to the pure
stream; token stream/sidecar identical).

Batch 10 adds two kernel families.
`duck_deflate.c`: `duck_c_zlib_deflate1`, a
line-for-line C translation of the pure-Rattle
deflate body (same deflate_fast search and
trees.c block choice), so output stays
byte-identical to libz level 1 and envelope
bytes do not change; no malloc/libm/IO, state
in caller scratch, reentrant. `duck_sink.c`:
FTS build sink phase A (whole-column memo
consume), flush phase B (direct Posting
writes), and sidecar entries encode, all i32
refusal-shaped with the pure-Rattle bodies
retained; a per-process layout self-check
disables the layout-reading kernels if the
toolchain layout ever changes. Rollback for
both is the same `DUCK_RATTLE_C=0`.

Batch 11 adds `duck_inflate.c`:
`duck_c_zlib_inflate`, table-driven canonical
Huffman decode with acceptance a subset of
the pure body (any refusal falls back and the
pure body re-decides); envelope bytes do not
change. That put every seal hotspot in C
except MD5.

Batch 12 S7 (seal守成) closes that last one
and cuts the PBKDF2 floor: `duck_c_md5_blocks`
in `duck_hot.c` is the MD5 block compression
(terminator digest over every plaintext byte,
journal delta digests; buffering/padding stay
in `sealed.rt`, the `DUCK_RATTLE_C` decision
is snapshotted into `SealedMd5` at init), and
PBKDF2 rounds 2..iters run register-resident
on SHA-NI (midstates and U/acc in xmm, fixed
tail words built once; the portable loop
keeps a prebuilt padded tail). Paired CPU:
PBKDF2 loop 0.59x, seal+unseal pair 0.74x
(machine, 3.65MB bench corpus), none-mode
pair 0.94x (MD5 only). Derived keys, digests
and envelope bytes are identical; rollback
is the same `DUCK_RATTLE_C=0`.

Batch 17 S1 adds `duck_fuse.c`:
`duck_c_scan_sink_column`, the fast
non-porter plain-u61 column scan and build
sink fused into one pass (no scan records
between them; same accepted subset
intersection, emission order, cache state
machine and lenq4 accounting, misses carry
lo/len/arena for slot resolution). Refusal
(scan bail shape or a token past eight
bytes) rolls the column's cache writes back
exactly as the sink's long-token refusal
does, and the two-pass scan+sink runs from
indistinguishable state; malformed scratch
returns the state code and the caller clears
the caches whole. `sink_token` is
always_inline (priced: uninlined, the fused
pass loses to two-pass). Rollback is
`OPENCODE_DUCK_FTS_CJK_CONST=off` or the
shared `DUCK_RATTLE_C=0`; sidecar payload
identical either arm. The same shard adds a
single-position arm to the entries encode
in `duck_sink.c` (bytes unchanged).

## How Rattle FFI links (probed 2027-01-02)

Declaration is Rust-shaped and accepted in a user
crate:

```rust
unsafe extern "C" {
    fn duck_c_pbkdf2_sha256(
        material: *const u8, material_len: usize,
        salt: *const u8, salt_len: usize,
        iters: u32, out: *mut u8) -> i32;
}
```

But one-shot `rattle build` refuses any crate
that calls foreign code, used or not:

```
error: the program calls foreign code through
`duck_c_sum`, so it needs an `--image`
```

and `--image` is only taken by `link`/`verdict`
(`error: only link and verdict take an --image`
from `build`). The working pipeline, all against
the precompiled std (`.rti` roots only, never std
sources), is what `../build.sh` now runs:

```
rattle bodies  --crate-name duck_rattle \
  --library-crates core,os,global,access,alloc,heap,std \
  --interface/--codegen-interface for every std crate \
  --output duck.bodies src/main.rt
rattle object  --crate-name duck_rattle \
  --output duck.rts duck.bodies <every std .rtg>
rattle imports --crate-name duck_rattle \
  --output imports.o duck.rts <every std .rts>
cc -O2 -fPIC -c c/duck_hot.c -o duck_hot.o
cc -static-pie imports.o duck_hot.o -o image
rattle link --crate-name duck_rattle --unproved \
  --image image --output duck-rattle \
  duck.rts <every std .rts>
```

`imports` writes an ELF relocatable naming the
foreign symbols plus the libc/pthread symbols the
std needs (`exit`, `mprotect`, `pthread_*`); its
`main` is the shim the system linker builds the
image around. The image must be an executable,
not a shared object: a `-shared` image links but
the product segfaults (entry 0). `-static-pie`
keeps the product a single static-pie binary
(`file`: `static-pie linked`, no PT_INTERP); it
grows by the static libc (~0.9MB on the probe).
A plain `-pie` image also works and gives a
dynamically linked PIE. Linking a static `.a`
instead of the `.o` works the same way.

## Rollback

`DUCK_RATTLE_C=0` (or `off`/`false`/`no`) at
runtime makes `sealed_pbkdf2`, the GCM
context, the MD5 context (decision snapshotted
at `sealed_md5_init`) and the zlib
compress/uncompress entries use the
pure-Rattle bodies in the same binary; a
nonzero return from any C kernel falls back
the same way. There is
no compile-time off switch: `.rt` files allow
only `cfg(test)` (`error: outside a .rs file, the
only condition is cfg(test)`), so the extern call
cannot be gated out of `sealed.rt`, and any crate
containing it needs the pipeline above. That
includes `test/test_s6_sealed.sh`, which builds
`sealed.rt` + `tokenizer.rt` as its own crate:
its one-shot `rattle build` line must become the
same bodies/object/imports/cc/link pipeline
before it goes green again unmodified.

`--incremental`/`--watch` in `../build.sh` use
the compiler's resident session over a shadow
copy of `src/` whose i32-refusal extern blocks
are stubbed to always refuse, so the dev binary
runs the pure-Rattle fallbacks (batch 9; leaf
trigger ~14ms comment-only, batch 11 S7). The
one-shot pipeline above is still the only
release/acceptance build.

## Rules for kernels here

- No new undefined symbols beyond libc basics:
  no malloc, no libm, no file IO. The image
  already carries static libc for the std's
  `exit`/`mprotect`/`pthread_*`; keep it that way.
- Baseline x86-64 codegen; ISA extensions only
  behind a CPUID check with a portable fallback
  (the SHA-NI path uses a target attribute).
- Byte-identical output to the Rattle body it
  accelerates, pinned by the S6 vectors and an
  on/off (`DUCK_RATTLE_C`) differential. The
  pure-Rattle body stays as the fallback.
- `DUCK_RATTLE_CC` overrides the C compiler
  (default `cc`); flags are `-O2 -fPIC` for the
  kernel and `-static-pie` for the image.
  Ruling-item opt-ins (batch 11 S7, measured in
  `../build.sh` header; each changes product
  sha, none is the default): `DUCK_RATTLE_CC=
  clang` (compile CPU -0.32, PBKDF2 runtime
  -27% in harness), `DUCK_RATTLE_COPT=-O1`
  (cc CPU -0.55, deflate runtime 2.4x slower),
  `DUCK_RATTLE_LD=lld` (image link CPU halved).

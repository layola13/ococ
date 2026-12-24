#!/usr/bin/env python3
"""Chunked assembly for huge generated .s files.

GNU `as` on the whole cli unit.s (~310MB at AE12 integration,
1474 cases) OOMs in this cgroup / on low-memory rerun boxes.
The generated asm uses unique .L labels, so: rename .L -> GL_,
split at top-level label boundaries into <=LIMIT-byte chunks,
assemble each chunk with `as`, then `ld` all objects together.

Usage: split_as.py in.s out.bin   (out.o => ld -r partial link)
Env:   SPLIT_AS_LIMIT_MB  chunk source limit, default 32.
       Smaller (e.g. 16) lowers peak `as` RSS roughly linearly.
Prints chunk count and peak child RSS (as/ld) in MiB.
"""
import os, re, resource, subprocess, sys

src, out = sys.argv[1], sys.argv[2]
limit = int(os.environ.get("SPLIT_AS_LIMIT_MB", "32")) * 1024 * 1024
work = out + ".chunks"
os.makedirs(work, exist_ok=True)
label = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*:")
section = re.compile(r"^\s*\.(section|text|data|bss)\b")
equ = re.compile(r"\.equ\s+SA_HEAP_BYTES,\s*(\d+)")

heap = None
chunks, cur, cur_bytes, cur_section = [], [], 0, "    .text\n"
with open(src) as f:
    for line in f:
        if heap is None:
            m = equ.search(line)
            if m:
                heap = m.group(1)
        line = line.replace(".L", "GL_")
        if section.match(line):
            cur_section = line
        if (cur_bytes > limit and label.match(line)
                and not line.startswith("GL_")):
            chunks.append(cur)
            header = "    .intel_syntax noprefix\n"
            if heap is not None:
                # Cap at 1900000000: with a 2000000000 heap-sized
                # .bss, ld fails "relocation truncated to fit:
                # R_X86_64_PC32 against sa_env_tab" (text->bss
                # distance crosses 2GiB). The cmp bound in chunk 0
                # keeps the source value; the arena reserve in the
                # tail chunk is this capped value, as in the
                # delivered integration binaries.
                header += "    .equ SA_HEAP_BYTES, %s\n" % min(
                    int(heap), 1900000000)
            cur = [header, cur_section]
            cur_bytes = 0
        cur.append(line)
        cur_bytes += len(line)
chunks.append(cur)

objs = []
for i, chunk in enumerate(chunks):
    syms = [l.split(":")[0] for l in chunk if label.match(l)]
    chunk = chunk[:1] + ["    .globl " + x + "\n" for x in syms] + chunk[1:]
    sp = os.path.join(work, "chunk%d.s" % i)
    op = os.path.join(work, "chunk%d.o" % i)
    with open(sp, "w") as f:
        f.writelines(chunk)
    subprocess.run(["as", "-o", op, sp], check=True)
    os.remove(sp)
    objs.append(op)
    print("chunk", i, "ok", flush=True)
ldargs = ["ld"] + (["-r"] if out.endswith(".o") else []) + ["-o", out] + objs
r = subprocess.run(ldargs, capture_output=True, text=True)
if r.returncode:
    open(out + ".ld.err", "w").write(r.stderr[:200000])
    print("LD_FAILED", r.stderr[:2000])
    sys.exit(1)
peak_kib = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
print("linked", out, "from", len(objs), "chunks, limit",
      limit // (1024 * 1024), "MiB, peak child RSS",
      round(peak_kib / 1024), "MiB")

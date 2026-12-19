#!/usr/bin/env python3
"""SA -> JS differential harness for komodo-generated .sa samples.

Pipeline under test (bear DM 67700): OCaml -> SA (komodo ocaml-sa
frontend) -> JS (Sunny, ocaml-sci emit_js). The .sa files here are
real frontend output, generated 2026-12-19 from the sibling .ml
with layola13/ocaml-sa main 3a2bd5c (`main.exe <file>.ml -o
<file>.sa`, DCE on). SA contract pin: ocaml-sci 54dc542.

Usage: SA_BIN=/path/to/ocaml-sci/main.exe python3 run_diff.py
       (or pass the binary as argv[1])

Per sample: `check`, interp `run`, `build-js` + node, each compared
byte-exact (stdout + exit code) against the stock-OCaml expected
output below. Exit 0 when every sample is PASS or matches the
recorded KNOWN-GAP signature; anything else is FAIL (exit 1), so a
changed divergence is loud instead of silently absorbed.

KNOWN-GAP (2026-12-19, reported to bear/muse): generated programs
reserve a 2 GiB GC heap cap (prot=0 mmap) plus 32 MiB shadow stack
and cap/2 marker/ephemeron stacks before main. emit_js linear
memory is a fixed 16 MiB bump arena, so node dies with
"sa-js: out of memory" in __mmap; the interpreter panics 105
(null/invalid pointer) on the same samples. Shrinking the cap via
OCAML_SA_GC_MAX_KB gets JS further, then generated code dereferences
the sa_env_get return as a buffer struct (len at +0, bytes at +16)
while interp/emit_js return an opaque fmt-buffer handle -- that
layout question is with bear (ASM side) before emit_js changes.
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))

SAMPLES = {
    "tiny": b"hi js\n",
    "hello": (
        b"Hello, world!\n"
        b"  hello, OCaml!\n"
        b"  hello, SA!\n"
        b"  hello, x86-64!\n"
        b"greeted 3 names, 13 characters in all\n"
    ),
}


def run(cmd, timeout=60):
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        return None, e.stdout or b"", (e.stderr or b"") + b"<timeout>"


def classify(name, expected, interp, js):
    i_rc, i_out, i_err = interp
    j_rc, j_out, j_err = js
    if i_rc == 0 and j_rc == 0 and i_out == expected and j_out == expected:
        return "PASS"
    interp_gap = i_rc == 233 and b"PANIC: code=105" in i_out + i_err
    js_gap = j_rc == 1 and b"sa-js: out of memory" in j_err
    if interp_gap and js_gap:
        return "KNOWN-GAP"
    return "FAIL"


def main():
    sa = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("SA_BIN")
    if not sa or not os.path.isfile(sa):
        print("usage: SA_BIN=<ocaml-sci main.exe> run_diff.py", file=sys.stderr)
        return 2
    failures = 0
    with tempfile.TemporaryDirectory(prefix="js-sa-diff-") as tmp:
        for name, expected in sorted(SAMPLES.items()):
            src = os.path.join(HERE, name + ".sa")
            c_rc, c_out, c_err = run([sa, "check", src])
            interp = run([sa, "run", src])
            mjs = os.path.join(tmp, name + ".mjs")
            b_rc, b_out, b_err = run([sa, "build-js", src, "-o", mjs])
            js = run(["node", mjs], timeout=30) if b_rc == 0 else (b_rc, b_out, b_err)
            verdict = classify(name, expected, interp, js)
            if c_rc != 0 or b_rc != 0:
                verdict = "FAIL"
            if verdict == "FAIL":
                failures += 1
            print(
                f"{name}: {verdict} check_rc={c_rc} interp_rc={interp[0]} "
                f"buildjs_rc={b_rc} node_rc={js[0]} "
                f"interp_stdout={len(interp[1])}B node_stdout={len(js[1])}B "
                f"expected={len(expected)}B"
            )
            if verdict == "FAIL":
                print("  interp out/err:", (interp[1] + interp[2])[:300])
                print("  node out/err:", (js[1] + js[2])[:300])
    print(f"{len(SAMPLES) - failures}/{len(SAMPLES)} samples PASS-or-KNOWN-GAP")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

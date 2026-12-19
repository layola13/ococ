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
output below. Exit 0 when every sample is PASS or matches a
recorded gap signature; anything else is FAIL (exit 1), so a
changed divergence is loud instead of silently absorbed.

Status (2026-12-19, file_io/unix_env/ococ_json unit): nine
samples. The three new ones are generated with komodo frontend
main dadc027 (the first six with 3a2bd5c): file_io (write/
append/read/stat/remove in a fresh cwd), unix_env (getenv/
putenv/getcwd/argv under fixed env+args+cwd) and ococ_json
(ococ lib/json.ml verbatim + driver, the first ococ lib module
through the pipeline). Linking the Unix unit pulls the raw
channel exits sa_fd_read/sa_fd_close and sa_stat/sa_lstat into
every program; emit_js now implements them (144-byte kernel
struct stat) and allocates fs handles as raw fd + 1000000,
the bear ASM contract the generated channel layer assumes
(fd = handle - 1000000). All nine pass byte-exact on the JS
side; the interp side still dies with the recorded
"store base is not a pointer" signature on the Unix-linked
samples. Harness caliber: every side runs with stdin from
/dev/null (the generated runtime reads stdin at startup when
Unix is linked), in its own fresh cwd named js-sa-cwd, with
JS_SA_MARKER=hello42 injected and args (one two); expected
outputs are stock OCaml 4.14.1 runs under the same caliber.
Earlier (emit_js float word-model unit): six samples.
wordfreq (Hashtbl), mapset (Map/Set functors), buffer_printf
(Buffer + Printf matrix) and floats (float/Int64/Int32 + Printf
%f/%e/%g) are stdlib-heavy programs added to hunt the next gap;
floats found one: boxed-float bit patterns passed to f64 externs
and fmul were converted with Number(bits) instead of
reinterpreted, silently yielding wrong values (pi=4, sqrt2=0).
emit_js now holds f64 registers as bit-pattern BigInt words and
reinterprets at float ops and the extern boundary; all six pass
byte-exact on the JS side. Earlier: the JS side passes tiny/hello
byte-exact since the emit_js sparse/reserve unit. emit_js linear memory is a
resizable-ArrayBuffer sparse reserve (16 GiB virtual, 16 MiB
initial commit), so the generated 2 GiB GC heap cap (prot=0 mmap)
plus 32 MiB shadow and cap/2 marker/ephemeron stacks bump through
without materializing; sa_thr_* single-thread surface, descriptor
layout for the sa_env_* getters ({len@0, cap slot 0 at +8,
bytes@16}, also registered as a fmt handle; bear DM 67819), and
NUL-terminated interned strings (sys_argv) landed with it.
Bear's interpreter gaps landed in 6f806cd (sparse mmap + env
descriptor true pointer), so with an SA_BIN at or past that
commit both sides are expected to PASS byte-exact. The legacy
interp-gap signatures below (panic 105 on the old merge pin;
"store base is not a pointer" on sunny-js) remain accepted only
for older SA_BIN binaries and are reported as
JS-PASS-INTERP-GAP, never silently as PASS.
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
    "wordfreq": (
        b"words=23 distinct=13\n"
        b"the 6\ndog 3\nfox 3\nquick 2\n"
        b"and 1\nbrown 1\njumps 1\nlazy 1\nover 1\nruns 1\n"
        b"sleeps 1\nwatches 1\nwhile 1\n"
        b"after remove the: distinct=12 mem=false\n"
    ),
    "mapset": (
        b"cardinal=4 alpha=10\n"
        b"alpha=10\nbeta=2\ndelta=4\ngamma=3\n"
        b"beta gone=true bindings=3\n"
        b"a: 1 3 5 7 9 (cardinal 5)\n"
        b"union: 1 3 4 5 6 7 9 (cardinal 7)\n"
        b"inter: 3 5 (cardinal 2)\n"
        b"diff: 1 7 9 (cardinal 3)\n"
        b"mem 7 in a=true subset=false\n"
    ),
    "buffer_printf": (
        b"len=126\n"
        b"01:*;02:**;03:***;04:****;05:*****;06:******;07:*******;"
        b"08:********;09:*********;10:**********;11:***********;"
        b"12:************;\n"
        b"[world] len=7\n"
        b"|   42|42   |00042|+42| 42|\n"
        b"|     abc|abc     |abcdef|\n"
        b"ff FF 100 Z %\n"
        b"Mutable\n"
        b"a-bb-ccc\n"
    ),
    "file_io": (
        b"size=17 kind=reg\n"
        b"line0=alpha\nline1=beta\nline2=gamma\n"
        b"lines=3 exists=true\n"
        b"after remove exists=false\n"
    ),
    "unix_env": (
        b"JS_SA_MARKER=hello42\n"
        b"JS_SA_ABSENT=<unset>\n"
        b"JS_SA_MARKER=changed\n"
        b"JS_SA_NEW=fresh\n"
        b"cwd_base=js-sa-cwd\n"
        b"argc=3\nargv1=one\nargv2=two\n"
    ),
    "ococ_json": (
        b"provider=anthropic\n"
        b"max_tokens=8192 temp=0.70 stream=true\n"
        b"stop=END,STOP\n"
        b'compact={"provider":"anthropic","model":"claude-sonnet",'
        b'"temperature":0.7,"max_tokens":8192,"stream":true,'
        b'"stop":["END","STOP"],"nested":{"a":[1,2.5,null],'
        b'"b":{"c":"x\\ny"}}}\n'
        b"{\n"
        b'  "provider": "anthropic",\n'
        b'  "model": "claude-sonnet",\n'
        b'  "temperature": 0.7,\n'
        b'  "max_tokens": 8192,\n'
        b'  "stream": true,\n'
        b'  "stop": [\n    "END",\n    "STOP"\n  ],\n'
        b'  "nested": {\n'
        b'    "a": [\n      1,\n      2.5,\n      null\n    ],\n'
        b'    "b": {\n      "c": "x\\ny"\n    }\n  }\n}\n'
        b"roundtrip equal=true\n"
        b"error=Unexpected character '}' at line 1 column 7\n"
        b'esc="quote\\" back\\\\ tab\\t"\n'
    ),
    "floats": (
        b"pi=3.1415926536\n"
        b"1234.567800 1234.57 1.234568e+03 1.234e-05\n"
        b"sqrt2=1.414214 floor=3.0 ceil=4.0\n"
        b"integral pi=3.141593\n"
        b"i64 mul=121932631112635269 div=121932631112 rem=635269\n"
        b"i64 shift=1099511627776 neg=-121932631112635269\n"
        b"i32 wrap=-2094967296\n"
        b"int_of_float=9 float_of_int=7.0\n"
    ),
}


def run(cmd, timeout=60, cwd=None):
    env = dict(os.environ)
    env["JS_SA_MARKER"] = "hello42"
    env.pop("JS_SA_ABSENT", None)
    env.pop("JS_SA_NEW", None)
    try:
        p = subprocess.run(
            cmd,
            capture_output=True,
            timeout=timeout,
            cwd=cwd,
            env=env,
            stdin=subprocess.DEVNULL,
        )
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        return None, e.stdout or b"", (e.stderr or b"") + b"<timeout>"


def classify(name, expected, interp, js):
    i_rc, i_out, i_err = interp
    j_rc, j_out, j_err = js
    if i_rc == 0 and j_rc == 0 and i_out == expected and j_out == expected:
        return "PASS"
    interp_gap = (i_rc == 233 and b"PANIC: code=105" in i_out + i_err) or (
        i_rc == 1 and b"store base is not a pointer" in i_out + i_err
    )
    js_gap = j_rc == 1 and b"sa-js: out of memory" in j_err
    if interp_gap and j_rc == 0 and j_out == expected:
        return "JS-PASS-INTERP-GAP"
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
            # Each side gets its own fresh cwd (basename js-sa-cwd,
            # which unix_env prints) so file_io writes never leak
            # between sides or runs.
            interp_cwd = os.path.join(tmp, name + "-interp", "js-sa-cwd")
            node_cwd = os.path.join(tmp, name + "-node", "js-sa-cwd")
            os.makedirs(interp_cwd)
            os.makedirs(node_cwd)
            interp = run([sa, "run", src, "one", "two"], cwd=interp_cwd)
            mjs = os.path.join(tmp, name + ".mjs")
            b_rc, b_out, b_err = run([sa, "build-js", src, "-o", mjs])
            js = (
                run(["node", mjs, "one", "two"], timeout=30, cwd=node_cwd)
                if b_rc == 0
                else (b_rc, b_out, b_err)
            )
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
    print(f"{len(SAMPLES) - failures}/{len(SAMPLES)} samples PASS-or-recorded-gap")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

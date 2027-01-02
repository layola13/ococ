#!/usr/bin/env python3
"""Generate oracle_slot.inc / rattle_slot.inc from one scenario table.

Both fragments assume hex/p/po/pj; output lines prefixed slot_.
Claim encoding is length-prefixed fields so arbitrary bytes in
placement/path/text stay unambiguous under the hex printer.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))

PATHS = ["app", "a", "a.b", "a.b.c", "a.x", "b", "b.c", "x", "y",
         "prompt.footer", "prompt.footer.status"]

CONTAINS = [("a", "a"), ("a", "a."), ("a", "a.b"), ("a", "ab.c"),
            ("", ".a"), ("", "a"), ("a.b", "a.b.c"), ("a.b", "a.bc"),
            ("a", "a..b"), ("a.b", "a.b."), ("", "."), ("a", "a.b.c"),
            ("prompt.footer", "prompt.footer.status"),
            ("prompt.footer", "prompt.footerstatus")]

VALID = ["", ".", "..", ".a", "a.", "a..b", "a...b", "a", "a.b",
         "a-b_c", "a b.c", "\xff.\xfe", "a..", "..a", "a.b.c.d",
         "a. .b", "a\nb.c", "a/b", "a:b.c"]

ANCESTOR = [("a.b.c", ["a", "a.b"]), ("a.b.c", ["a"]), ("a.b.c", []),
            ("a", ["a"]), ("a.b", ["a.b"]), (".a.b", ["", ".a"]),
            (".a.b", [""]), ("a..b", ["a", "a."]), ("a..b", ["a"]),
            ("a.b.", ["a.b", "a"]), ("a.b.c", ["a.b.c", "a"]),
            ("a.b.c.d", ["a.b"]), ("a.b", ["a", "a.b"]),
            ("x.y.z", ["x.y", "x"])]

# (label, paths-or-None-for-default, [(placement, path, text)])
RESOLVE = [
    ("empty", None, []),
    ("empty_nopaths", [], []),
    ("basic", None, [
        ("before", "a.b", "B1"), ("prepend", "a.b", "P1"),
        ("append", "a.b", "A1"), ("after", "a.b", "F1"),
        ("weird", "a.b", "W1"), ("Replace", "a.b", "W2"),
        ("", "a.b", "W3"), (" replace", "a.b", "W4"),
        ("before", "a.b", "B2"), ("\xffreplace", "a.b", "W5"),
        ("append", "a.b", "nul\x00\xff\nline")]),
    ("replace_same", None, [
        ("replace", "a.b", "R1"), ("replace", "a.b", "R2"),
        ("replace", "a.b", "R3")]),
    ("nested_inner_first", None, [
        ("replace", "a.b.c", "RC"), ("replace", "a.b", "RB"),
        ("replace", "a", "RA"), ("replace", "a.x", "RX"),
        ("replace", "b", "RBB")]),
    ("nested_outer_first", None, [
        ("replace", "a", "RA"), ("replace", "a.b", "RB"),
        ("replace", "a.b.c", "RC"), ("replace", "b.c", "RBC")]),
    ("nested_overwrite", None, [
        ("replace", "a.b", "RB1"), ("replace", "a.b", "RB2"),
        ("replace", "a", "RA")]),
    ("nested_overwrite_outer_between", None, [
        ("replace", "a.b", "RB1"), ("replace", "a", "RA"),
        ("replace", "a.b", "RB2")]),
    ("replace_unmounted", None, [
        ("replace", "a.zzz", "R1"), ("replace", "zzz", "R2"),
        ("replace", "", "R3"), ("replace", ".a", "R4"),
        ("replace", "a.", "R5"), ("replace", "a..b", "R6")]),
    ("replace_invalid_mounted", [".a", "a..b"] + PATHS, [
        ("replace", ".a", "R1"), ("append", "a..b", "A1"),
        ("before", ".a", "B1")]),
    ("boundary_additive", None, [
        ("replace", "a.b", "RB"),
        ("before", "a.b.c", "in-before"), ("prepend", "a.b.c", "in-prepend"),
        ("append", "a.b.c", "in-append"), ("after", "a.b.c", "in-after"),
        ("weird", "a.b.c", "in-weird"), ("prepend", "a.b", "on-prepend"),
        ("append", "a.b", "on-append"), ("before", "a.b", "on-before"),
        ("after", "a.b", "on-after"), ("weird", "a.b", "on-weird"),
        ("", "a.b", "on-empty"), ("prepend", "a", "anc-prepend"),
        ("append", "a.x", "sib-append"),
        ("append", "a.b.zzz", "in-unmounted"),
        ("before", "a.b", "on-before2"), ("after", "a.b", "on-after2")]),
    ("boundary_deep", None, [
        ("replace", "a.b.c", "RC"), ("prepend", "a.b", "anc-prepend"),
        ("append", "a.b.c.d", "in-deep"), ("prepend", "a.b.c", "on-prepend"),
        ("before", "a.b.c", "on-before"), ("append", "a.x", "sib")]),
    ("two_boundaries", None, [
        ("replace", "a", "RA"), ("replace", "b", "RB"),
        ("append", "a.b", "in-a"), ("append", "b.c", "in-b"),
        ("before", "a", "on-a-before"), ("after", "b", "on-b-after"),
        ("prepend", "b", "on-b-prepend"), ("append", "x", "free")]),
    ("degrade", None, [
        ("prepend", "a.zzz", "D1"), ("before", "b.zz.yyy", "D2"),
        ("after", "x.y", "D3"), ("append", "a.b.zzz", "D4"),
        ("weird", "b.q", "D5"), ("append", "zzz.yyy", "D6"),
        ("append", "zzz", "D7"), ("before", "prompt.footer.zzz", "D8"),
        ("append", "a", "direct-a"), ("prepend", "a.qqq", "D9")]),
    ("degrade_boundary_ancestor", None, [
        ("replace", "a", "RA"), ("append", "a.zzz", "D1"),
        ("before", "a.zzz", "D2"), ("prepend", "a", "D3"),
        ("weird", "a.zzz", "D4")]),
    ("invalid_additive", None,
     [("append", p, "T:" + p) for p in
      ["", ".a", "a.", "a..b", "..", ".", "a...b"]]),
    ("bucket_order", None, [
        ("append", "b", "1"), ("append", "a", "2"), ("append", "b", "3"),
        ("before", "a.x", "4"), ("append", "a", "5"),
        ("prepend", "b.c", "6"), ("after", "b", "7")]),
    ("boundary_order_equal", None, [
        ("replace", "x", "RX"), ("replace", "y", "RY"),
        ("replace", "b", "RB")]),
    ("boundary_order_equal_overwrite", None, [
        ("replace", "x", "RX1"), ("replace", "y", "RY"),
        ("replace", "x", "RX2"), ("replace", "b", "RB")]),
    ("boundary_order_mixed", None, [
        ("replace", "a.b", "RB"), ("replace", "x", "RX"),
        ("replace", "a.x", "RXX"), ("replace", "y", "RY")]),
    ("boundary_plus_buckets", None, [
        ("append", "b", "b1"), ("before", "a.b", "bb"),
        ("append", "a", "a1"), ("replace", "a.b", "RB"),
        ("replace", "x", "RX"), ("after", "x", "xa"),
        ("append", "b.c", "bc1")]),
    ("event_order", None, [
        ("append", "a.b.c", "add-in"), ("replace", "zzz", "rep-unmounted"),
        ("replace", "a.b", "RB1"), ("append", "q.w", "add-nopath"),
        ("replace", "a.b", "RB2"), ("replace", "a", "RA"),
        ("prepend", "b.zzz", "deg1"), ("append", ".bad", "add-invalid"),
        ("before", "x.zzz", "deg2")]),
    ("dup_paths", ["a", "a", "a.b", "a.b"], [
        ("append", "a", "1"), ("replace", "a.b", "R"),
        ("before", "a.b", "bb")]),
    ("no_paths", [], [("append", "a", "1"), ("replace", "a", "R")]),
    ("mounted_paths_claims", None, [
        ("append", "app", "app1"), ("prepend", "prompt.footer", "pf"),
        ("append", "prompt.footer.status", "pfs"),
        ("replace", "prompt.footer", "RPF"),
        ("append", "prompt.footer.status", "in-pfs"),
        ("before", "prompt.footer", "pf-before")]),
]

COMPOSE_CLAIMS = [
    ("before", "a.b", "bef1\nbef2"), ("prepend", "a.b", "pre"),
    ("append", "a.b", "app\n"), ("after", "a.b", ""),
    ("before", "x", "xb"), ("replace", "x", "rep\n\nrep2\n"),
    ("prepend", "x", "xpre"), ("after", "x", "xaft"),
    ("before", "y", "\n"), ("replace", "y", ""),
    ("after", "b", "b-after")]
# (label, path, children)
COMPOSE = [
    ("ab", "a.b", ["child1", "", "child2"]),
    ("x_replace", "x", ["child"]),
    ("y_replace_empty", "y", ["child", ""]),
    ("b_bucket", "b", []),
    ("unmounted", "nope", ["child"]),
    ("ab_nochildren", "a.b", []),
    ("spaces", "nope", [" ", "\t", "x"]),
    ("all_empty", "nope", ["", ""]),
]

LINES = [
    ("empty", []),
    ("texts", [("append", "a", ""), ("append", "a", "x\n"),
               ("append", "a", "\n"), ("append", "a", "a\n\nb"),
               ("append", "a", "\x00\xff\nz"), ("append", "a", "a\r\nb"),
               ("append", "a", "\n\n")]),
]


def ml_str(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif 32 <= o < 127:
            out.append(ch)
        else:
            out.append("\\%03d" % o)
    return '"' + "".join(out) + '"'


def rt_str(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif 32 <= o < 127:
            out.append(ch)
        else:
            out.append("\\x%02x" % o)
    return 'b"' + "".join(out) + '"'


def ml_claims(claims):
    if not claims:
        return "[]"
    return "[ " + "; ".join(
        "c %s %s %s" % (ml_str(a), ml_str(b), ml_str(t))
        for a, b, t in claims) + " ]"


def rt_claims(claims):
    if not claims:
        return "vec![]"
    return "vec![" + ", ".join(
        "c(%s, %s, %s)" % (rt_str(a), rt_str(b), rt_str(t))
        for a, b, t in claims) + "]"


def ml_paths(paths):
    return "[ " + "; ".join(ml_str(p) for p in paths) + " ]"


def rt_paths(paths):
    return "vec![" + ", ".join(rt_str(p) + ".to_vec()" for p in paths) + "]"


def gen_ml():
    L = []
    L.append("(* tui_slot: scenario fragment, assumes hex/p/po/pj.")
    L.append("   Output lines prefixed slot_, mirroring rattle_slot.inc.")
    L.append("   Generated by diff20/gen_slot.py from one table; claim")
    L.append("   encoding is length-prefixed fields. *)")
    L.append("let slot_run () =")
    L.append("  let module S = Tui_slot in")
    L.append("  let c placement path text : S.claim =")
    L.append("    { placement; path; text }")
    L.append("  in")
    L.append("  let enc s = string_of_int (String.length s) ^ \":\" ^ s in")
    L.append("  let claim_s (x : S.claim) =")
    L.append("    enc x.placement ^ enc x.path ^ enc x.text")
    L.append("  in")
    L.append("  let claims_s l = String.concat \",\" (List.map claim_s l) in")
    L.append("  let show label (r : S.resolved) =")
    L.append("    p (label ^ \"_slotted\")")
    L.append("      (String.concat \";\"")
    L.append("         (List.map")
    L.append("            (fun (path, (s : S.slotted)) ->")
    L.append("              enc path ^ \"B[\" ^ claims_s s.before ^ \"]P[\"")
    L.append("              ^ claims_s s.prepend ^ \"]A[\" ^ claims_s s.append")
    L.append("              ^ \"]F[\" ^ claims_s s.after ^ \"]R\"")
    L.append("              ^ (match s.replace with")
    L.append("                 | None -> \"-\"")
    L.append("                 | Some w -> claim_s w))")
    L.append("            r.slotted));")
    L.append("    p (label ^ \"_suppressed\")")
    L.append("      (String.concat \";\"")
    L.append("         (List.map")
    L.append("            (fun (s : S.suppressed) ->")
    L.append("              claim_s s.claim ^ \"by\"")
    L.append("              ^ (match s.by with")
    L.append("                 | None -> \"-\"")
    L.append("                 | Some w -> claim_s w))")
    L.append("            r.suppressed));")
    L.append("    p (label ^ \"_degraded\")")
    L.append("      (String.concat \";\"")
    L.append("         (List.map")
    L.append("            (fun (d : S.degraded) ->")
    L.append("              claim_s d.claim ^ \"to\" ^ enc d.to_path)")
    L.append("            r.degraded))")
    L.append("  in")
    L.append("  let lines_s l = String.concat \";\" (List.map enc l) in")
    L.append("  let paths = %s in" % ml_paths(PATHS))
    for i, (a, b) in enumerate(CONTAINS):
        L.append("  p \"slot_contains_%d\" (string_of_bool (S.contains %s %s));"
                 % (i, ml_str(a), ml_str(b)))
    for i, pth in enumerate(VALID):
        L.append("  p \"slot_valid_%d\" (string_of_bool (S.valid_path %s));"
                 % (i, ml_str(pth)))
        L.append("  p \"slot_depth_%d\" (string_of_int (S.depth %s));"
                 % (i, ml_str(pth)))
    for i, (pth, ps) in enumerate(ANCESTOR):
        L.append("  po \"slot_ancestor_%d\" (S.surviving_ancestor %s %s);"
                 % (i, ml_str(pth), ml_paths(ps)))
    for i, (h, sb) in enumerate([(True, True), (True, False),
                                  (False, True), (False, False)]):
        L.append("  p \"slot_mounted_%d\" (lines_s (S.mounted_paths ~home:%s ~sidebar:%s));"
                 % (i, "true" if h else "false", "true" if sb else "false"))
    e = "S.empty_slotted"
    L.append("  p \"slot_empty_slotted\" (string_of_int (List.length %s.before)"
             " ^ \",\" ^ string_of_int (List.length %s.prepend)"
             " ^ \",\" ^ string_of_int (List.length %s.append)"
             " ^ \",\" ^ string_of_int (List.length %s.after)"
             " ^ \",\" ^ string_of_bool (%s.replace <> None));"
             % (e, e, e, e, e))
    for label, paths, claims in RESOLVE:
        ps = "paths" if paths is None else ml_paths(paths)
        L.append("  show \"slot_%s\" (S.resolve ~paths:%s %s);"
                 % (label, ps, ml_claims(claims)))
    L.append("  let base = S.resolve ~paths %s in" % ml_claims(COMPOSE_CLAIMS))
    L.append("  show \"slot_compose_base\" base;")
    for label, pth, children in COMPOSE:
        ch = ml_paths(children)
        L.append("  p \"slot_compose_lines_%s\" (lines_s (S.compose_lines base %s %s));"
                 % (label, ml_str(pth), ch))
        L.append("  p \"slot_compose_inline_%s\" (S.compose_inline base %s %s);"
                 % (label, ml_str(pth), ch))
    for label, claims in LINES:
        L.append("  p \"slot_lines_%s\" (lines_s (S.lines_of_claims %s));"
                 % (label, ml_claims(claims)))
    L.append("  let absent = S.slotted_for base \"nope\" in")
    L.append("  p \"slot_for_absent\" (string_of_int (List.length absent.before)"
             " ^ \",\" ^ string_of_bool (absent.replace <> None));")
    L.append("  let present = S.slotted_for base \"x\" in")
    L.append("  po \"slot_for_present_replace\""
             " (Option.map claim_s present.replace);")
    L.append("  p \"slot_for_present_before\" (claims_s present.before)")
    return "\n".join(L) + "\n"


def gen_rt():
    L = []
    L.append("// tui_slot: scenario fragment, assumes hex/p/po/pj and")
    L.append("// crate::tui_slot declared. Output lines prefixed slot_,")
    L.append("// mirroring oracle_slot.inc. Generated by")
    L.append("// diff20/gen_slot.py from one table; claim encoding is")
    L.append("// length-prefixed fields.")
    L.append("pub fn run_slot() {")
    L.append("    use crate::tui_slot as s;")
    L.append("    fn c(placement: &[u8], path: &[u8], text: &[u8]) -> s::Claim {")
    L.append("        s::Claim {")
    L.append("            placement: placement.to_vec(),")
    L.append("            path: path.to_vec(),")
    L.append("            text: text.to_vec(),")
    L.append("        }")
    L.append("    }")
    L.append("    fn enc(out: &mut Vec<u8>, v: &[u8]) {")
    L.append("        out.extend_from_slice(format!(\"{}:\", v.len()).as_bytes());")
    L.append("        out.extend_from_slice(v);")
    L.append("    }")
    L.append("    fn claim_s(x: &s::Claim) -> Vec<u8> {")
    L.append("        let mut out = Vec::new();")
    L.append("        enc(&mut out, &x.placement);")
    L.append("        enc(&mut out, &x.path);")
    L.append("        enc(&mut out, &x.text);")
    L.append("        out")
    L.append("    }")
    L.append("    fn claims_s(l: &[s::Claim]) -> Vec<u8> {")
    L.append("        let mut out = Vec::new();")
    L.append("        for (i, x) in l.iter().enumerate() {")
    L.append("            if i > 0 { out.push(b','); }")
    L.append("            out.extend_from_slice(&claim_s(x));")
    L.append("        }")
    L.append("        out")
    L.append("    }")
    L.append("    fn opt_s(o: &Option<s::Claim>) -> Vec<u8> {")
    L.append("        match o {")
    L.append("            None => b\"-\".to_vec(),")
    L.append("            Some(w) => claim_s(w),")
    L.append("        }")
    L.append("    }")
    L.append("    fn show(label: &str, r: &s::Resolved) {")
    L.append("        let mut slotted = Vec::new();")
    L.append("        for (i, (path, slot)) in r.slotted.iter().enumerate() {")
    L.append("            if i > 0 { slotted.push(b';'); }")
    L.append("            enc(&mut slotted, path);")
    L.append("            slotted.extend_from_slice(b\"B[\");")
    L.append("            slotted.extend_from_slice(&claims_s(&slot.before));")
    L.append("            slotted.extend_from_slice(b\"]P[\");")
    L.append("            slotted.extend_from_slice(&claims_s(&slot.prepend));")
    L.append("            slotted.extend_from_slice(b\"]A[\");")
    L.append("            slotted.extend_from_slice(&claims_s(&slot.append));")
    L.append("            slotted.extend_from_slice(b\"]F[\");")
    L.append("            slotted.extend_from_slice(&claims_s(&slot.after));")
    L.append("            slotted.extend_from_slice(b\"]R\");")
    L.append("            slotted.extend_from_slice(&opt_s(&slot.replace));")
    L.append("        }")
    L.append("        p(&format!(\"{}_slotted\", label), &slotted);")
    L.append("        let mut suppressed = Vec::new();")
    L.append("        for (i, x) in r.suppressed.iter().enumerate() {")
    L.append("            if i > 0 { suppressed.push(b';'); }")
    L.append("            suppressed.extend_from_slice(&claim_s(&x.claim));")
    L.append("            suppressed.extend_from_slice(b\"by\");")
    L.append("            suppressed.extend_from_slice(&opt_s(&x.by));")
    L.append("        }")
    L.append("        p(&format!(\"{}_suppressed\", label), &suppressed);")
    L.append("        let mut degraded = Vec::new();")
    L.append("        for (i, d) in r.degraded.iter().enumerate() {")
    L.append("            if i > 0 { degraded.push(b';'); }")
    L.append("            degraded.extend_from_slice(&claim_s(&d.claim));")
    L.append("            degraded.extend_from_slice(b\"to\");")
    L.append("            enc(&mut degraded, &d.to_path);")
    L.append("        }")
    L.append("        p(&format!(\"{}_degraded\", label), &degraded);")
    L.append("    }")
    L.append("    fn lines_s(l: &[Vec<u8>]) -> Vec<u8> {")
    L.append("        let mut out = Vec::new();")
    L.append("        for (i, line) in l.iter().enumerate() {")
    L.append("            if i > 0 { out.push(b';'); }")
    L.append("            enc(&mut out, line);")
    L.append("        }")
    L.append("        out")
    L.append("    }")
    L.append("    fn bool_s(v: bool) -> Vec<u8> {")
    L.append("        if v { b\"true\".to_vec() } else { b\"false\".to_vec() }")
    L.append("    }")
    L.append("    let paths: Vec<Vec<u8>> = %s;" % rt_paths(PATHS))
    for i, (a, b) in enumerate(CONTAINS):
        L.append("    p(\"slot_contains_%d\", &bool_s(s::contains(%s, %s)));"
                 % (i, rt_str(a), rt_str(b)))
    for i, pth in enumerate(VALID):
        L.append("    p(\"slot_valid_%d\", &bool_s(s::valid_path(%s)));"
                 % (i, rt_str(pth)))
        L.append("    p(\"slot_depth_%d\", format!(\"{}\", s::depth(%s)).as_bytes());"
                 % (i, rt_str(pth)))
    for i, (pth, ps) in enumerate(ANCESTOR):
        L.append("    po(\"slot_ancestor_%d\", &s::surviving_ancestor(%s, &%s));"
                 % (i, rt_str(pth), rt_paths(ps)))
    for i, (h, sb) in enumerate([(True, True), (True, False),
                                  (False, True), (False, False)]):
        L.append("    p(\"slot_mounted_%d\", &lines_s(&s::mounted_paths(%s, %s)));"
                 % (i, "true" if h else "false", "true" if sb else "false"))
    L.append("    let e = s::empty_slotted();")
    L.append("    p(\"slot_empty_slotted\", format!(\"{},{},{},{},{}\","
             " e.before.len(), e.prepend.len(), e.append.len(),"
             " e.after.len(), e.replace.is_some()).as_bytes());")
    for label, paths, claims in RESOLVE:
        ps = "&paths" if paths is None else "&" + rt_paths(paths)
        L.append("    show(\"slot_%s\", &s::resolve(%s, &%s));"
                 % (label, ps, rt_claims(claims)))
    L.append("    let base = s::resolve(&paths, &%s);" % rt_claims(COMPOSE_CLAIMS))
    L.append("    show(\"slot_compose_base\", &base);")
    for label, pth, children in COMPOSE:
        ch = rt_paths(children)
        L.append("    p(\"slot_compose_lines_%s\","
                 " &lines_s(&s::compose_lines(&base, %s, &%s)));"
                 % (label, rt_str(pth), ch))
        L.append("    p(\"slot_compose_inline_%s\","
                 " &s::compose_inline(&base, %s, &%s));"
                 % (label, rt_str(pth), ch))
    for label, claims in LINES:
        L.append("    p(\"slot_lines_%s\", &lines_s(&s::lines_of_claims(&%s)));"
                 % (label, rt_claims(claims)))
    L.append("    let absent = s::slotted_for(&base, b\"nope\");")
    L.append("    p(\"slot_for_absent\", format!(\"{},{}\", absent.before.len(),"
             " absent.replace.is_some()).as_bytes());")
    L.append("    let present = s::slotted_for(&base, b\"x\");")
    L.append("    po(\"slot_for_present_replace\","
             " &present.replace.as_ref().map(|w| claim_s(w)));")
    L.append("    p(\"slot_for_present_before\", &claims_s(&present.before));")
    L.append("}")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    with open(os.path.join(HERE, "oracle_slot.inc"), "w") as f:
        f.write(gen_ml())
    with open(os.path.join(HERE, "rattle_slot.inc"), "w") as f:
        f.write(gen_rt())
    print("wrote oracle_slot.inc rattle_slot.inc")

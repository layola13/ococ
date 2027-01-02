#!/usr/bin/env python3
# Generate slice23 drivers from the three per-module inc pairs.
import pathlib

here = pathlib.Path(__file__).resolve().parent
mods = ["tui_slash", "background_jobs", "debug_log"]

oracle_head = """(* Differential driver, slice 23: tui_slash /
   background_jobs / debug_log (full modules). Generated
   by gen_drivers.py from the *_oracle.inc fragments;
   scenario-for-scenario mirror of src/main23.rt.
   Fixture /tmp/xhj_rattle23_fix reset by run_diff23.sh
   before each side. Oracle substitutes: tui_input.ml is
   the verbatim lib/tui_input.ml 61-91 subset extract;
   other .ml copied verbatim from cat-sla/lib. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b
let p l s = Printf.printf "%s %s\\n" l (hex s)
let pi l i = Printf.printf "%s %d\\n" l i
let pb l b = Printf.printf "%s %b\\n" l b

"""
oracle = oracle_head + "\n".join(
    (here / f"{m}_oracle.inc").read_text() for m in mods
) + "\nlet () = ts_run (); bj_probe (); dl_probe ()\n"
(here / "oracle_main23.ml").write_text(oracle)

rattle_head = """// Differential driver, slice 23: tui_slash /
// background_jobs / debug_log (full modules). Generated
// by diff23/gen_drivers.py from the *_rattle.inc
// fragments; scenario-for-scenario mirror of
// diff23/oracle_main23.ml. Fixture /tmp/xhj_rattle23_fix
// reset by run_diff23.sh before each side; env/clock/FS
// doubled here to mirror oracle putenv / real clock /
// real FS.
pub mod background_jobs;
pub mod debug_log;
pub mod filename_util;
pub mod json;
pub mod tui_slash;

use std::cell::{Cell, RefCell};
use std::rc::Rc;

fn hex(s: &[u8]) -> String {
    let mut out = String::new();
    for b in s {
        out.push_str(&format!("{:02x}", b));
    }
    out
}

fn p(label: &str, s: &[u8]) {
    println!("{} {}", label, hex(s));
}

fn pi(label: &str, i: i64) {
    println!("{} {}", label, i);
}

fn pb(label: &str, b: bool) {
    println!("{} {}", label, b);
}

"""
rattle = rattle_head + "\n".join(
    (here / f"{m}_rattle.inc").read_text() for m in mods
) + "\nfn main() { ts_run(); bj_probe(); dl_probe(); }\n"
(here.parent / "src" / "main23.rt").write_text(rattle)
print("generated oracle_main23.ml and src/main23.rt")

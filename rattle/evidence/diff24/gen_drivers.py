#!/usr/bin/env python3
# Generate slice24 drivers from the three per-module inc pairs.
import pathlib

here = pathlib.Path(__file__).resolve().parent
mods = ["mime", "drive_ui", "runner_multistep"]

oracle_head = """(* Differential driver, slice 24: mime (full) /
   drive_ui / runner_multistep (full modules). Generated
   by gen_drivers.py from the *_oracle.inc fragments;
   scenario-for-scenario mirror of src/main24.rt.
   Oracle .ml copied verbatim from cat-sla/lib by
   run_diff24.sh, except runner_dep_*/drive_dep_*
   substitutes noted there. *)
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
) + "\nlet () = mime_run (); drive_run (); runner_run ()\n"
(here / "oracle_main24.ml").write_text(oracle)

rattle_head = """// Differential driver, slice 24: mime (full) /
// drive_ui / runner_multistep (full modules). Generated
// by diff24/gen_drivers.py from the *_rattle.inc
// fragments; scenario-for-scenario mirror of
// diff24/oracle_main24.ml.
pub mod drive_ui;
pub mod json;
pub mod mime;
pub mod runner_multistep;
pub mod sha1;
pub mod websocket;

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
def strip_uses(text):
    # Fragments carry their own std use lines for standalone
    # checks; the driver head already provides them.
    drop = {
        "use std::cell::{Cell, RefCell};",
        "use std::cell::RefCell;",
        "use std::rc::Rc;",
    }
    return "\n".join(
        line for line in text.splitlines() if line.strip() not in drop
    )


rattle = rattle_head + "\n".join(
    strip_uses((here / f"{m}_rattle.inc").read_text()) for m in mods
) + "\nfn main() { mime_run(); drive_run(); runner_run(); }\n"
(here.parent / "src" / "main24.rt").write_text(rattle)
print("generated oracle_main24.ml and src/main24.rt")

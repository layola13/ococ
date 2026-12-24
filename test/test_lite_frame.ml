open Ocaml_opencode_lib

(* Frame-descriptor table shrink (mem_stubs.c) + idle trim-only:
   safety invariants that hold whether or not this test binary's
   table is big enough to shrink (the size win is measured on the
   release binary, docs/LITE-STAGE0.md). After configure, stack
   scanning (Gc.compact under deep recursion) and backtraces must
   work, and a second configure must not shrink again. *)

let rec deep n acc =
  if n = 0 then begin
    (* force a stack scan with ~2000 live frames *)
    Gc.compact ();
    acc
  end
  else deep (n - 1) (n :: acc)

let () =
  Printexc.record_backtrace true;
  Gc_policy.configure ();
  let saved = Gc_policy.frame_table_saved_bytes () in
  assert (saved >= 0);
  (* idempotent: table already at final load, no second shrink *)
  Gc_policy.configure ();
  assert (Gc_policy.frame_table_saved_bytes () = 0);
  let xs = deep 2000 [] in
  assert (List.length xs = 2000);
  (* backtrace lookup walks the (possibly shrunk) table *)
  (try raise (Failure "lite-frame-probe")
   with Failure _ ->
     let bt = Printexc.get_backtrace () in
     assert (String.length bt > 0));
  (* idle trim-only path: quiet tick past idle_after, no growth *)
  Gc_policy.idle_tick ~idle_for:30.0;
  Gc.compact ();
  Printf.printf "lite_frame ok saved=%d\n" saved

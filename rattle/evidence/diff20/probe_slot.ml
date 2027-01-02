(* Probe: pin Tui_slot oracle semantics (slice20).
   Compile: ocamlc -w -a -o probe_slot tui_slot.ml probe_slot.ml
   (tui_slot.ml is a verbatim copy of cat-sla/lib/tui_slot.ml). *)
module S = Tui_slot

let c placement path text : S.claim = { placement; path; text }
let cs (x : S.claim) = Printf.sprintf "%s@%s=%S" x.placement x.path x.text
let cl l = "[" ^ String.concat "; " (List.map cs l) ^ "]"

let show label (r : S.resolved) =
  Printf.printf "== %s\n" label;
  List.iter
    (fun (path, (s : S.slotted)) ->
      Printf.printf "  slot %S before=%s prepend=%s append=%s after=%s replace=%s\n"
        path (cl s.before) (cl s.prepend) (cl s.append) (cl s.after)
        (match s.replace with None -> "None" | Some w -> cs w))
    r.slotted;
  List.iter
    (fun (s : S.suppressed) ->
      Printf.printf "  suppressed %s by %s\n" (cs s.claim)
        (match s.by with None -> "None" | Some w -> cs w))
    r.suppressed;
  List.iter
    (fun (d : S.degraded) ->
      Printf.printf "  degraded %s to %S\n" (cs d.claim) d.to_path)
    r.degraded

let paths =
  [ "app"; "a"; "a.b"; "a.b.c"; "a.x"; "b"; "b.c"; "x"; "y"; "prompt.footer";
    "prompt.footer.status" ]

let () =
  (* direct helpers *)
  List.iter
    (fun (a, p) -> Printf.printf "contains %S %S = %b\n" a p (S.contains a p))
    [ ("a", "a"); ("a", "a."); ("a", "a.b"); ("a", "ab.c"); ("", ".a");
      ("", "a"); ("a.b", "a.b.c"); ("a.b", "a.bc"); ("a", "a..b") ];
  List.iter
    (fun p ->
      Printf.printf "valid_path %S = %b depth=%d\n" p (S.valid_path p)
        (S.depth p))
    [ ""; "."; ".."; ".a"; "a."; "a..b"; "a...b"; "a"; "a.b"; "a-b_c";
      "a b.c"; "\255.\254"; "a.."; "..a" ];
  List.iter
    (fun (p, ps) ->
      Printf.printf "surviving_ancestor %S [%s] = %s\n" p
        (String.concat ";" ps)
        (match S.surviving_ancestor p ps with
         | None -> "None"
         | Some s -> Printf.sprintf "Some %S" s))
    [ ("a.b.c", [ "a"; "a.b" ]); ("a.b.c", [ "a" ]); ("a.b.c", []);
      ("a", [ "a" ]); ("a.b", [ "a.b" ]); (".a.b", [ ""; ".a" ]);
      (".a.b", [ "" ]); ("a..b", [ "a"; "a." ]); ("a..b", [ "a" ]);
      ("a.b.", [ "a.b"; "a" ]); ("a.b.c", [ "a.b.c"; "a" ]) ];
  List.iter
    (fun (h, sb) ->
      Printf.printf "mounted_paths home=%b sidebar=%b = [%s]\n" h sb
        (String.concat "; " (S.mounted_paths ~home:h ~sidebar:sb)))
    [ (true, true); (true, false); (false, true); (false, false) ];
  (* empty / basic additive + unknown placements *)
  show "empty" (S.resolve ~paths []);
  show "basic"
    (S.resolve ~paths
       [ c "before" "a.b" "B1"; c "prepend" "a.b" "P1"; c "append" "a.b" "A1";
         c "after" "a.b" "F1"; c "weird" "a.b" "W1"; c "Replace" "a.b" "W2";
         c "" "a.b" "W3"; c " replace" "a.b" "W4"; c "before" "a.b" "B2" ]);
  (* replace same target: last wins *)
  show "replace-same"
    (S.resolve ~paths
       [ c "replace" "a.b" "R1"; c "replace" "a.b" "R2";
         c "replace" "a.b" "R3" ]);
  (* nested replace both orders + sibling *)
  show "nested-inner-first"
    (S.resolve ~paths
       [ c "replace" "a.b.c" "RC"; c "replace" "a.b" "RB";
         c "replace" "a" "RA"; c "replace" "a.x" "RX"; c "replace" "b" "RBB" ]);
  show "nested-outer-first"
    (S.resolve ~paths
       [ c "replace" "a" "RA"; c "replace" "a.b" "RB";
         c "replace" "a.b.c" "RC"; c "replace" "b.c" "RBC" ]);
  show "nested-overwrite"
    (S.resolve ~paths
       [ c "replace" "a.b" "RB1"; c "replace" "a.b" "RB2";
         c "replace" "a" "RA" ]);
  (* replace unmounted / invalid: suppressed, never degrade *)
  show "replace-unmounted"
    (S.resolve ~paths
       [ c "replace" "a.zzz" "R1"; c "replace" "zzz" "R2";
         c "replace" "" "R3"; c "replace" ".a" "R4"; c "replace" "a." "R5";
         c "replace" "a..b" "R6" ]);
  show "replace-invalid-mounted"
    (S.resolve ~paths:(".a" :: "a..b" :: paths)
       [ c "replace" ".a" "R1"; c "append" "a..b" "A1" ]);
  (* additive vs boundary: inside / on itself / sibling / ancestor *)
  show "boundary-additive"
    (S.resolve ~paths
       [ c "replace" "a.b" "RB";
         c "before" "a.b.c" "in-before"; c "prepend" "a.b.c" "in-prepend";
         c "append" "a.b.c" "in-append"; c "after" "a.b.c" "in-after";
         c "weird" "a.b.c" "in-weird"; c "prepend" "a.b" "on-prepend";
         c "append" "a.b" "on-append"; c "before" "a.b" "on-before";
         c "after" "a.b" "on-after"; c "weird" "a.b" "on-weird";
         c "prepend" "a" "anc-prepend"; c "append" "a.x" "sib-append";
         c "append" "a.b.zzz" "in-unmounted" ]);
  (* degrade: nearest surviving ancestor, to append bucket *)
  show "degrade"
    (S.resolve ~paths
       [ c "prepend" "a.zzz" "D1"; c "before" "b.zz.yyy" "D2";
         c "after" "x.y" "D3"; c "append" "a.b.zzz" "D4";
         c "weird" "b.q" "D5"; c "append" "zzz.yyy" "D6";
         c "append" "zzz" "D7"; c "before" "prompt.footer.zzz" "D8" ]);
  show "degrade-into-boundary-ancestor"
    (S.resolve ~paths
       [ c "replace" "a" "RA"; c "append" "a.zzz" "D1";
         c "before" "a.zzz" "D2"; c "prepend" "a" "D3" ]);
  (* invalid additive paths *)
  show "invalid-additive"
    (S.resolve ~paths
       (List.map (fun p -> c "append" p ("T:" ^ p))
          [ ""; ".a"; "a."; "a..b"; ".."; "."; "a...b" ]));
  (* slotted order: bucket first-appearance *)
  show "bucket-order"
    (S.resolve ~paths
       [ c "append" "b" "1"; c "append" "a" "2"; c "append" "b" "3";
         c "before" "a.x" "4"; c "append" "a" "5" ]);
  (* slotted order: boundary fold front, equal depth stability *)
  show "boundary-order-equal-depth"
    (S.resolve ~paths
       [ c "replace" "x" "RX"; c "replace" "y" "RY"; c "replace" "b" "RB" ]);
  show "boundary-order-mixed-depth"
    (S.resolve ~paths
       [ c "replace" "a.b" "RB"; c "replace" "x" "RX";
         c "replace" "a.x" "RXX"; c "replace" "y" "RY" ]);
  show "boundary-plus-buckets"
    (S.resolve ~paths
       [ c "append" "b" "b1"; c "before" "a.b" "bb"; c "append" "a" "a1";
         c "replace" "a.b" "RB"; c "replace" "x" "RX";
         c "after" "x" "xa"; c "append" "b.c" "bc1" ]);
  (* suppressed/degraded event order across passes *)
  show "event-order"
    (S.resolve ~paths
       [ c "append" "a.b.c" "add-in"; c "replace" "zzz" "rep-unmounted";
         c "replace" "a.b" "RB1"; c "append" "q.w" "add-nopath";
         c "replace" "a.b" "RB2"; c "replace" "a" "RA";
         c "prepend" "b.zzz" "deg1"; c "append" ".bad" "add-invalid";
         c "before" "x.zzz" "deg2" ]);
  (* duplicate paths / empty paths *)
  show "dup-paths"
    (S.resolve ~paths:[ "a"; "a"; "a.b" ] [ c "append" "a" "1" ]);
  show "no-paths"
    (S.resolve ~paths:[] [ c "append" "a" "1"; c "replace" "a" "R" ]);
  (* compose *)
  let r =
    S.resolve ~paths
      [ c "before" "a.b" "bef1\nbef2"; c "prepend" "a.b" "pre";
         c "append" "a.b" "app\n"; c "after" "a.b" "";
         c "before" "x" "xb"; c "replace" "x" "rep\n\nrep2\n";
         c "prepend" "x" "xpre"; c "after" "x" "xaft" ]
  in
  show "compose-base" r;
  let lines label l =
    Printf.printf "%s = [%s]\n" label
      (String.concat "; " (List.map (Printf.sprintf "%S") l))
  in
  lines "compose_lines a.b" (S.compose_lines r "a.b" [ "child1"; ""; "child2" ]);
  lines "compose_lines x(replace)" (S.compose_lines r "x" [ "child" ]);
  lines "compose_lines unmounted" (S.compose_lines r "nope" [ "child" ]);
  Printf.printf "compose_inline a.b = %S\n"
    (S.compose_inline r "a.b" [ "child1"; ""; "child2" ]);
  Printf.printf "compose_inline x = %S\n" (S.compose_inline r "x" [ "child" ]);
  Printf.printf "compose_inline empty = %S\n"
    (S.compose_inline (S.resolve ~paths []) "a" [ ""; "" ]);
  Printf.printf "compose_inline spaces = %S\n"
    (S.compose_inline (S.resolve ~paths []) "a" [ " "; "x" ]);
  lines "lines_of_claims empty" (S.lines_of_claims []);
  lines "lines_of_claims texts"
    (S.lines_of_claims
       [ c "append" "a" ""; c "append" "a" "x\n"; c "append" "a" "\n";
         c "append" "a" "a\n\nb"; c "append" "a" "\000\255\nz" ]);
  let s = S.slotted_for r "nope" in
  Printf.printf "slotted_for absent: before=%d replace=%b\n"
    (List.length s.before) (s.replace <> None);
  let e = S.empty_slotted in
  Printf.printf "empty_slotted: %d %d %d %d %b\n" (List.length e.before)
    (List.length e.prepend) (List.length e.append) (List.length e.after)
    (e.replace <> None)

(* Map.Make / Set.Make functors with deterministic iteration order.
   Exercises functor application, balanced-tree insert/find/bindings,
   set union/inter/diff/cardinal/elements, option matching. *)
module SMap = Map.Make (String)
module ISet = Set.Make (Int)

let () =
  let m =
    List.fold_left
      (fun m (k, v) -> SMap.add k v m)
      SMap.empty
      [ ("gamma", 3); ("alpha", 1); ("delta", 4); ("beta", 2); ("alpha", 10) ]
  in
  Printf.printf "cardinal=%d alpha=%d\n" (SMap.cardinal m)
    (SMap.find "alpha" m);
  SMap.iter (fun k v -> Printf.printf "%s=%d\n" k v) m;
  let m2 = SMap.remove "beta" m in
  Printf.printf "beta gone=%b bindings=%d\n"
    (SMap.find_opt "beta" m2 = None)
    (List.length (SMap.bindings m2));
  let a = ISet.of_list [ 5; 3; 9; 3; 1; 7 ] in
  let b = ISet.of_list [ 3; 4; 5; 6 ] in
  let show name s =
    Printf.printf "%s:" name;
    ISet.iter (fun x -> Printf.printf " %d" x) s;
    Printf.printf " (cardinal %d)\n" (ISet.cardinal s)
  in
  show "a" a;
  show "union" (ISet.union a b);
  show "inter" (ISet.inter a b);
  show "diff" (ISet.diff a b);
  Printf.printf "mem 7 in a=%b subset=%b\n" (ISet.mem 7 a) (ISet.subset b a)

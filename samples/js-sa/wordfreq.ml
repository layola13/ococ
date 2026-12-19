(* Hashtbl word frequency with deterministic sorted output.
   Exercises Hashtbl create/add/find/replace/fold/length, String
   split-on-char style scanning, List.sort with a comparator closure. *)
let text =
  "the quick brown fox jumps over the lazy dog the fox runs \
   and the dog sleeps while the quick fox watches the dog"

let words s =
  let n = String.length s in
  let rec loop i start acc =
    if i = n then
      if start < n then String.sub s start (n - start) :: acc else acc
    else if s.[i] = ' ' then
      loop (i + 1) (i + 1)
        (if start < i then String.sub s start (i - start) :: acc else acc)
    else loop (i + 1) start acc
  in
  List.rev (loop 0 0 [])

let () =
  let tbl = Hashtbl.create 64 in
  let ws = words text in
  List.iter
    (fun w ->
      let c = try Hashtbl.find tbl w with Not_found -> 0 in
      Hashtbl.replace tbl w (c + 1))
    ws;
  let pairs = Hashtbl.fold (fun w c acc -> (w, c) :: acc) tbl [] in
  let sorted =
    List.sort
      (fun (w1, c1) (w2, c2) ->
        if c1 <> c2 then compare c2 c1 else compare w1 w2)
      pairs
  in
  Printf.printf "words=%d distinct=%d\n" (List.length ws) (Hashtbl.length tbl);
  List.iter (fun (w, c) -> Printf.printf "%s %d\n" w c) sorted;
  Hashtbl.remove tbl "the";
  Printf.printf "after remove the: distinct=%d mem=%b\n" (Hashtbl.length tbl)
    (Hashtbl.mem tbl "the")

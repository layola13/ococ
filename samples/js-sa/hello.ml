(* Hello, world -- with a little real standard library in it, so a
   green run means more than print_endline working. List is the
   official OCaml 4.14.1 source vendored under stdlib/ and compiled
   by ocaml-sa itself; the string concatenation, the closure List.iter
   calls, and the list itself all go through the ordinary heap
   representation. *)

let greet name = print_endline ("  hello, " ^ name ^ "!")

let () =
  print_endline "Hello, world!";
  let names = [ "OCaml"; "SA"; "x86-64" ] in
  List.iter greet names;
  let total = List.fold_left (fun acc n -> acc + String.length n) 0 names in
  print_endline
    ("greeted " ^ string_of_int (List.length names) ^ " names, "
     ^ string_of_int total ^ " characters in all")

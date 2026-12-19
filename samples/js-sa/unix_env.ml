(* Unix env sample: getenv / putenv / getcwd / argv. The harness
   injects JS_SA_MARKER=hello42, runs in a cwd whose basename is
   js-sa-cwd, and passes fixed args (one two) on every side
   (stock OCaml for the expected output, SA interp, node). Only
   argv[1..] are printed: argv[0] is the program path and differs
   per side by construction. *)

let show name =
  match Sys.getenv_opt name with
  | Some v -> Printf.printf "%s=%s\n" name v
  | None -> Printf.printf "%s=<unset>\n" name

let () =
  show "JS_SA_MARKER";
  show "JS_SA_ABSENT";
  Unix.putenv "JS_SA_MARKER" "changed";
  show "JS_SA_MARKER";
  Unix.putenv "JS_SA_NEW" "fresh";
  show "JS_SA_NEW";
  let cwd = Sys.getcwd () in
  Printf.printf "cwd_base=%s\n" (Filename.basename cwd);
  Printf.printf "argc=%d\n" (Array.length Sys.argv);
  Array.iteri
    (fun i a -> if i > 0 then Printf.printf "argv%d=%s\n" i a)
    Sys.argv

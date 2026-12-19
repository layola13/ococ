open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let () =
  (* --clang: compile-time target switch for the sa-c line
     (emit_c consumes the same .sa text and produces .c for
     clang; no separate dialect). Global bool flag, listed in
     root help, scanned before dispatch. *)
  assert (contains Cli.root_help "--clang");
  assert (List.mem "--clang" Cli.global_bool_flags);
  assert (Cli.is_global_flag_token "--clang");
  assert (Cli.is_global_flag_token "--no-clang");
  assert (Cli.clang_mode_of_args [ "--clang" ]);
  assert (Cli.clang_mode_of_args [ "run"; "--clang"; "hi" ]);
  assert (not (Cli.clang_mode_of_args [ "run"; "hi" ]));
  assert (not (Cli.clang_mode_of_args [ "--clang"; "--no-clang" ]));
  assert (Cli.clang_mode_of_args [ "--no-clang"; "--clang" ]);
  assert (not (Cli.clang_mode_of_args [ "--"; "--clang" ]));
  print_endline "test_clang ok"

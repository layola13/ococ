open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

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
  (* --clang pipeline smoke: OPENCODE_CLANG_SA names the .sa
     input (komodo ocaml-sa output); emit_c via the sa driver
     (OPENCODE_CLANG_SA_BIN, default "sa") produces .c, the C
     compiler (OPENCODE_CLANG_CC, default clang else cc)
     produces the exe (OPENCODE_CLANG_OUT, default input path
     without extension), and the exe runs as the smoke step. *)
  let env_of pairs name = List.assoc_opt name pairs in
  assert (Cli.clang_pipeline_config_of_env (env_of []) = None);
  assert (
    Cli.clang_pipeline_config_of_env (env_of [ ("OPENCODE_CLANG_SA", "") ])
    = None);
  (match
     Cli.clang_pipeline_config_of_env
       (env_of [ ("OPENCODE_CLANG_SA", "/tmp/mod.sa") ])
   with
   | Some cfg ->
       assert (cfg.Cli.sa_path = "/tmp/mod.sa");
       assert (cfg.Cli.sa_bin = "sa");
       assert (cfg.Cli.out_exe = "/tmp/mod");
       assert (cfg.Cli.cc = "clang" || cfg.Cli.cc = "cc")
   | None -> assert false);
  (match
     Cli.clang_pipeline_config_of_env
       (env_of
          [
            ("OPENCODE_CLANG_SA", "/tmp/mod.sa");
            ("OPENCODE_CLANG_SA_BIN", "/opt/sa");
            ("OPENCODE_CLANG_CC", "gcc");
            ("OPENCODE_CLANG_OUT", "/tmp/mod-bin");
          ])
   with
   | Some cfg ->
       assert (cfg.Cli.sa_bin = "/opt/sa");
       assert (cfg.Cli.cc = "gcc");
       assert (cfg.Cli.out_exe = "/tmp/mod-bin")
   | None -> assert false);
  (* Pipeline wiring with a fake sa driver emitting known C and
     the real C compiler; the produced exe must run. *)
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("ococ-clang-test-" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ());
  let fake_sa = Filename.concat dir "fake-sa" in
  write_file fake_sa
    "#!/bin/sh\n\
     if [ \"$1\" = \"--version\" ]; then echo \"sa ocaml-sci 0.1.0\"; exit 0; fi\n\
     out=\"\"\n\
     while [ $# -gt 0 ]; do\n\
     \  if [ \"$1\" = \"-o\" ]; then shift; out=\"$1\"; fi\n\
     \  shift\n\
     done\n\
     cat > \"$out\" <<'EOF'\n\
     #include <stdio.h>\n\
     int main(void) { printf(\"hello-clang-pipeline\\n\"); return 0; }\n\
     EOF\n";
  Unix.chmod fake_sa 0o755;
  let sa_path = Filename.concat dir "mod.sa" in
  write_file sa_path "// stand-in for komodo .sa output\n";
  let cc =
    match Sys.getenv_opt "OPENCODE_CLANG_TEST_CC" with
    | Some cc -> cc
    | None -> "cc"
  in
  (match
     Cli.clang_pipeline_run
       {
         Cli.sa_bin = fake_sa;
         cc;
         sa_path;
         out_exe = Filename.concat dir "mod";
       }
   with
   | Ok res ->
       assert (res.Cli.run_rc = 0);
       assert (contains res.Cli.run_stdout "hello-clang-pipeline");
       assert (Sys.file_exists res.Cli.c_path);
       assert (Sys.file_exists res.Cli.exe_path)
   | Error msg -> failwith ("clang pipeline failed: " ^ msg));
  (* A failing emit step is a loud Error, never a silent skip. *)
  let bad_sa = Filename.concat dir "bad-sa" in
  write_file bad_sa "#!/bin/sh\nexit 3\n";
  Unix.chmod bad_sa 0o755;
  (match
     Cli.clang_pipeline_run
       {
         Cli.sa_bin = bad_sa;
         cc;
         sa_path;
         out_exe = Filename.concat dir "mod2";
       }
   with
   | Ok _ -> assert false
   | Error msg -> assert (contains msg "emit_c"));
  (* Pin-in-tree (eval B step 1): bear accept pin recorded in
     sa-pin.txt and mirrored as a cli constant; pipeline startup
     probes the sa driver version surface before emit, env
     override OPENCODE_CLANG_SA_BIN retained. *)
  assert (Cli.clang_sa_pin = "54dc542");
  assert (Cli.clang_sa_version_ok "sa ocaml-sci 0.1.0\n");
  assert (not (Cli.clang_sa_version_ok "sa something-else 1.0\n"));
  assert (not (Cli.clang_sa_version_ok ""));
  (* --clang listed in every static completions script, bool
     pair shape like --standalone. *)
  List.iter
    (fun shell ->
      let script = Option.get (Completions.script shell) in
      assert (contains script "--clang");
      assert (contains script "--no-clang"))
    [ "bash"; "zsh"; "fish"; "powershell" ];
  (* hello.sa 24-extern collision registry (komodo relay 67759):
     16 exactly-named externs measured against emit_c, thr/time
     family names unpinned pending hello-externs.txt. Classes:
     builtin / libc / core / weak-stub / name-collision /
     unpinned. *)
  let collision = Cli.clang_hello_extern_collision in
  assert (List.length collision = 24);
  let class_of name = List.assoc_opt name collision in
  assert (class_of "sys_argc" = Some "builtin");
  assert (class_of "memmove" = Some "libc");
  assert (class_of "mmap" = Some "libc");
  assert (class_of "sa_env_get" = Some "core");
  assert (class_of "sa_fd_write" = Some "weak-stub");
  assert (class_of "sa_modstate_get" = Some "name-collision");
  assert (class_of "sa_modstate_set" = Some "name-collision");
  print_endline "test_clang ok"

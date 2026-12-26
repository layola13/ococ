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
       assert (not cfg.Cli.out_explicit);
       assert (contains cfg.Cli.cache_dir "clang");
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
            ("OPENCODE_CLANG_CACHE_DIR", "/tmp/clang-cache");
          ])
   with
   | Some cfg ->
       assert (cfg.Cli.sa_bin = "/opt/sa");
       assert (cfg.Cli.cc = "gcc");
       assert (cfg.Cli.out_exe = "/tmp/mod-bin");
       assert cfg.Cli.out_explicit;
       assert (cfg.Cli.cache_dir = "/tmp/clang-cache")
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
         out_explicit = true;
         cache_dir = Filename.concat dir "cache1";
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
         out_explicit = true;
         cache_dir = Filename.concat dir "cache-bad";
       }
   with
   | Ok _ -> assert false
   | Error msg -> assert (contains msg "emit_c"));
  (* Pin-in-tree (eval B step 1): bear accept pin recorded in
     sa-pin.txt and mirrored as a cli constant; pipeline startup
     probes the sa driver version surface before emit, env
     override OPENCODE_CLANG_SA_BIN retained. *)
  assert (Cli.clang_sa_pin = "3f4637f05389c8d94f85518df447669f945196ef");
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

  (* build-cache A: content-hash cache dir. Key covers .sa
     bytes + sa pin + cc argv/flags + cc --version line; hit
     skips emit+cc, pin/input change misses, corrupt entry
     rebuilds, OPENCODE_CLANG_OUT still receives the exe. *)
  let key1 =
    Cli.clang_cache_key ~sa_bytes:"mod-a" ~pin:Cli.clang_sa_pin
      ~cc_argv:[ "cc"; "-std=c99"; "-O2"; "-lm" ] ~cc_version:"cc 13"
  in
  assert (String.length key1 = 64);
  assert (
    key1
    = Cli.clang_cache_key ~sa_bytes:"mod-a" ~pin:Cli.clang_sa_pin
        ~cc_argv:[ "cc"; "-std=c99"; "-O2"; "-lm" ] ~cc_version:"cc 13");
  assert (
    key1
    <> Cli.clang_cache_key ~sa_bytes:"mod-b" ~pin:Cli.clang_sa_pin
         ~cc_argv:[ "cc"; "-std=c99"; "-O2"; "-lm" ] ~cc_version:"cc 13");
  assert (
    key1
    <> Cli.clang_cache_key ~sa_bytes:"mod-a" ~pin:"0000000"
         ~cc_argv:[ "cc"; "-std=c99"; "-O2"; "-lm" ] ~cc_version:"cc 13");
  assert (
    key1
    <> Cli.clang_cache_key ~sa_bytes:"mod-a" ~pin:Cli.clang_sa_pin
         ~cc_argv:[ "cc"; "-std=c99"; "-O2"; "-lm" ] ~cc_version:"cc 14");
  assert (Cli.clang_cache_max_entries > 0);
  let counter = Filename.concat dir "emit-count" in
  let counting_sa = Filename.concat dir "counting-sa" in
  write_file counting_sa
    ("#!/bin/sh\n\
      if [ \"$1\" = \"--version\" ]; then echo \"sa ocaml-sci 0.1.0\"; exit 0; fi\n\
      echo x >> " ^ counter ^ "\n\
      out=\"\"\n\
      while [ $# -gt 0 ]; do\n\
      \  if [ \"$1\" = \"-o\" ]; then shift; out=\"$1\"; fi\n\
      \  shift\n\
      done\n\
      cat > \"$out\" <<'EOF'\n\
      #include <stdio.h>\n\
      int main(void) { printf(\"hello-clang-cache\\n\"); return 0; }\n\
      EOF\n");
  Unix.chmod counting_sa 0o755;
  let emit_count () =
    if Sys.file_exists counter then
      let ic = open_in_bin counter in
      let n = in_channel_length ic in
      close_in ic;
      n / 2
    else 0
  in
  let cache_cfg =
    {
      Cli.sa_bin = counting_sa;
      cc;
      sa_path;
      out_exe = Filename.concat dir "mod-cache";
      out_explicit = false;
      cache_dir = Filename.concat dir "cache2";
    }
  in
  let run_cache cfg =
    match Cli.clang_pipeline_run cfg with
    | Ok res -> res
    | Error msg -> failwith ("clang cache pipeline failed: " ^ msg)
  in
  let r1 = run_cache cache_cfg in
  assert (not r1.Cli.cache_hit);
  assert (emit_count () = 1);
  assert (contains r1.Cli.exe_path "cache2");
  assert (contains r1.Cli.run_stdout "hello-clang-cache");
  let r2 = run_cache cache_cfg in
  assert r2.Cli.cache_hit;
  assert (emit_count () = 1);
  assert (r2.Cli.exe_path = r1.Cli.exe_path);
  (* input change misses *)
  write_file sa_path "// stand-in v2\n";
  let r3 = run_cache cache_cfg in
  assert (not r3.Cli.cache_hit);
  assert (emit_count () = 2);
  (* corrupt entry (exe removed) rebuilds, never runs partial *)
  Sys.remove r3.Cli.exe_path;
  let r4 = run_cache cache_cfg in
  assert (not r4.Cli.cache_hit);
  assert (emit_count () = 3);
  assert (Sys.file_exists r4.Cli.exe_path);
  (* explicit OUT receives a copy out of cache on hit *)
  let out_copy = Filename.concat dir "mod-copy" in
  let r5 =
    run_cache { cache_cfg with Cli.out_exe = out_copy; out_explicit = true }
  in
  assert r5.Cli.cache_hit;
  assert (r5.Cli.exe_path = out_copy);
  assert (Sys.file_exists out_copy);
  (* sa driver discovery (pin-eval B+A runtime half, sqrequest
     shape): OPENCODE_CLANG_SA_BIN env override wins verbatim,
     then exe-dir sibling (sa, release asset sa-<target>), then
     PATH; sibling that lost its exec bit is chmod-repaired;
     nothing found is None (config falls back to bare "sa",
     pin probe fails loud). *)
  let disc_dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("ococ-clang-disc-" ^ string_of_int (Unix.getpid ()))
  in
  let mkdir_p d =
    try Unix.mkdir d 0o755 with Unix.Unix_error _ -> ()
  in
  mkdir_p disc_dir;
  let exe_dir = Filename.concat disc_dir "exe" in
  let path_dir = Filename.concat disc_dir "path" in
  let empty_dir = Filename.concat disc_dir "empty" in
  mkdir_p exe_dir;
  mkdir_p path_dir;
  mkdir_p empty_dir;
  let discover pairs dirs =
    Cli.clang_sa_discover ~getenv:(env_of pairs) ~exe_dirs:dirs
  in
  assert (discover [] [ empty_dir ] = None);
  assert (
    discover [ ("OPENCODE_CLANG_SA_BIN", "/opt/sa") ] [ exe_dir ]
    = Some "/opt/sa");
  let path_sa = Filename.concat path_dir "sa" in
  write_file path_sa "#!/bin/sh\nexit 0\n";
  Unix.chmod path_sa 0o755;
  assert (
    discover [ ("PATH", path_dir) ] [ empty_dir ] = Some path_sa);
  let asset_sa = Filename.concat exe_dir "sa-linux-x64" in
  write_file asset_sa "#!/bin/sh\nexit 0\n";
  Unix.chmod asset_sa 0o755;
  assert (
    discover [ ("PATH", path_dir) ] [ exe_dir ] = Some asset_sa);
  Sys.remove asset_sa;
  let sibling_sa = Filename.concat exe_dir "sa" in
  write_file sibling_sa "#!/bin/sh\nexit 0\n";
  Unix.chmod sibling_sa 0o644;
  assert (
    discover [ ("PATH", path_dir) ] [ exe_dir ] = Some sibling_sa);
  assert (
    try
      Unix.access sibling_sa [ Unix.X_OK ];
      true
    with Unix.Unix_error _ -> false);
  assert (
    discover
      [ ("OPENCODE_CLANG_SA_BIN", "/opt/sa"); ("PATH", path_dir) ]
      [ exe_dir ]
    = Some "/opt/sa");
  print_endline "test_clang ok"

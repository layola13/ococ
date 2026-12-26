(* Phase 198: dual-binary packaging preparation -- the
   standalone [duck] binary beside [opencode].

   Before this phase the daemon could only be started as
   [opencode duck serve] and the release stage shipped
   only opencode + sqrequest (red fixture: no
   bin/duck_main.ml, no duck in build.sh stage, no
   sibling preference in spawn).  Now bin/duck_main.ml is
   a thin shell over the same Duck_cli (one semantics),
   auto-spawn prefers a standalone [duck] beside the
   ococ executable and falls back to ococ's own
   [duck serve] only when absent (fallback recorded in
   the daemon log, identify check unchanged), and the
   stage guard (release/stage-guard.sh) requires all
   three binaries and still refuses a bundled sqlite3.

   Synthetic data only.  The standalone-exe checks need
   the binary built first:
     dune build -j 2 bin/duck_main.exe \
       test/test_duck_phase198.exe
     OPENCODE_DUCK_DAEMON=off \
       _build/default/test/test_duck_phase198.exe *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  go 0

let read_file path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  data

let write_file path contents =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc contents)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck198-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let mkdir_p dir =
  let rec go d =
    if d <> "/" && d <> "." && not (Sys.file_exists d) then begin
      go (Filename.dirname d);
      try Unix.mkdir d 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let copy_exe src dst =
  let data = read_file src in
  write_file dst data;
  Unix.chmod dst 0o755

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  let starts =
    [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
    |> List.map (fun dir ->
           if Filename.is_relative dir then
             Filename.concat (Sys.getcwd ()) dir
           else dir)
  in
  List.find_map (fun dir -> up dir 8) starts

let run_capture argv =
  try
    let ic = Unix.open_process_args_in argv.(0) argv in
    let data = In_channel.input_all ic in
    match Unix.close_process_in ic with
    | Unix.WEXITED code -> (code, data)
    | _ -> (-1, data)
  with Unix.Unix_error _ -> (-1, "")

let wait_socket path =
  let deadline = Unix.gettimeofday () +. 5.0 in
  let rec go () =
    if Sys.file_exists path then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Unix.sleepf 0.02;
      go ()
    end
  in
  go ()

(* Self modes for the auto-spawn end-to-end checks: this
   test binary copied into a synthetic stage plays the
   ococ role.  [duck serve ...] is the self-fallback
   shape ococ implements; [--phase198-auto-client] runs
   one thin-client kv roundtrip through auto-spawn. *)
let self_mode () =
  match Array.to_list Sys.argv with
  | _ :: "duck" :: rest -> Some (Duck_cli.run rest)
  | [ _; "--phase198-auto-client"; db_path; key; value ] ->
      Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
      (match Duck_client.call db_path "auto" "kv_set" [ key; value ] with
       | Error e ->
           Printf.printf "client-error %s\n%!" e.Duck_db.message;
           Some 1
       | Ok _ -> (
           match Duck_client.call db_path "auto" "kv_get" [ key ] with
           | Ok [ "1"; got ] when got = value ->
               Printf.printf "client-ok %s\n%!" got;
               Duck_client.disconnect ();
               Some 0
           | Ok payload ->
               Printf.printf "client-bad %s\n%!"
                 (String.concat "," payload);
               Some 1
           | Error e ->
               Printf.printf "client-error %s\n%!" e.Duck_db.message;
               Some 1))
  | _ -> None

let () =
  match self_mode () with
  | Some code -> exit code
  | None -> ()

let () =
  let root = repo_root () in
  check "repo root located" (Option.is_some root);
  let root = Option.value root ~default:"." in
  let at rel = Filename.concat root rel in
  let build_sh = read_file (at "release/build.sh") in
  let guard_sh = read_file (at "release/stage-guard.sh") in
  let install_sh = read_file (at "release/install.sh") in
  let bin_dune = read_file (at "bin/dune") in

  (* ---- packaging shape (source level) ---- *)
  check "bin/duck_main.ml exists (standalone entry)"
    (Sys.file_exists (at "bin/duck_main.ml"));
  check "bin/dune declares public_name duck"
    (contains bin_dune "(public_name duck)"
     && contains bin_dune "(name duck_main)");
  check "build.sh builds and stages duck beside opencode+sqrequest"
    (contains build_sh "bin/duck_main.exe"
     && contains build_sh
          "cp \"$duck_binary\" \"$stage/package/bin/$duck_installed\""
     && contains build_sh "\"duck\": \"./bin/$duck_installed\"");
  check "build.sh runs the stage guard"
    (contains build_sh "stage-guard.sh");
  check "install.sh installs sibling duck (download and local)"
    (contains install_sh "duck_name=\"duck.exe\""
     && contains install_sh "$INSTALL_DIR/$duck_name"
     && contains install_sh "duck_sibling");
  let win_json =
    Json.to_string
      (Release.binary_package_json ~target:"windows-x64"
         ~version:"0.0.0" ~license:"MIT")
  in
  check "release manifest names opencode, duck, sqrequest"
    (contains win_json "./bin/opencode.exe"
     && contains win_json "./bin/duck.exe"
     && contains win_json "./bin/sqrequest.exe"
     && not (contains win_json "sqlite"));

  (* ---- stage guard: positive and negative cases ---- *)
  let stage = tmpdir "stage" in
  let stage_bin = Filename.concat stage "package/bin" in
  mkdir_p stage_bin;
  let guard () =
    run_capture
      [|
        "bash";
        at "release/stage-guard.sh";
        stage;
        "opencode";
        "duck";
        "sqrequest";
      |]
  in
  List.iter
    (fun name ->
      let path = Filename.concat stage_bin name in
      write_file path "#!/bin/sh\nexit 0\n";
      Unix.chmod path 0o755)
    [ "opencode"; "duck"; "sqrequest" ];
  let code, _ = guard () in
  check "stage guard passes complete three-binary stage" (code = 0);
  Unix.unlink (Filename.concat stage_bin "duck");
  let code, _ = guard () in
  check "stage guard fails when duck missing" (code = 1);
  write_file (Filename.concat stage_bin "duck") "not executable";
  Unix.chmod (Filename.concat stage_bin "duck") 0o644;
  let code, _ = guard () in
  check "stage guard fails when duck not executable" (code = 1);
  Unix.chmod (Filename.concat stage_bin "duck") 0o755;
  write_file (Filename.concat stage_bin "sqlite3") "bundled";
  let code, _ = guard () in
  check "stage guard still fails on bundled sqlite3" (code = 1);
  Unix.unlink (Filename.concat stage_bin "sqlite3");
  check "guard script names all four binaries (phase 227)"
    (contains guard_sh "opencode, duck, duck-reader and sqrequest");

  (* ---- exe resolution (unit) ---- *)
  let dir = tmpdir "resolve" in
  let self = Filename.concat dir "opencode" in
  write_file self "self";
  Unix.chmod self 0o755;
  let exe, argv, source =
    Duck_client.resolve_daemon_exe_for ~self ~env_exe:None
  in
  check "no sibling duck: self fallback with duck serve argv"
    (exe = self && argv = [ self; "duck"; "serve" ]
     && source = Duck_client.Self_fallback);
  let sibling = Filename.concat dir Duck_client.standalone_duck_name in
  write_file sibling "duck";
  Unix.chmod sibling 0o644;
  let _, _, source =
    Duck_client.resolve_daemon_exe_for ~self ~env_exe:None
  in
  check "non-executable sibling duck does not count"
    (source = Duck_client.Self_fallback);
  Unix.chmod sibling 0o755;
  let exe, argv, source =
    Duck_client.resolve_daemon_exe_for ~self ~env_exe:None
  in
  check "executable sibling duck preferred, serve argv"
    (exe = sibling && argv = [ sibling; "serve" ]
     && source = Duck_client.Standalone_sibling);
  let exe, argv, source =
    Duck_client.resolve_daemon_exe_for ~self
      ~env_exe:(Some "/opt/custom/daemon")
  in
  check "OPENCODE_DUCK_DAEMON_EXE override wins over sibling"
    (exe = "/opt/custom/daemon"
     && argv = [ "/opt/custom/daemon"; "duck"; "serve" ]
     && source = Duck_client.Env_exe);
  let _, _, source =
    Duck_client.resolve_daemon_exe_for ~self ~env_exe:(Some "")
  in
  check "empty override ignored, sibling still preferred"
    (source = Duck_client.Standalone_sibling);

  (* ---- standalone binary: existence, size, ldd ---- *)
  let duck_exe = at "_build/default/bin/duck_main.exe" in
  let have_exe = Sys.file_exists duck_exe in
  check "standalone duck binary built and executable"
    (have_exe && Duck_client.is_executable_file duck_exe);
  let size =
    if have_exe then (Unix.stat duck_exe).Unix.st_size else 0
  in
  Printf.printf "duck binary size %d bytes\n%!" size;
  check "duck binary size reported, non-trivial" (size > 100_000);
  let ldd_code, ldd_out =
    if Sys.os_type = "Unix" then run_capture [| "ldd"; duck_exe |]
    else (0, "libc")
  in
  Printf.printf "duck ldd:\n%s%!" ldd_out;
  check "duck ldd runs and lists libc (no fragile numbers)"
    (ldd_code = 0 && contains ldd_out "libc");

  if have_exe then begin
    (* ---- standalone serve roundtrip + wrong-db stop ---- *)
    let dir = tmpdir "serve" in
    let duck_copy = Filename.concat dir "duck" in
    copy_exe duck_exe duck_copy;
    let code, out = run_capture [| duck_copy; "--help" |] in
    check "standalone duck --help rc=0 names serve"
      (code = 0 && contains out "duck serve");
    let code, out = run_capture [| duck_copy; "help" |] in
    check "standalone duck help lists shared commands"
      (code = 0 && contains out "integrity-check"
       && contains out "standalone binary");
    let db = Filename.concat dir "synthetic.duck" in
    let sock = db ^ ".sock" in
    let log_fd =
      Unix.openfile (Filename.concat dir "serve.log")
        [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
    in
    let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
    let pid =
      Unix.create_process_env duck_copy
        [| duck_copy; "serve"; db; sock |]
        (Unix.environment ()) devnull log_fd log_fd
    in
    Unix.close devnull;
    Unix.close log_fd;
    check "standalone duck serve creates socket" (wait_socket sock);
    let roundtrip =
      try
        let client = Duck_serve.connect sock in
        Fun.protect
          ~finally:(fun () -> Duck_serve.close_client client)
          (fun () ->
            match Duck_serve.call client "hello" [ "1" ] with
            | Error _ -> false
            | Ok _ -> (
                match
                  Duck_serve.call client "kv_set"
                    [ "phase198"; "standalone-ok" ]
                with
                | Error _ -> false
                | Ok _ -> (
                    match Duck_serve.call client "kv_get" [ "phase198" ] with
                    | Ok [ "1"; "standalone-ok" ] -> true
                    | _ -> false)))
      with Unix.Unix_error _ -> false
    in
    check "thin client kv roundtrip via standalone duck" roundtrip;
    (* Wrong-db stop must refuse and leave the daemon up. *)
    let other_db = Filename.concat dir "other.duck" in
    (* Point the derived socket of other_db at this daemon
       by symlinking, so identify sees a mismatch. *)
    (try Unix.symlink sock (other_db ^ ".sock")
     with Unix.Unix_error _ -> ());
    let wrong_stop =
      match Duck_client.stop_daemon_file other_db with
      | Error _ -> true
      | Ok () -> false
    in
    check "wrong-db stop refused (identify check)" wrong_stop;
    check "daemon still serving after wrong-db stop"
      (Sys.file_exists sock);
    (try Unix.unlink (other_db ^ ".sock") with Unix.Unix_error _ -> ());
    let code, _ = run_capture [| duck_copy; "stop"; db |] in
    check "standalone duck stop rc=0" (code = 0);
    let gone =
      let deadline = Unix.gettimeofday () +. 3.0 in
      let rec go () =
        if not (Sys.file_exists sock) then true
        else if Unix.gettimeofday () >= deadline then false
        else begin
          Unix.sleepf 0.02;
          go ()
        end
      in
      go ()
    in
    check "socket cleaned up after stop" gone;
    (match Unix.waitpid [] pid with
     | _, Unix.WEXITED 0 ->
         check "standalone daemon exited 0" true
     | _ -> check "standalone daemon exited 0" false
     | exception Unix.Unix_error _ ->
         check "standalone daemon exited 0" false);
    (* Persisted value readable embedded (off path). *)
    let persisted =
      match Duck_db.load_classified db with
      | Ok loaded -> (
          match Duck_db.kv_get_classified loaded "phase198" with
          | Ok (Some "standalone-ok") -> true
          | _ -> false)
      | Error _ -> false
    in
    check "standalone-written value persisted in duck file" persisted;

    (* ---- auto-spawn prefers sibling duck (end to end) ---- *)
    let self_exe =
      try Unix.readlink "/proc/self/exe"
      with Unix.Unix_error _ -> Sys.argv.(0)
    in
    let stage2 = tmpdir "auto" in
    let ococ_copy = Filename.concat stage2 "opencode" in
    copy_exe self_exe ococ_copy;
    copy_exe duck_exe
      (Filename.concat stage2 Duck_client.standalone_duck_name);
    let db_path = Filename.concat stage2 "store.db" in
    let code, out =
      run_capture
        [|
          ococ_copy;
          "--phase198-auto-client";
          db_path;
          "auto-key";
          "via-standalone";
        |]
    in
    check "auto client roundtrip with sibling duck present"
      (code = 0 && contains out "client-ok via-standalone");
    let log_path = db_path ^ ".duck.daemon.log" in
    let log = if Sys.file_exists log_path then read_file log_path else "" in
    check "daemon log records standalone duck spawn"
      (contains log "duck daemon: standalone"
       && contains log Duck_client.standalone_duck_name);
    check "auto socket cleaned after client exit"
      (not (Sys.file_exists (db_path ^ ".duck.sock")));

    (* ---- auto-spawn falls back to self, recorded ---- *)
    let stage3 = tmpdir "fallback" in
    let ococ_copy3 = Filename.concat stage3 "opencode" in
    copy_exe self_exe ococ_copy3;
    let db_path3 = Filename.concat stage3 "store.db" in
    let code, out =
      run_capture
        [|
          ococ_copy3;
          "--phase198-auto-client";
          db_path3;
          "auto-key";
          "via-self";
        |]
    in
    check "auto client roundtrip via self fallback"
      (code = 0 && contains out "client-ok via-self");
    let log_path3 = db_path3 ^ ".duck.daemon.log" in
    let log3 =
      if Sys.file_exists log_path3 then read_file log_path3 else ""
    in
    check "daemon log records self fallback explicitly"
      (contains log3 "falling back to self duck serve")
  end;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

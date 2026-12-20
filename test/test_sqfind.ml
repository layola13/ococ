open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("sqfind: " ^ name)

let contains haystack needle =
  let rec go i =
    i + String.length needle <= String.length haystack
    && (String.sub haystack i (String.length needle) = needle
        || go (i + 1))
  in
  go 0

let tmpdir () =
  let dir = Filename.temp_file "sqfind" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  dir

let touch dir name ~exec =
  let path = Filename.concat dir name in
  let oc = open_out path in
  output_string oc "#!/bin/sh\nexit 0\n";
  close_out oc;
  Unix.chmod path (if exec then 0o755 else 0o644);
  path

let () =
  (* exe dir resolution: renamed binary, every invocation shape *)
  let dirs =
    Sqrequest.exe_dirs_of ~proc_exe:(Some "/home/u/occ")
      ~executable_name:"/home/u/occ" ~argv0:"./occ" ~cwd:"/home/u"
      ~path:(Some "/usr/bin:/bin")
  in
  check "relative ./occ" (dirs = [ "/home/u" ]);
  let dirs =
    Sqrequest.exe_dirs_of ~proc_exe:None ~executable_name:"occ"
      ~argv0:"occ" ~cwd:"/tmp/elsewhere"
      ~path:(Some "/usr/bin:/home/u:/bin")
  in
  (* bare name resolves through PATH only if the file is there;
     /home/u/occ does not exist in the test env, so no dir *)
  check "bare occ not on PATH" (dirs = []);
  let home = tmpdir () in
  ignore (touch home "occ" ~exec:true);
  let dirs =
    Sqrequest.exe_dirs_of ~proc_exe:None ~executable_name:"occ"
      ~argv0:"occ" ~cwd:"/tmp/elsewhere"
      ~path:(Some ("/usr/bin:" ^ home ^ ":/bin"))
  in
  check "bare occ via PATH" (dirs = [ home ]);
  let dirs =
    Sqrequest.exe_dirs_of
      ~proc_exe:(Some "/opt/real/opencode (deleted)")
      ~executable_name:"../occ" ~argv0:"../occ" ~cwd:"/home/u/sub"
      ~path:None
  in
  check "proc + relative parent"
    (dirs = [ "/opt/real"; "/home/u" ]);
  (* cloudshell case: sqrequest-linux-x64 next to occ, no +x.
     Discovery chmods and uses it instead of "not found". *)
  let asset = touch home "sqrequest-linux-x64" ~exec:false in
  check "asset not executable yet" (not (Sqrequest.executable asset));
  Unix.putenv "OPENCODE_SQREQUEST" asset;
  check "env nonexec chmodded" (Sqrequest.find () = Some asset);
  check "asset executable now" (Sqrequest.executable asset);
  (* sibling discovery through find_in_dir after chmod *)
  check "sibling found" (Sqrequest.find_in_dir home = Some asset);
  (* missing message names searched paths + chmod hint *)
  let msg =
    Sqrequest.missing_message_of
      ~searched:
        [ "/home/u/sqrequest"; "/home/u/sqrequest-linux-x64" ]
      ~path_dirs:[ "/usr/bin"; "/bin" ]
      ~nonexecutable:[ "/home/u/sqrequest-linux-x64" ]
  in
  check "msg searched path"
    (contains msg "/home/u/sqrequest-linux-x64");
  check "msg PATH dirs" (contains msg "/usr/bin:/bin");
  check "msg chmod hint" (contains msg "chmod +x");
  check "msg not executable" (contains msg "not executable");
  (* find() with nothing anywhere: message lists exe-dir paths *)
  Unix.putenv "OPENCODE_SQREQUEST" "/nonexistent/sqrequest";
  Unix.putenv "PATH" (tmpdir ());
  (match Sqrequest.find () with
   | Some _ -> () (* build tree sibling; cannot assert *)
   | None ->
       let msg = Sqrequest.missing_message () in
       check "msg lists searched" (contains msg "Searched: ");
       check "msg lists asset candidate"
         (contains msg "sqrequest-linux-x64"));
  (* platform suffix ordering: host OS assets first *)
  let names = Sqrequest.candidate_names_for ~os_type:"Unix" in
  check "linux x64 candidate" (List.mem "sqrequest-linux-x64" names);
  check "linux arm64 candidate"
    (List.mem "sqrequest-linux-arm64" names);
  check "bare name first" (List.hd names = "sqrequest");
  let names = Sqrequest.candidate_names_for ~os_type:"Darwin" in
  check "darwin before linux"
    (List.nth names 1 = "sqrequest-darwin-x64");
  let names = Sqrequest.candidate_names_for ~os_type:"Win32" in
  check "windows exe first"
    (List.nth names 1 = "sqrequest-windows-x64.exe");
  (* generic suffix scan: platform names in, sidecars out *)
  check "generic linux"
    (Sqrequest.generic_candidate_name "sqrequest-linux-x64");
  check "generic freebsd"
    (Sqrequest.generic_candidate_name "sqrequest-freebsd-x64");
  check "generic checksum rejected"
    (not
       (Sqrequest.generic_candidate_name
          "sqrequest-linux-x64.sha256"));
  check "generic archive rejected"
    (not (Sqrequest.generic_candidate_name "sqrequest-linux-x64.tgz"));
  (* PATH hit: sqrequest-linux-x64 only on PATH, exe elsewhere *)
  let pathdir = tmpdir () in
  let asset = touch pathdir "sqrequest-linux-x64" ~exec:true in
  Unix.putenv "OPENCODE_SQREQUEST" "";
  Unix.putenv "PATH" pathdir;
  check "PATH suffix hit" (Sqrequest.find_in_path () = Some asset);
  (* bare env name resolves through PATH *)
  Unix.putenv "OPENCODE_SQREQUEST" "sqrequest-linux-x64";
  check "env bare name via PATH" (Sqrequest.find () = Some asset);
  (* same-directory suffix hit without rename *)
  let sidedir = tmpdir () in
  let side = touch sidedir "sqrequest-darwin-arm64" ~exec:true in
  check "sibling darwin suffix" (Sqrequest.find_in_dir sidedir = Some side);
  (* 0.1.148 report: asset downloaded into the directory occ is
     run from (occ itself on PATH/elsewhere) must hit by its
     suffixed name, likewise home bin dirs not on PATH. *)
  let extra =
    Sqrequest.extra_search_dirs_of ~cwd:"/work/proj"
      ~home:(Some "/home/u") ~xdg_config:None ~xdg_cache:None
  in
  check "extra cwd first" (List.hd extra = "/work/proj");
  check "extra local bin"
    (List.mem "/home/u/.local/bin" extra);
  check "extra opencode bin"
    (List.mem "/home/u/.opencode/bin" extra);
  check "extra home" (List.mem "/home/u" extra);
  let cwddir = tmpdir () in
  let cwdasset = touch cwddir "sqrequest-linux-x64" ~exec:false in
  let fakehome = tmpdir () in
  Unix.putenv "OPENCODE_SQREQUEST" "";
  Unix.putenv "PATH" (tmpdir ());
  Unix.putenv "HOME" fakehome;
  let saved_cwd = Sys.getcwd () in
  Sys.chdir cwddir;
  (* exe dir is the build tree; if a sibling sqrequest exists
     there it legitimately wins, so only assert the cwd asset
     when find() reaches the fallback. *)
  (match Sqrequest.find () with
   | Some found when found = cwdasset ->
       check "cwd asset chmodded" (Sqrequest.executable cwdasset)
   | Some _ -> ()
   | None -> failwith "sqfind: cwd suffix asset not found");
  Sys.chdir saved_cwd;
  print_endline "test_sqfind ok"

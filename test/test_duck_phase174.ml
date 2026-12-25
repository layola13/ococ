(* Phase 174: delete sqlite fallback, fourth cut --
   Windows/Android bundled sqlite3.  Inventory of the
   whole tree (excluding _build/.git) found no bundled
   sqlite3 binary anywhere: release/build.sh stages
   only opencode[.exe] + sqrequest[.exe] (+ web/) for
   its 12 linux/darwin/windows targets, there is no
   Android target or packaging at all, install.sh moves
   only opencode + sqrequest, and Deps dropped sqlite3
   in phase 170.  The only packaging-adjacent sqlite3
   reference left is the CI apt install, which feeds
   the explicit --db sqlite test subset (kept), not a
   shipped bundle.  This phase pins that absence and
   adds a stage guard to release/build.sh so a future
   sqlite3/sqlite3.exe landing in the stage (web
   bundle, a stray cp) fails packaging instead of
   silently shipping.  Explicit --db sqlite (main
   subprocess), the native stock-import reader, test
   fixtures and docs history are untouched.
   Synthetic data only; reads repo scripts, runs
   build.sh --list-targets only.

     dune build -j 2 test/test_duck_phase174.exe
     _build/default/test/test_duck_phase174.exe *)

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

let lines_of text = String.split_on_char '\n' text

(* Repo root: nearest ancestor of cwd or of argv[0]'s
   directory carrying both release/build.sh and
   docs/DUCK-DB.md (works from the repo root and from
   _build/default/test under dune runtest). *)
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
  let ic = Unix.open_process_args_in argv.(0) argv in
  let data = In_channel.input_all ic in
  match Unix.close_process_in ic with
  | Unix.WEXITED 0 -> Some data
  | _ -> None

let () =
  let root = repo_root () in
  check "repo root located" (Option.is_some root);
  let root = Option.value root ~default:"." in
  let at rel = Filename.concat root rel in
  let build_sh = read_file (at "release/build.sh") in
  let install_sh = read_file (at "release/install.sh") in
  let ci = read_file (at ".github/workflows/test.yml") in

  (* ---- build.sh: no bundling, guard present ---- *)
  let sqlite_lines =
    List.filter (fun line -> contains line "sqlite3") (lines_of build_sh)
  in
  check "build.sh sqlite3 mentions are guard-only"
    (sqlite_lines <> []
     && List.for_all
          (fun line ->
            contains line "phase 174" || contains line "find \"$stage\""
            || contains line "bundled_sqlite3" || contains line "Error:")
          sqlite_lines);
  check "build.sh stage guard rejects sqlite3 and sqlite3.exe"
    (contains build_sh "-name 'sqlite3'" && contains build_sh "-name 'sqlite3.exe'"
     && contains build_sh "exit 1");
  check "build.sh stages only opencode and sqrequest binaries"
    (contains build_sh "installed_binary=\"$APP.exe\""
     && contains build_sh "sq_installed=\"sqrequest.exe\""
     && contains build_sh
          "cp \"$binary\" \"$stage/package/bin/$installed_binary\""
     && contains build_sh
          "cp \"$sq_binary\" \"$stage/package/bin/$sq_installed\"");
  check "build.sh package.json bin lists opencode and sqrequest only"
    (contains build_sh "\"opencode\": \"./bin/$installed_binary\""
     && contains build_sh "\"sqrequest\": \"./bin/$sq_installed\"");
  check "build.sh windows zip members are the two binaries"
    (contains build_sh
       "zip -X -q \"$OUT_DIR/$archive\" \"$installed_binary\" \"$sq_installed\"");
  check "build.sh has windows targets and no android target"
    (contains build_sh "windows-x64 x86_64-w64-mingw32"
     && contains build_sh "windows-arm64 aarch64-w64-mingw32"
     && not (contains build_sh "android"));

  (* ---- --list-targets, really run ---- *)
  let targets =
    run_capture [| "bash"; at "release/build.sh"; "--list-targets" |]
  in
  check "build.sh --list-targets runs rc=0" (Option.is_some targets);
  let targets = Option.value targets ~default:"" in
  check "list-targets: 12 lines, windows present, no android/sqlite"
    (List.length (List.filter (fun l -> l <> "") (lines_of targets)) = 12
     && contains targets "windows-x64"
     && not (contains targets "android")
     && not (contains targets "sqlite"));

  (* ---- install.sh: moves only the two binaries ---- *)
  check "install.sh never mentions sqlite"
    (not (contains install_sh "sqlite"));
  check "install.sh installs opencode and sibling sqrequest"
    (contains install_sh "sq_name=\"sqrequest.exe\""
     && contains install_sh
          "mv \"$tmp_dir/package/bin/$binary_name\" \"$INSTALL_DIR/$installed_binary\"");

  (* ---- CI: sqlite3 is a test fixture, not a bundle ---- *)
  let ci_sqlite_lines =
    List.filter (fun line -> contains line "sqlite3") (lines_of ci)
  in
  check "CI sqlite3 only on the apt test-fixture line"
    (List.length ci_sqlite_lines = 1
     && contains (List.hd ci_sqlite_lines) "apt-get install");
  check "CI has no windows/android bundling job"
    (contains ci "ubuntu-22.04" && not (contains ci "android")
     && not (contains ci "windows"));

  (* ---- lib surface: manifest, targets, deps ---- *)
  let win_json =
    Json.to_string
      (Release.binary_package_json ~target:"windows-x64" ~version:"0.0.0"
         ~license:"MIT")
  in
  check "windows binary package.json bin is opencode.exe, no sqlite"
    (contains win_json "./bin/opencode.exe" && not (contains win_json "sqlite"));
  check "all_build_targets: 12, win32 present, no android"
    (List.length Release.all_build_targets = 12
     && List.exists
          (fun (t : Release.build_target) -> t.os = "win32")
          Release.all_build_targets
     && not
          (List.exists
             (fun (t : Release.build_target) -> t.os = "android")
             Release.all_build_targets));
  check "deps carry no sqlite3 (phase 170, still)"
    (not
       (List.exists
          (fun (d : Deps.dep) -> d.name = "sqlite3")
          (Deps.required_deps @ Deps.optional_deps)));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

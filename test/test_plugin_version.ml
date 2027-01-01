(* Plugin package VERSION/manifest convention: package.sh
   writes <plugin>/VERSION + manifest.json; the host reader
   Plugin_ocaml.read_version returns the trimmed version and
   None for missing/empty files (older packages). *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("test_plugin_version: " ^ name)

let write path content =
  let channel = open_out_bin path in
  output_string channel content;
  close_out channel

let () =
  let dir =
    let base = Filename.temp_file "ococ-plugin-version" "" in
    Sys.remove base;
    Unix.mkdir base 0o700;
    base
  in
  check "missing VERSION is None"
    (Plugin_ocaml.read_version dir = None);
  write (Filename.concat dir "VERSION") "0.1.205\n";
  check "VERSION read back trimmed"
    (Plugin_ocaml.read_version dir = Some "0.1.205");
  write (Filename.concat dir "VERSION") "  \n";
  check "empty VERSION is None"
    (Plugin_ocaml.read_version dir = None);
  (* plugin list VERSION column: a local plugin directory with
     a VERSION file shows the real package version; without
     one it keeps the original "local" wording. *)
  let local_info =
    {
      Plugin.id = Some "cxu";
      source = Plugin.Local dir;
      features = Plugin.no_features;
      state = Plugin.Active;
    }
  in
  let contains haystack needle =
    let n = String.length needle and h = String.length haystack in
    let rec go i =
      i + n <= h && (String.sub haystack i n = needle || go (i + 1))
    in
    go 0
  in
  check "list shows local without VERSION"
    (contains (Plugin.format_list [ local_info ] []) "local");
  write (Filename.concat dir "VERSION") "0.1.205\n";
  check "list shows VERSION file version"
    (contains (Plugin.format_list [ local_info ] []) "0.1.205");
  (* the five shipped plugins' package.sh must write both
     identity files into the staged package root *)
  let root =
    match Sys.getenv_opt "OCOC_REPO_ROOT" with
    | Some root -> root
    | None -> Sys.getcwd ()
  in
  List.iter
    (fun name ->
      let script =
        Filename.concat root
          (Filename.concat "plugins" (Filename.concat name "package.sh"))
      in
      if Sys.file_exists script then begin
        let channel = open_in_bin script in
        let content =
          really_input_string channel (in_channel_length channel)
        in
        close_in channel;
        let contains needle =
          let n = String.length needle and h = String.length content in
          let rec go i =
            i + n <= h && (String.sub content i n = needle || go (i + 1))
          in
          go 0
        in
        check (name ^ " package.sh writes VERSION")
          (contains ("/" ^ name ^ "/VERSION"));
        check (name ^ " package.sh writes manifest.json")
          (contains ("/" ^ name ^ "/manifest.json"));
        (* platform parameter: windows-x64 packages carry .exe
           entries + manifest platform, default stays linux-x64 *)
        check (name ^ " package.sh platform parameter")
          (contains "PLATFORM=\"${2:-linux-x64}\""
           && contains "windows-x64) EXE=.exe"
           && contains "\"platform\":\"%s\""
           && contains "-plugin-$VERSION-$PLATFORM.tgz")
      end)
    [ "cxu"; "cxu-savmtool"; "swarm"; "savm-safe"; "priten-rule" ];
  (* Win32 entry caliber (mingw packages ship server.exe /
     tui.exe; Windows only launches executables with their
     extension, so an extensionless sibling must not shadow
     the .exe entry, and extensionless-only is not an entry).
     Pinned on Linux through the ~os_type seam. *)
  let plugin_dir =
    let base = Filename.temp_file "ococ-plugin-entry" "" in
    Sys.remove base;
    Unix.mkdir base 0o700;
    base
  in
  let make_executable name =
    let path = Filename.concat plugin_dir name in
    write path "#!/bin/sh\n";
    Unix.chmod path 0o755;
    path
  in
  let server = make_executable "server" in
  let server_exe = make_executable "server.exe" in
  let tui_exe = make_executable "tui.exe" in
  check "Win32 server entry is server.exe, not extensionless"
    (Plugin_ocaml.resolve_entry_for ~os_type:"Win32" plugin_dir
       [ "server"; "index"; "plugin" ]
     = Some server_exe);
  check "Win32 tui entry is tui.exe"
    (Plugin_ocaml.resolve_entry_for ~os_type:"Win32" plugin_dir [ "tui" ]
     = Some tui_exe);
  check "Unix server entry stays extensionless"
    (Plugin_ocaml.resolve_entry_for ~os_type:"Unix" plugin_dir
       [ "server"; "index"; "plugin" ]
     = Some server);
  check "Unix tui entry does not pick tui.exe"
    (Plugin_ocaml.resolve_entry_for ~os_type:"Unix" plugin_dir [ "tui" ]
     = None);
  Sys.remove server_exe;
  check "Win32 extensionless-only server is no entry"
    (Plugin_ocaml.resolve_entry_for ~os_type:"Win32" plugin_dir
       [ "server"; "index"; "plugin" ]
     = None);
  check "Win32 classify .exe is OCaml executable"
    (Plugin_ocaml.classify_for ~os_type:"Win32" tui_exe
     = Plugin_ocaml.Ocaml_executable);
  check "Win32 classify extensionless is Other"
    (Plugin_ocaml.classify_for ~os_type:"Win32" server
     = Plugin_ocaml.Other);
  check "Win32 sibling executable carries .exe"
    (Plugin_ocaml.sibling_executable_for ~os_type:"Win32" plugin_dir
       "frontend"
     = Filename.concat plugin_dir "frontend.exe");
  check "Unix sibling executable extensionless"
    (Plugin_ocaml.sibling_executable_for ~os_type:"Unix" plugin_dir
       "frontend"
     = Filename.concat plugin_dir "frontend");
  (* Windows drive/UNC plugin paths normalize to a spelling
     Win32 can open, never [/C:\...] (0.1.259 windows gate:
     discovered TUI plugins failed to load, slash commands
     showed the install hint). Pinned by spelling so this
     runs on Linux too. *)
  check "normalize windows drive plugin path"
    (Plugin.normalize_path
       "C:\\Users\\runner\\panel-config\\plugin\\cxu"
     = "C:/Users/runner/panel-config/plugin/cxu");
  check "normalize windows drive dotdot"
    (Plugin.normalize_path "C:\\a\\b\\..\\c" = "C:/a/c");
  check "normalize windows drive root"
    (Plugin.normalize_path "C:\\" = "C:/");
  check "normalize UNC plugin path"
    (Plugin.normalize_path "\\\\server\\share\\plugin\\cxu"
     = "//server/share/plugin/cxu");
  check "normalize posix path unchanged caliber"
    (Plugin.normalize_path "/a/b/../c" = "/a/c");
  check "normalize relative path unchanged caliber"
    (Plugin.normalize_path "./a//b" = "a/b");
  print_endline "test_plugin_version: ok"

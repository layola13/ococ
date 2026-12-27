(* Win/mac plugin platform caliber (99842 audit): cxu and
   cxu-savmtool must not open "/dev/null" or "/dev/urandom"
   unguarded, must not hard-code /bin/sh, and POSIX probes
   (df/uname//proc) must degrade on native Windows instead
   of crashing the panel.

   The plugin modules compile against a standalone Json
   (plugins/cxu/build.sh copies lib/json.ml), which cannot
   be copied into test/ without shadowing the wrapped
   library Json for every other test.  So, like
   test_cxuconsole building the plugin, this test compiles
   a driver against the real plugin sources in a temp dir
   and runs it.  Pure Win32 spellings are checked in the
   driver without needing a Windows host. *)

let check name condition =
  if not condition then failwith ("FAIL: " ^ name)

let driver_source = {|let check name condition =
  if not condition then failwith ("FAIL: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let is_windows = Sys.os_type = "Win32"

let () =
  (* ---- devnull spelling, every plugin module ---- *)
  let modules =
    [
      ("cxu_common", Cxu_common.devnull_path_for);
      ("cxu_console", Cxu_console.devnull_path_for);
      ("cxu_git_common", Cxu_git_common.devnull_path_for);
      ("savm_config", Savm_config.devnull_path_for);
    ]
  in
  List.iter
    (fun (name, path_for) ->
      check (name ^ " Win32 NUL") (path_for "Win32" = "NUL");
      check (name ^ " Unix /dev/null")
        (path_for "Unix" = "/dev/null");
      check (name ^ " Cygwin /dev/null")
        (path_for "Cygwin" = "/dev/null"))
    modules;
  check "cxu_common devnull_path is host spelling"
    (Cxu_common.devnull_path
    = Cxu_common.devnull_path_for Sys.os_type);
  (* the host null device really opens both ways *)
  let fd =
    Unix.openfile Cxu_common.devnull_path [ Unix.O_RDONLY ] 0
  in
  Unix.close fd;
  let fd =
    Unix.openfile Cxu_console.devnull_path [ Unix.O_WRONLY ] 0
  in
  Unix.close fd;

  (* ---- shell selection (core platform order) ---- *)
  let find_none _ = None in
  let find_pwsh = function
    | "pwsh" -> Some "C:\\pwsh.exe"
    | "powershell" -> Some "C:\\powershell.exe"
    | _ -> None
  in
  let find_powershell = function
    | "powershell" -> Some "C:\\powershell.exe"
    | _ -> None
  in
  check "win32 pwsh first"
    (Cxu_console.shell_argv_for ~os_type:"Win32"
       ~comspec:(Some "C:\\cmd.exe") ~find:find_pwsh "echo hi"
    = [| "C:\\pwsh.exe"; "-NoProfile"; "-Command"; "echo hi" |]);
  check "win32 powershell next"
    (Cxu_console.shell_argv_for ~os_type:"Win32" ~comspec:None
       ~find:find_powershell "echo hi"
    = [|
        "C:\\powershell.exe"; "-NoProfile"; "-Command"; "echo hi";
      |]);
  check "win32 comspec fallback"
    (Cxu_console.shell_argv_for ~os_type:"Win32"
       ~comspec:(Some "C:\\Windows\\cmd.exe") ~find:find_none
       "echo hi"
    = [| "C:\\Windows\\cmd.exe"; "/C"; "echo hi" |]);
  check "win32 cmd.exe default"
    (Cxu_console.shell_argv_for ~os_type:"Win32" ~comspec:None
       ~find:find_none "echo hi"
    = [| "cmd.exe"; "/C"; "echo hi" |]);
  check "unix /bin/sh"
    (Cxu_console.shell_argv_for ~os_type:"Unix" ~comspec:None
       ~find:find_none "echo hi"
    = [| "/bin/sh"; "-c"; "echo hi" |]);
  check "cygwin /bin/sh"
    (Cxu_console.shell_argv_for ~os_type:"Cygwin" ~comspec:None
       ~find:find_none "echo hi"
    = [| "/bin/sh"; "-c"; "echo hi" |]);

  (* ---- arch spelling ---- *)
  check "arch AMD64"
    (Cxu_console.arch_of_processor_architecture "AMD64" = "x64");
  check "arch ARM64"
    (Cxu_console.arch_of_processor_architecture "ARM64" = "arm64");
  check "arch x86"
    (Cxu_console.arch_of_processor_architecture "x86" = "ia32");

  (* ---- console probes degrade, never crash ---- *)
  check "platform nonempty" (Cxu_console.platform () <> "");
  check "arch nonempty" (Cxu_console.arch () <> "");
  check "uptime nonnegative" (Cxu_console.uptime_sec () >= 0);
  let total, _free, _used, _percent, mount =
    Cxu_console.disk_of (Sys.getcwd ())
  in
  check "disk mount nonempty" (mount <> "");
  if not is_windows then begin
    check "disk total probed via df argv" (total > 0L);
    check "run_capture_argv echo"
      (Cxu_console.run_capture_argv "echo" [ "winmac-ok" ]
      = "winmac-ok");
    check "run_capture shell echo"
      (Cxu_console.run_capture "echo winmac-shell" = "winmac-shell");
    check "run_capture_argv missing prog degrades"
      (Cxu_console.run_capture_argv "cxu-no-such-prog-99842" []
      = "")
  end;

  (* ---- secure random + share roundtrip ---- *)
  let a = Cxu_common.secure_random_bytes 16 in
  let b = Cxu_common.secure_random_bytes 16 in
  check "random bytes length" (String.length a = 16);
  check "random bytes differ" (a <> b);
  let hex = Cxu_common.secure_random_hex 8 in
  check "random hex length" (String.length hex = 16);
  check "share random_bytes length"
    (String.length (Cxu_share_common.random_bytes 12) = 12);
  let provider =
    Json.Object
      [
        ("id", Json.String "winmac-test");
        ("name", Json.String "WinMac");
      ]
  in
  (match
     Cxu_share_common.encrypt_share ~provider ~password:"pw-99842"
   with
  | Error message -> failwith ("FAIL: encrypt_share: " ^ message)
  | Ok text -> (
      check "share prefix"
        (contains text Cxu_share_common.prefix);
      (match
         Cxu_share_common.decrypt_share ~text ~password:"pw-99842"
       with
      | Ok decoded ->
          check "share roundtrip id"
            (Json.find "id" decoded = Some (Json.String "winmac-test"))
      | Error message ->
          failwith ("FAIL: decrypt_share: " ^ message));
      check "share wrong password rejected"
        (match
           Cxu_share_common.decrypt_share ~text
             ~password:"wrong"
         with
        | Error _ -> true
        | Ok _ -> false)));

  (* ---- git untracked diff via null device ---- *)
  if not is_windows then begin
    let dir =
      Filename.concat (Filename.get_temp_dir_name ())
        ("cxu-winmac-git-"
        ^ Cxu_common.secure_random_hex 4)
    in
    Unix.mkdir dir 0o755;
    let run command =
      let code = Sys.command command in
      check ("command ok: " ^ command) (code = 0)
    in
    run ("git init -q " ^ Filename.quote dir);
    let oc = open_out_bin (Filename.concat dir "new.txt") in
    output_string oc "hello-winmac\n";
    close_out oc;
    match Cxu_git_common.read_diff dir (Some "new.txt") false with
    | Ok diff ->
        check "untracked diff has content"
          (contains diff "+hello-winmac");
        check "untracked diff null header"
          (contains diff Cxu_git_common.devnull_path)
    | Error message -> failwith ("FAIL: read_diff: " ^ message)
  end;

  (* ---- source scan: no unguarded POSIX spellings left ---- *)
  if Array.length Sys.argv > 1 then begin
    let root = Sys.argv.(1) in
    let read path =
      let ic = open_in_bin path in
      let text = really_input_string ic (in_channel_length ic) in
      close_in ic;
      text
    in
    let files =
      [
        "plugins/cxu/cxu_common.ml";
        "plugins/cxu/cxu_console.ml";
        "plugins/cxu/cxu_git_common.ml";
        "plugins/cxu/cxu_share_common.ml";
        "plugins/cxu-savmtool/savm_common.ml";
        "plugins/cxu-savmtool/savm_config.ml";
      ]
    in
    List.iter
      (fun rel ->
        let text = read (Filename.concat root rel) in
        check (rel ^ " no unguarded devnull open")
          (not (contains text "Unix.openfile \"/dev/null\""));
        check (rel ^ " no unguarded urandom open")
          (not (contains text "open_in_bin \"/dev/urandom\""));
        check (rel ^ " no hard-coded /bin/sh spawn")
          (not (contains text "Unix.create_process \"/bin/sh\"")))
      files
  end;
  print_endline "winmac-driver: ok"
|}

let () =
  let root =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "dune-project")
        && Sys.file_exists
             (Filename.concat
                (Filename.concat dir "plugins/cxu")
                "cxu_common.ml")
      then dir
      else if depth <= 0 then
        failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let stage =
    Filename.concat (Filename.get_temp_dir_name ())
      ("cxu-winmac-test-" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir stage 0o755 with Unix.Unix_error _ -> ());
  let copy rel =
    let ic = open_in_bin (Filename.concat root rel) in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    let oc =
      open_out_bin
        (Filename.concat stage (Filename.basename rel))
    in
    output_string oc text;
    close_out oc
  in
  List.iter copy
    [
      "lib/json.ml";
      "plugins/cxu/cxu_console.ml";
      "plugins/cxu/cxu_common.ml";
      "plugins/cxu/cxu_share_common.ml";
      "plugins/cxu/cxu_git_common.ml";
      "plugins/cxu-savmtool/savm_config.ml";
    ];
  let oc = open_out_bin (Filename.concat stage "driver.ml") in
  output_string oc driver_source;
  close_out oc;
  let exe = Filename.concat stage "driver" in
  let compile =
    "cd " ^ Filename.quote stage
    ^ " && ocamlopt -thread -o driver unix.cmxa threads.cmxa "
    ^ "str.cmxa json.ml cxu_console.ml cxu_common.ml "
    ^ "cxu_share_common.ml cxu_git_common.ml savm_config.ml "
    ^ "driver.ml"
  in
  check "driver compiles" (Sys.command compile = 0);
  check "driver runs"
    (Sys.command (Filename.quote exe ^ " " ^ Filename.quote root)
    = 0);
  print_endline "test_winmac_plugin_platform: ok"

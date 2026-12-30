(* Unified platform interface (Windows accepted on real hardware
   2026-12-22; this convergence is the Mac/ARM on-ramp).

   Every platform condition in the main program goes through
   here.  Submodules are the implementations that used to be
   scattered top-level modules; the old module names remain as
   one-line aliases ([Spawn] = [Platform.Process], etc.) so
   callers migrate incrementally without a flag day:

     Platform.os / is_windows / is_darwin / is_linux / arch
       identity, incl. the Cygwin distinction (shell/case rules
       treat it as Windows, process/paths treat it as POSIX)
     Platform.Paths     global data/config/cache/state dirs
     Platform.Which     PATH/PATHEXT/bundled-exe discovery
     Platform.Process   spawn/fork_detached/kill/kill_tree,
                        pipe+console-safe select, random_bytes,
                        devnull, sockopt timeout encoding
     Platform.Terminal  raw-mode/console-mode abstraction
     Platform.Shell     shell resolution (pwsh/gitbash/posix)
     Platform.Deps      system-dependency discovery/install
     Platform.Ca        CA anchor policy contract (the actual
                        TLS anchors live in the standalone
                        sqrequest program, Sq_platform.Ca there;
                        it cannot link this library)
     Platform.Git       git executable resolution (macOS shim)
     Platform.Open      default-browser/file opener
     Platform.Clipboard host clipboard write commands

   Linux behaviour is verbatim: every submodule body is the
   previous module body, moved, with identity predicates now
   read from the single [os] value above. *)

type os = Windows | Cygwin | Darwin | Linux | Other_unix

external uname_field : int -> string = "ocaml_uname_field"

external mem_total_kb_stub : unit -> int = "ocaml_platform_mem_total_kb"

(* Total physical memory KiB; None when the OS will not say. *)
let mem_total_kb () =
  match mem_total_kb_stub () with kb when kb > 0 -> Some kb | _ -> None

(* Pure identity decision, testable on any host. *)
let os_of ~os_type ~uname_sysname =
  match os_type with
  | "Win32" -> Windows
  | "Cygwin" -> Cygwin
  | _ -> (
      match uname_sysname with
      | "Darwin" -> Darwin
      | "Linux" -> Linux
      | _ -> Other_unix)

let os_type_string = Sys.os_type

let os = os_of ~os_type:Sys.os_type ~uname_sysname:(uname_field 0)

let is_windows = os = Windows
let is_cygwin = os = Cygwin
let is_darwin = os = Darwin
let is_linux = os = Linux

(* POSIX process/path semantics: everything except native Win32
   (Cygwin forks and uses POSIX paths). *)
let is_posix = not is_windows

(* Windows-shaped filesystem rules (permission policy): native
   Win32 and Cygwin both ignore case. *)
let case_insensitive_fs = is_windows || is_cygwin

(* WSL: a Linux userland on a Windows host; clipboard/browser
   bridges and slow /mnt mounts care, process semantics do not. *)
let is_wsl =
  is_linux
  && (Sys.getenv_opt "WSL_DISTRO_NAME" <> None
      || Sys.getenv_opt "WSL_INTEROP" <> None)

(* Android/Termux: uname still says Linux and the process/path
   semantics are POSIX, so [os] stays Linux; what moves is the
   userland root.  Termux exports PREFIX (its private usr tree)
   and TERMUX_VERSION; there is no /usr, /bin/sh, /etc/ssl or
   writable /tmp outside that tree.  Phone-first: the TUI is
   designed for a small portrait screen plus soft keyboard,
   tablets just get a bigger terminal. *)
let termux_prefix_of getenv =
  match getenv "PREFIX" with
  | Some prefix
    when prefix <> ""
         && (getenv "TERMUX_VERSION" <> None
            || Filename.basename (Filename.dirname prefix) = "files") ->
      Some prefix
  | _ -> None

let termux_prefix = termux_prefix_of Sys.getenv_opt
let is_termux = termux_prefix <> None
let is_android = is_termux || Sys.file_exists "/system/bin/linker64"

(* Real Android vs termux-docker: the container fakes the
   Termux prefix and /system/bin/linker64 (a glibc ld.so stub
   that prints its helper banner and exits), but direct
   execve works there and linker64 rewriting breaks it.
   Real devices have /system/build.prop and an Android
   kernel release string. *)
let is_real_android =
  is_termux
  && (Sys.file_exists "/system/build.prop"
      ||
      let release = String.lowercase_ascii (uname_field 2) in
      let rec contains i =
        i + 7 <= String.length release
        && (String.sub release i 7 = "android" || contains (i + 1))
      in
      contains 0)

(* ---------- Android/Termux unified interface ----------

   All Android host logic lives here and in [Process] below:
   detection (Termux prefix, real device vs termux-docker),
   the linker64 exec rewrite for app-data binaries (SELinux
   W^X), and self re-exec.  Callers use [Android.is_real] /
   [Process.create_process*] / [Process.exec_self] and never
   spell linker64, build.prop or PREFIX themselves.  The
   ELF-shape half (static-pie + PT_PHDR + -z norelro + argv
   entry stub) is build-time: bin/link_flags.ml,
   sqrequest/link_flags.ml, .github/scripts/android-entry.S,
   gated by bench/android_sim_gate.py.  See docs/ANDROID.md. *)
module Android = struct
  let prefix = termux_prefix
  let is_termux = is_termux
  let is_android = is_android
  let is_real = is_real_android
  let linker64 = "/system/bin/linker64"
end

(* process.platform spelling. *)
let node_platform =
  match os with
  | Windows -> "win32"
  | Cygwin -> "cygwin"
  | Darwin -> "darwin"
  | Linux -> "linux"
  | Other_unix -> "unix"

(* process.arch spelling, pure for tests. *)
let arch_of_machine machine =
  match String.lowercase_ascii machine with
  | "x86_64" | "amd64" -> "x64"
  | "aarch64" | "arm64" -> "arm64"
  | "i386" | "i686" | "x86" -> "ia32"
  | other -> other

let arch = arch_of_machine (uname_field 1)

let path_sep = if is_windows then '\\' else '/'
let path_delimiter = if is_windows then ';' else ':'
let exe_suffix = if is_windows then ".exe" else ""
let devnull_path = if is_windows then "NUL" else "/dev/null"
let hosts_file_path =
  if is_windows then
    let root =
      match Sys.getenv_opt "SystemRoot" with
      | Some root -> root
      | None -> (
          match Sys.getenv_opt "windir" with
          | Some root -> root
          | None -> "C:\\Windows")
    in
    Filename.concat
      (Filename.concat (Filename.concat root "System32") "drivers")
      (Filename.concat "etc" "hosts")
  else "/etc/hosts"

(* Diagnostic log hook: Process.kill logging used to call
   Debug_log directly, but Debug_log needs Paths, which would
   cycle.  Debug_log registers itself here at startup; before
   that (and in tests that never link it) logging is a no-op,
   exactly as Debug_log with the log disabled. *)
let log_hook : (string -> unit) ref = ref (fun _ -> ())
let set_log_hook hook = log_hook := hook
let logf fmt = Printf.ksprintf (fun line -> !log_hook line) fmt

module Ca = struct
  (* Anchor policy contract shared with sqrequest: explicit env
     file wins, then the OS store/bundle.  Windows has no
     /etc/ssl bundle, so sqrequest enumerates the crypt32 ROOT
     store; macOS ships /etc/ssl/cert.pem; Linux bundles vary. *)
  type source = Env_file of string | System_store | Bundle of string list

  let env_vars = [ "SQREQUEST_CA_FILE"; "SSL_CERT_FILE" ]

  let bundle_candidates_for = function
    | Windows -> []
    | Darwin -> [ "/etc/ssl/cert.pem" ]
    | Linux | Cygwin | Other_unix ->
        [
          "/etc/ssl/certs/ca-certificates.crt";
          "/etc/pki/tls/certs/ca-bundle.crt";
          "/etc/ssl/cert.pem";
        ]

  let source_for os getenv =
    match
      List.find_map
        (fun var ->
          match getenv var with
          | Some path when path <> "" -> Some path
          | _ -> None)
        env_vars
    with
    | Some path -> Env_file path
    | None -> (
        (* Termux ca-certificates bundle lives under PREFIX;
           Android has no /etc/ssl bundle to fall back to. *)
        let termux_candidates =
          match termux_prefix_of getenv with
          | Some prefix -> [ prefix ^ "/etc/tls/cert.pem" ]
          | None -> []
        in
        match termux_candidates @ bundle_candidates_for os with
        | [] -> System_store
        | candidates -> Bundle candidates)

  let source () = source_for os Sys.getenv_opt
end


module Paths = struct
(* Global paths mirror opencode packages/util/src/global.ts and
   global-roots.ts, and the [debug paths] output order.

   The record shape, field order, and override variables
   (OPENCODE_TEST_HOME, OPENCODE_CONFIG_DIR, OPENCODE_DB, the
   XDG variables) are the same on every platform; only the
   default roots move.
   POSIX keeps the XDG layout under [$HOME]. Win32 (native
   Windows, [Sys.os_type = "Win32"]; Cygwin keeps the POSIX
   layout, as its home and paths are POSIX-shaped) resolves
   home from [USERPROFILE] like Node [os.homedir()], config
   under [%APPDATA%] (roaming) and data/cache/state under
   [%LOCALAPPDATA%], joined with backslashes like
   [path.win32.join]. An explicitly set XDG_* variable still
   wins over the APPDATA/LOCALAPPDATA defaults, so a Windows
   user who already has an XDG layout keeps it. *)

type t = {
  home : string;
  data : string;
  cache : string;
  config : string;
  state : string;
  tmp : string;
  bin : string;
  log : string;
  repos : string;
  db : string;
}

let is_win32 os_type = os_type = "Win32"

let join dir name =
  if dir = "" then name
  else if dir.[String.length dir - 1] = '/' then dir ^ name
  else dir ^ "/" ^ name

(* path.win32.join for the appended segment: a root already
   ending in either separator takes the name directly. *)
let join_win32 dir name =
  if dir = "" then name
  else
    let last = dir.[String.length dir - 1] in
    if last = '\\' || last = '/' then dir ^ name else dir ^ "\\" ^ name

let join_for ~win32 dir name =
  if win32 then join_win32 dir name else join dir name

let join_all dir parts = List.fold_left join dir parts

let join_all_for ~win32 dir parts =
  List.fold_left (join_for ~win32) dir parts

(* JavaScript [process.env.X || fallback]: empty string falls back. *)
let env_or env name fallback =
  match env name with Some value when value <> "" -> value | _ -> fallback

(* Node path.resolve(data, filename): an absolute filename wins,
   a relative one resolves against [data], and a relative [data]
   resolves against the cwd; "." and ".." segments collapse.
   OPENCODE_DB uses [??] in the original, so an empty value is
   kept and resolves to the data directory itself. *)
let resolve_path base name =
  let path =
    if String.length name > 0 && name.[0] = '/' then name
    else if String.length base > 0 && base.[0] = '/' then join base name
    else join (join (Sys.getcwd ()) base) name
  in
  let parts = String.split_on_char '/' path in
  let rec go acc = function
    | [] -> List.rev acc
    | "" :: rest | "." :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with _ :: tail -> go tail rest | [] -> go [] rest)
    | part :: rest -> go (part :: acc) rest
  in
  "/" ^ String.concat "/" (go [] parts)

(* path.win32.resolve(data, filename): drive-absolute
   ([C:\...] / [C:/...]) and UNC ([\\server\share\...])
   filenames win, a root-relative filename ([\...]) keeps the
   base drive/share, a drive-relative filename ([C:foo]) joins
   the base when the drive matches and otherwise resolves
   against that drive's root (Node would use the per-drive
   cwd, which this process does not track), and a relative
   filename resolves against [data] (itself against the cwd
   when relative). "." and ".." collapse without escaping the
   drive/share root; the result is backslash-joined. *)
let resolve_path_win32 base name =
  let is_sep c = c = '\\' || c = '/' in
  let is_drive_letter c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  in
  let split_segments path =
    String.split_on_char '\\' path
    |> List.concat_map (String.split_on_char '/')
  in
  (* (root prefix, remaining segments) for an absolute or
     root-relative path, [None] for a relative one. The prefix
     ends in a separator for drive/UNC roots. *)
  let absolute_parts path =
    let len = String.length path in
    if len >= 2 && is_sep path.[0] && is_sep path.[1] then
      match
        List.filter (fun part -> part <> "") (split_segments path)
      with
      | server :: share :: rest -> Some ("\\\\" ^ server ^ "\\" ^ share ^ "\\", rest)
      | _ -> Some ("\\\\", [])
    else if
      len >= 3 && is_drive_letter path.[0] && path.[1] = ':' && is_sep path.[2]
    then
      Some
        ( String.make 1 path.[0] ^ ":\\",
          split_segments (String.sub path 3 (len - 3)) )
    else if len >= 1 && is_sep path.[0] then
      (* Root-relative: keep the base root, resolved below by
         the caller passing [base]'s prefix. *)
      Some ("", split_segments path)
    else None
  in
  let base_prefix, base_segments =
    match absolute_parts base with
    | Some ("", segments) -> ("\\", segments)
    | Some parts -> parts
    | None -> (
        match absolute_parts (Sys.getcwd ()) with
        | Some ("", segments) -> ("\\", segments @ split_segments base)
        | Some (prefix, segments) ->
            (prefix, segments @ split_segments base)
        | None -> ("\\", split_segments base))
  in
  let prefix, segments =
    match absolute_parts name with
    | Some ("", segments) -> (base_prefix, segments)
    | Some parts -> parts
    | None ->
        let len = String.length name in
        if len >= 2 && is_drive_letter name.[0] && name.[1] = ':' then
          let drive = String.make 1 name.[0] in
          let rest = String.sub name 2 (len - 2) in
          if
            String.length base_prefix >= 2
            && String.lowercase_ascii (String.sub base_prefix 0 1)
               = String.lowercase_ascii drive
          then (base_prefix, base_segments @ split_segments rest)
          else (drive ^ ":\\", split_segments rest)
        else (base_prefix, base_segments @ split_segments name)
  in
  let rec go acc = function
    | [] -> List.rev acc
    | "" :: rest | "." :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with _ :: tail -> go tail rest | [] -> go [] rest)
    | part :: rest -> go (part :: acc) rest
  in
  prefix ^ String.concat "\\" (go [] segments)

let resolve_path_for ~win32 base name =
  if win32 then resolve_path_win32 base name else resolve_path base name

let database_path_for ~win32 env data =
  let filename =
    match env "OPENCODE_DB" with Some value -> value | None -> "opencode.db"
  in
  if filename = ":memory:" then filename
  else resolve_path_for ~win32 data filename

let database_path env data = database_path_for ~win32:false env data

(* os.homedir(): $HOME when set and non-empty, else the passwd
   entry for the current uid. On win32 Node reads USERPROFILE,
   then HOMEDRIVE+HOMEPATH; HOME is kept as a last env fallback
   (git-bash style shells set it) and the passwd lookup is
   skipped, as there is no uid entry to consult. *)
let os_home_for ~win32 env =
  if win32 then
    match env "USERPROFILE" with
    | Some value when value <> "" -> value
    | _ -> (
        match (env "HOMEDRIVE", env "HOMEPATH") with
        | Some drive, Some path when drive <> "" && path <> "" ->
            drive ^ path
        | _ -> (
            match env "HOME" with
            | Some value when value <> "" -> value
            | _ -> ""))
  else
    match env "HOME" with
    | Some value when value <> "" -> value
    | _ -> (
        try (Unix.getpwuid (Unix.getuid ())).Unix.pw_dir
        with Not_found | Unix.Unix_error _ -> "")

let os_home env = os_home_for ~win32:(is_windows) env

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "/" || path = "." then ()
    else if Sys.file_exists path then ()
    else begin
      let parent = Filename.dirname path in
      (* A drive/UNC root is its own parent on win32. *)
      if parent <> path then go parent;
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

(* Global.acquire in the original creates every global directory
   before any command runs (even --help/--version). *)
let ensure_directories paths =
  List.iter mkdir_p
    [ paths.data; paths.config; paths.state; paths.log; paths.bin;
      paths.repos; paths.tmp ]

let of_env_for ~os_type env =
  let win32 = is_win32 os_type in
  let os_home = os_home_for ~win32 env in
  (* OPENCODE_TEST_HOME only overrides the reported home
     (global.ts Path.home); the roots still resolve from
     os.homedir(). *)
  let home =
    match env "OPENCODE_TEST_HOME" with Some value -> value | None -> os_home
  in
  let root_home = os_home in
  let data, cache, config_root, state, tmp =
    if win32 then begin
      (* %APPDATA% is the roaming root (config), %LOCALAPPDATA%
         the local root (data, with cache/state nested under
         the app directory so the three do not collide).
         Defaults follow the standard profile layout when the
         variables are unset. *)
      let roaming =
        env_or env "APPDATA"
          (join_all_for ~win32 root_home [ "AppData"; "Roaming" ])
      in
      let local =
        env_or env "LOCALAPPDATA"
          (join_all_for ~win32 root_home [ "AppData"; "Local" ])
      in
      let data =
        join_for ~win32
          (env_or env "XDG_DATA_HOME" local)
          "opencode"
      in
      let cache =
        match env "XDG_CACHE_HOME" with
        | Some value when value <> "" -> join_for ~win32 value "opencode"
        | _ -> join_all_for ~win32 local [ "opencode"; "cache" ]
      in
      let config_root =
        join_for ~win32
          (env_or env "XDG_CONFIG_HOME" roaming)
          "opencode"
      in
      let state =
        match env "XDG_STATE_HOME" with
        | Some value when value <> "" -> join_for ~win32 value "opencode"
        | _ -> join_all_for ~win32 local [ "opencode"; "state" ]
      in
      (* os.tmpdir() on win32: TMP, then TEMP. TMPDIR is kept
         after them so an explicit POSIX-style override still
         works, ahead of the profile Temp default. *)
      let tmp_base =
        env_or env "TMP"
          (env_or env "TEMP"
             (env_or env "TMPDIR" (join_for ~win32 local "Temp")))
      in
      (data, cache, config_root, state, join_for ~win32 tmp_base "opencode")
    end
    else begin
      let data =
        join
          (env_or env "XDG_DATA_HOME"
             (join_all root_home [ ".local"; "share" ]))
          "opencode"
      in
      let cache =
        join (env_or env "XDG_CACHE_HOME" (join root_home ".cache"))
          "opencode"
      in
      let config_root =
        join (env_or env "XDG_CONFIG_HOME" (join root_home ".config"))
          "opencode"
      in
      let state =
        join
          (env_or env "XDG_STATE_HOME"
             (join_all root_home [ ".local"; "state" ]))
          "opencode"
      in
      let tmp = join (env_or env "TMPDIR" "/tmp") "opencode" in
      (data, cache, config_root, state, tmp)
    end
  in
  (* cli/index.ts passes OPENCODE_CONFIG_DIR only when truthy,
     so an empty value falls back to the config root. *)
  let config =
    match env "OPENCODE_CONFIG_DIR" with
    | Some value when value <> "" -> value
    | _ -> config_root
  in
  {
    home;
    data;
    cache;
    config;
    state;
    tmp;
    bin = join_for ~win32 cache "bin";
    log = join_for ~win32 data "log";
    repos = join_for ~win32 data "repos";
    db = database_path_for ~win32 env data;
  }

let of_env env = of_env_for ~os_type:os_type_string env

let current () = of_env Sys.getenv_opt

(* Same order as [opencode debug paths]. *)
let entries paths =
  [
    ("home", paths.home);
    ("data", paths.data);
    ("cache", paths.cache);
    ("config", paths.config);
    ("state", paths.state);
    ("tmp", paths.tmp);
    ("bin", paths.bin);
    ("log", paths.log);
    ("repos", paths.repos);
    ("db", paths.db);
  ]

let names =
  [ "db"; "home"; "data"; "config"; "cache"; "state"; "tmp"; "bin"; "log";
    "repos" ]

let get paths name = List.assoc_opt name (entries paths)

(* global.ts acquire: data/config/state/log/bin/repos/tmp are
   created recursively on every CLI start (even --help). *)
let ensure_dirs paths =
  let rec mkdir_p dir =
    if dir <> "" && dir <> "." && dir <> "/" then begin
      if not (Sys.file_exists dir) then begin
        let parent = Filename.dirname dir in
        if parent <> dir then mkdir_p parent;
        try Unix.mkdir dir 0o755
        with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
      end
    end
  in
  List.iter
    (fun dir -> try mkdir_p dir with _ -> ())
    [ paths.data; paths.config; paths.state; paths.log; paths.bin;
      paths.repos; paths.tmp ]

end

module Which = struct
(* util/which.ts (read as plain text): PATH search with the global
   bin directory appended, Windows Path/PathExt casing fallbacks and
   PATHEXT extensions, and the Microsoft Store app-execution-alias
   fallback (WindowsApps\pwsh.exe is a reparse point whose stat
   rejects with EACCES, so a plain stat-based search skips the
   Store PowerShell 7; the original checks lstat-is-symlink). *)

(* Pure shape of which.ts isAppExecutionAlias, testable on Linux. *)
let app_execution_alias_kind ~os_type kind =
  os_type = "Win32" && kind = Unix.S_LNK

let is_app_execution_alias file =
  is_windows
  &&
  try
    app_execution_alias_kind ~os_type:os_type_string
      (Unix.lstat file).Unix.st_kind
  with Unix.Unix_error _ -> false

let is_executable path =
  try
    let stat = Unix.stat path in
    stat.Unix.st_kind = Unix.S_REG
    && (is_windows
        ||
        (Unix.access path [ Unix.X_OK ];
         true))
  with Unix.Unix_error _ -> is_app_execution_alias path

let which ?env ?bin cmd =
  let getenv name =
    match env with
    | Some env -> List.assoc_opt name env
    | None -> Sys.getenv_opt name
  in
  let base =
    match getenv "PATH" with
    | Some path -> path
    | None -> (
        match getenv "Path" with
        | Some path -> path
        | None -> (
            match Sys.getenv_opt "PATH" with
            | Some path -> path
            | None -> Option.value (Sys.getenv_opt "Path") ~default:""))
  in
  let separator = if is_windows then ';' else ':' in
  let directories =
    String.split_on_char separator base
    @ (match bin with Some bin when bin <> "" -> [ bin ] | _ -> [])
    (* Bundled dependencies ship next to the executable in the
       Windows zip (sqlite3.exe/zstd.exe) and the macOS tarball;
       CreateProcess also searches the executable directory on
       Windows, so discovery must too or the deps gate reports
       them missing on a clean machine.  Linux keeps PATH+bin
       only (system deps, never bundled). *)
    @
    if is_windows || is_darwin || is_termux then
      [ Filename.dirname Sys.executable_name ]
    else []
  in
  let extensions =
    if not is_windows then [ "" ]
    else
      let pathext =
        match getenv "PATHEXT" with
        | Some value when value <> "" -> value
        | _ -> ".COM;.EXE;.BAT;.CMD"
      in
      "" :: (String.split_on_char ';' pathext
             |> List.map String.lowercase_ascii)
  in
  let has_separator =
    String.contains cmd '/' || (is_windows && String.contains cmd '\\')
  in
  if has_separator then
    extensions
    |> List.find_map (fun ext ->
           let candidate = cmd ^ ext in
           if is_executable candidate then Some candidate else None)
  else
    directories
    |> List.find_map (fun directory ->
           let directory = if directory = "" then "." else directory in
           extensions
           |> List.find_map (fun ext ->
                  let candidate =
                    Filename.concat directory (cmd ^ ext)
                  in
                  if is_executable candidate then Some candidate
                  else None))

end

module Process = struct
(* Platform process spawning (Windows stage 2).

   [Unix.fork] does not exist on Windows (mingw OCaml raises
   [Failure "Unix.fork not implemented"]), so every fork+exec site
   goes through [spawn] instead:

   - Unix: the exact historical fork+dup2+exec shape (setsid,
     chdir, exec failure exits 127 in the child), so Linux/macOS
     behaviour is unchanged.
   - Windows: [Unix.create_process_env] (CreateProcess).  There is
     no setsid (ignored), no per-child cwd in the OCaml API (the
     parent chdirs under a lock for the duration of the spawn --
     the window is one CreateProcess call), and an exec failure
     raises [Unix.Unix_error] in the parent instead of exiting
     127 in the child; callers that need the 127 shape catch it.

   Pipe/console readiness: [Unix.select] on Windows only works
   on sockets, never on pipes or the console.  [select] below is
   the pipe-safe replacement for the transport/sqlite paths and
   the console-safe replacement for TUI stdin (stage 3): on Unix
   it is [Unix.select] verbatim; on Windows pipe fds are polled
   with PeekNamedPipe and console fds with PeekConsoleInput
   (spawn_stubs.c) in short slices while socket fds go through
   [Unix.select] with a zero timeout per slice.  Regular files
   and character devices (NUL) are always readable, as POSIX
   select reports them. *)

let is_windows = is_windows
let devnull_path = devnull_path

let open_devnull ?(perm = 0o666) flags = Unix.openfile devnull_path flags perm

(* Credential prompts must never reach the TUI: git reads
   usernames/passwords from /dev/tty directly, bypassing a
   devnull stdin, and writes the prompt over the composer
   while the TUI raw-mode reader eats the answer (user
   2026-12-30 screenshot: Username for https://github.com
   stuck in the composer).  Every captured/non-interactive
   subprocess gets these forced, so a missing credential is
   an explicit error (terminal prompts disabled) the model
   or user can act on, never a hidden interactive prompt. *)
let credential_prompt_env =
  [ ("GIT_TERMINAL_PROMPT", "0"); ("GCM_INTERACTIVE", "never") ]

let noninteractive_env env =
  let forced = List.map fst credential_prompt_env in
  let kept =
    Array.to_list env
    |> List.filter (fun entry ->
           match String.index_opt entry '=' with
           | Some i -> not (List.mem (String.sub entry 0 i) forced)
           | None -> true)
  in
  Array.of_list
    (kept @ List.map (fun (k, v) -> k ^ "=" ^ v) credential_prompt_env)

(* CSPRNG bytes: BCryptGenRandom on Windows (no /dev/urandom
   there -- opening it crashed bare startup on real hardware),
   /dev/urandom read loop on POSIX.  Raises Failure on error. *)
external random_bytes : int -> bytes = "caml_spawn_random_bytes"

external fd_is_pipe : Unix.file_descr -> bool = "caml_spawn_fd_is_pipe"

(* 0 other/socket, 1 pipe, 2 console, 3 always-ready (disk/char) *)
external fd_kind : Unix.file_descr -> int = "caml_spawn_fd_kind"

external pipe_available : Unix.file_descr -> bool
  = "caml_spawn_pipe_available"

external console_available : Unix.file_descr -> bool
  = "caml_spawn_console_available"

(* 0 none, 1 byte records, 2 non-byte records discarded
   (resize wake, surfaced as select exceptional).  Discarding
   drains the whole non-byte head of the queue (capped in the
   stub), so a key queued behind focus/resize/key-up records
   accumulated while the window was unfocused is readable in
   the same call instead of after repeated 64-record batches. *)
external console_event_kind : Unix.file_descr -> int
  = "caml_spawn_console_event_kind"

(* True once after a discarded console FOCUS_EVENT_RECORD
   reported focus-in (legacy conhost shape; VT terminals send
   CSI I for mode 1004 instead).  The TUI re-asserts its
   console/VT modes on it.  Always false on POSIX. *)
external console_take_focus_in : unit -> bool
  = "caml_spawn_console_take_focus_in"

(* Windows existence probe (OpenProcess + zero-timeout wait in
   spawn_stubs.c); see the kill section below for why the POSIX
   [Unix.kill pid 0] shape cannot be used there. *)
external process_alive : int -> bool = "caml_spawn_process_alive"

(* Real Windows pid for a Spawn.spawn pid (which is the process
   HANDLE value on Win32, kept so Unix.waitpid works), 0 when
   the value is not a process handle (external real pid), and
   the identity on Unix. *)
external real_pid : int -> int = "caml_spawn_real_pid"

let cwd_mutex = Mutex.create ()

let with_cwd ?(optional = false) cwd f =
  match cwd with
  | None -> f ()
  | Some dir ->
      Mutex.lock cwd_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock cwd_mutex)
        (fun () ->
          let old = Sys.getcwd () in
          match Unix.chdir dir with
          | () ->
              Fun.protect
                ~finally:(fun () -> try Unix.chdir old with _ -> ())
                f
          | exception Unix.Unix_error (error, _, _) ->
              if optional then f ()
              else raise (Unix.Unix_error (error, "chdir", dir)))

(* Termux (Play build) exec rewrite: Android 10+ SELinux
   forbids execve of files in the app data directory
   (targetSdk >= 29, W^X); termux-exec normally rewrites
   execs to /system/bin/linker64 <elf> through an LD_PRELOAD
   intercept, but our musl process has no such preload (the
   launcher unsets it -- a bionic .so cannot load into musl),
   so a direct execve of sqrequest/sqlite3/sh from here is
   denied.  Rewrite spawns of app-data files to linker64
   explicitly:
   - static-pie ELF (no PT_INTERP; our bundled musl
     binaries): linker64 <elf> args, LD_PRELOAD and
     LD_LIBRARY_PATH stripped (bionic preload poisons musl).
   - bionic ELF (PT_INTERP /system/bin/linker64; Termux
     packages like sh/git): linker64 <elf> args, with
     LD_PRELOAD=$PREFIX/lib/libtermux-exec.so ensured so
     their own children and shebangs keep working.
   - script (#!): linker64 <interpreter> [shebang arg]
     <script> args, /bin and /usr/bin interpreters mapped
     into the Termux prefix, bionic env as above.
   System binaries (/system/...) and anything outside the
   app data tree exec directly as before. *)
let termux_linker64 = "/system/bin/linker64"

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let read_file_prefix path max_len =
  try
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () ->
        let buf = Bytes.create max_len in
        let n = input ic buf 0 max_len in
        Bytes.sub_string buf 0 n)
  with _ -> ""

(* [Some interp] for a dynamic ELF, [None] for a static ELF
   or a non-ELF file. *)
let elf_interp path =
  let head = read_file_prefix path 4096 in
  let len = String.length head in
  if len < 64 || String.sub head 0 4 <> "\x7fELF" || head.[4] <> '\x02'
  then None
  else
    let u16 off =
      Char.code head.[off] lor (Char.code head.[off + 1] lsl 8)
    in
    let u32 off =
      Char.code head.[off]
      lor (Char.code head.[off + 1] lsl 8)
      lor (Char.code head.[off + 2] lsl 16)
      lor (Char.code head.[off + 3] lsl 24)
    in
    let u64 off =
      let lo = u32 off and hi = u32 (off + 4) in
      lo + (hi lsl 32)
    in
    let phoff = u64 32 in
    let phentsize = u16 54 in
    let phnum = u16 56 in
    let rec scan i =
      if i >= phnum then None
      else
        let off = phoff + (i * phentsize) in
        if off + 56 > len then None
        else if u32 off = 3 (* PT_INTERP *) then
          let str_off = u64 (off + 8) in
          let str_len = u64 (off + 32) in
          if str_off + str_len > len then None
          else
            let raw = String.sub head str_off str_len in
            let raw =
              match String.index_opt raw '\x00' with
              | Some z -> String.sub raw 0 z
              | None -> raw
            in
            Some raw
        else scan (i + 1)
    in
    scan 0

let env_set env key value =
  let prefix = key ^ "=" in
  let kept =
    Array.to_list env
    |> List.filter (fun entry -> not (starts_with prefix entry))
  in
  Array.of_list (kept @ [ prefix ^ value ])

let env_unset env keys =
  Array.to_list env
  |> List.filter (fun entry ->
         not
           (List.exists
              (fun key -> starts_with (key ^ "=") entry)
              keys))
  |> Array.of_list

let termux_exec_plan ~prefix ~prog ~argv ~env =
  let env_array =
    Option.value env ~default:(Unix.environment ())
  in
  let env_list =
    Array.to_list env_array
    |> List.filter_map (fun entry ->
           match String.index_opt entry '=' with
           | Some i ->
               Some
                 ( String.sub entry 0 i,
                   String.sub entry (i + 1)
                     (String.length entry - i - 1) )
           | None -> None)
  in
  let resolved =
    if String.contains prog '/' then
      if Filename.is_relative prog then
        Some (Filename.concat (Sys.getcwd ()) prog)
      else Some prog
    else Which.which ~env:env_list prog
  in
  match resolved with
  | None -> (prog, argv, env)
  | Some path ->
      let in_app_data =
        starts_with prefix path
        || starts_with "/data/data/" path
        || starts_with "/data/user/" path
      in
      if not in_app_data then (prog, argv, env)
      else
        let rest =
          if Array.length argv > 1 then
            Array.sub argv 1 (Array.length argv - 1)
          else [||]
        in
        let bionic_env () =
          let preload = prefix ^ "/lib/libtermux-exec.so" in
          if Sys.file_exists preload then
            let current =
              List.assoc_opt "LD_PRELOAD" env_list
              |> Option.value ~default:""
            in
            if starts_with preload current
               || String.split_on_char ':' current
                  |> List.mem preload
            then Some env_array
            else
              Some
                (env_set env_array "LD_PRELOAD"
                   (if current = "" then preload
                    else preload ^ ":" ^ current))
          else Some env_array
        in
        let head = read_file_prefix path 256 in
        if String.length head >= 2 && String.sub head 0 2 = "#!" then
          (* Script: parse the shebang interpreter. *)
          let line =
            match String.index_opt head '\n' with
            | Some i -> String.sub head 2 (i - 2)
            | None -> String.sub head 2 (String.length head - 2)
          in
          let parts =
            String.split_on_char ' ' (String.trim line)
            |> List.filter (fun part -> part <> "")
          in
          match parts with
          | [] -> (prog, argv, env)
          | interp :: shebang_args ->
              let interp =
                if starts_with "/bin/" interp
                   || starts_with "/usr/bin/" interp
                then prefix ^ "/bin/" ^ Filename.basename interp
                else interp
              in
              ( termux_linker64,
                Array.concat
                  [
                    [| termux_linker64; interp |];
                    Array.of_list shebang_args;
                    [| path |];
                    rest;
                  ],
                bionic_env () )
        else if String.length head >= 4
                && String.sub head 0 4 = "\x7fELF"
        then
          match elf_interp path with
          | Some _ ->
              (* Bionic dynamic ELF. *)
              ( termux_linker64,
                Array.concat [ [| termux_linker64; path |]; rest ],
                bionic_env () )
          | None ->
              (* Static-pie (musl) ELF: strip bionic preload. *)
              ( termux_linker64,
                Array.concat [ [| termux_linker64; path |]; rest ],
                Some
                  (env_unset env_array
                     [ "LD_PRELOAD"; "LD_LIBRARY_PATH" ]) )
        else (prog, argv, env)

let spawn ?env ?cwd ?(cwd_optional = false) ?(setsid = false)
    ?(search_path = true) ?exec_fail_message ~prog ~argv ~stdin ~stdout
    ~stderr () =
  (match Sys.getenv_opt "OCC_SPAWN_DEBUG" with
   | Some _ ->
       Printf.eprintf
         "[spawn-debug] prog=%s termux=%b real_android=%b prefix=%s\n%!"
         prog is_termux is_real_android
         (Option.value termux_prefix ~default:"-")
   | None -> ());
  let prog, argv, env, search_path =
    match termux_prefix with
    | Some prefix
      when (not is_windows) && is_real_android
           && Sys.file_exists termux_linker64 ->
        let prog, argv, env =
          termux_exec_plan ~prefix ~prog ~argv ~env
        in
        if prog = termux_linker64 then (prog, argv, env, false)
        else (prog, argv, env, search_path)
    | _ -> (prog, argv, env, search_path)
  in
  if is_windows then
    with_cwd ~optional:cwd_optional cwd (fun () ->
        Unix.create_process_env prog argv
          (Option.value env ~default:(Unix.environment ()))
          stdin stdout stderr)
  else
    match Unix.fork () with
    | 0 ->
        (try
           if setsid then ignore (Unix.setsid ());
           (match cwd with
            | None -> ()
            | Some dir -> (
                try Unix.chdir dir
                with Unix.Unix_error _ ->
                  if not cwd_optional then Unix._exit 127));
           Unix.dup2 stdin Unix.stdin;
           Unix.dup2 stdout Unix.stdout;
           Unix.dup2 stderr Unix.stderr;
           (match (env, search_path) with
            | Some env, true -> Unix.execvpe prog argv env
            | Some env, false -> Unix.execve prog argv env
            | None, true -> Unix.execvp prog argv
            | None, false -> Unix.execv prog argv)
         with exn ->
           (* Report on the child's stderr (often a pipe the
              parent reads) so exec failure is not a bare EOF. *)
           (match exec_fail_message with
            | Some make -> (
                try
                  let message = make exn ^ "\n" in
                  ignore
                    (Unix.write Unix.stderr
                       (Bytes.unsafe_of_string message)
                       0 (String.length message))
                with _ -> ())
            | None -> ()));
        Unix._exit 127
    | pid -> pid

(* Double-fork detached work (migration): Unix keeps the exact
   double-fork; Windows has no fork, so the work runs on a thread
   in-process.  The work must therefore be self-contained and
   must not call [exit]. *)
let fork_detached f =
  if is_windows then ignore (Thread.create f ())
  else
    match Unix.fork () with
    | 0 -> (
        (match Unix.fork () with
         | 0 -> (try f () with _ -> ())
         | _pid -> ()
         | exception Unix.Unix_error _ -> ());
        Unix._exit 0)
    | pid -> (try ignore (Unix.waitpid [] pid) with _ -> ())
    | exception Unix.Unix_error _ -> ()

(* Unix.create_process[_env] drop-in that routes through
   [spawn] on real Android/Termux, where direct execve of
   app-data files is SELinux-denied and spawns must be
   rewritten to linker64 (see termux_exec_plan).  Everywhere
   else it is Unix.create_process[_env] verbatim, including
   the Unix_error on exec failure.  On Android a failed exec
   surfaces as the child exiting 127 (spawn semantics), so
   callers must already handle EOF/exit -- the service and
   sqrequest-pool callers do.  Real-device evidence
   2026-12-22: service self-spawn and sqrequest spawn both
   died "Permission denied" through create_process while
   Platform.spawn callers worked. *)
let create_process_env prog argv env stdin stdout stderr =
  match termux_prefix with
  | Some _ when (not is_windows) && is_real_android ->
      spawn ~env ~prog ~argv ~stdin ~stdout ~stderr ()
  | _ -> Unix.create_process_env prog argv env stdin stdout stderr

let create_process prog argv stdin stdout stderr =
  match termux_prefix with
  | Some _ when (not is_windows) && is_real_android ->
      spawn ~prog ~argv ~stdin ~stdout ~stderr ()
  | _ -> Unix.create_process prog argv stdin stdout stderr

(* Re-exec this binary with [argv]: Unix.execv everywhere
   except real Android, where direct execve of the app-data
   binary is SELinux-denied -- spawn (linker64 rewrite),
   wait, and mirror the exit code (128+signal).  Never
   returns on the execv path. *)
let exec_self argv =
  if Android.is_real then begin
    let pid =
      create_process Sys.executable_name argv Unix.stdin Unix.stdout
        Unix.stderr
    in
    match snd (Unix.waitpid [] pid) with
    | Unix.WEXITED code -> code
    | Unix.WSIGNALED signal | Unix.WSTOPPED signal -> 128 + signal
  end
  else Unix.execv Sys.executable_name argv

(* Fork a child running [f] (daemon-in-process): Unix only.
   Windows raises [Failure]; callers must have a re-exec path
   there (pty daemon re-execs the opencode binary). *)
let fork_child f =
  if is_windows then failwith "Unix.fork not implemented"
  else
    match Unix.fork () with
    | 0 ->
        (try f () with _ -> ());
        Unix._exit 0
    | pid -> pid

(* ---------- kill: signal mapping + process-tree kill ----------

   Windows has no POSIX signals and no process groups, and the
   [Sys.sig*] numbers for signals Windows does not have (sigkill,
   sighup, sigusr1, sigtstp, ...) collapse to one unavailable
   value there, so an [int] signal cannot tell "kill it" from
   "interrupt its turn" (session_claim's SIGUSR1) once compiled
   for Win32.  Callers therefore name the signal with this type;
   on Unix it maps straight back to the [Sys] number and [kill]
   is [Unix.kill] verbatim (negative pid = process group, pid 0
   = own group, signal 0 = existence probe), so Linux behaviour
   is unchanged.

   Windows mapping (original cross-spawn-spawner killGroup /
   killOne): a terminating signal (Term/Kill/Int/Hup) ends the
   process -- [kill] terminates just it (TerminateProcess via
   [Unix.kill] with SIGKILL, [taskkill /F] as fallback), and
   [kill_tree] runs [taskkill /pid <pid> /T /F] whatever the
   terminating signal was, falling back to terminating the root
   alone when taskkill fails (already-dead root, no taskkill).
   [Probe] is the existence check: OCaml's Win32 [Unix.kill]
   implements only [Sys.sigkill] -- [Unix.kill pid 0] and
   [Unix.kill pid Sys.sigterm] raise EINVAL there -- so the
   probe goes through [process_alive] (OpenProcess + wait) and
   single-process termination through [Unix.kill pid
   Sys.sigkill] (TerminateProcess).  Usr1/Tstp have no Windows
   equivalent and raise [Unix_error (EINVAL, "kill", _)] instead
   of silently terminating the target -- callers already catch
   [Unix_error] around these (session_claim then reports the
   interrupt as not delivered, terminal.suspend is non-Windows).

   Negative-pid guard: a negative pid never reaches Win32 or
   taskkill.  [kill (-pid) signal] on Windows means the tree
   rooted at [pid], exactly what the Unix group kill meant for
   a setsid child; [kill_tree] requires a positive pid on every
   platform, and [kill 0 _] on Windows is a probe of self or
   EINVAL, never a group terminate. *)

type signal = Probe | Term | Kill | Int | Hup | Usr1 | Tstp | Number of int

let signal_number = function
  | Probe -> 0
  | Term -> Sys.sigterm
  | Kill -> Sys.sigkill
  | Int -> Sys.sigint
  | Hup -> Sys.sighup
  | Usr1 -> Sys.sigusr1
  | Tstp -> Sys.sigtstp
  | Number number -> number

type kill_action =
  | Probe_process
  | Terminate_process
  | Terminate_tree
  | Unsupported_signal

(* Pure Windows decision, testable on Linux: [tree] is the
   kill_tree shape, a negative [pid] is the group shape.  A
   [Number] is a raw [Sys] value from a variable-signal caller
   (pty/machine_link/service, which only ever build Term/Kill/
   Int/Hup): the POSIX numbers for HUP/INT/KILL/TERM and the
   collapsed unavailable value (negative) terminate, 0 probes,
   anything else (e.g. SIGUSR1's POSIX number) is unsupported. *)
let windows_kill_action ~tree pid signal =
  let terminating =
    match signal with
    | Term | Kill | Int | Hup -> true
    | Number number ->
        number < 0 || List.mem number [ 1; 2; 9; 15 ]
    | Probe | Usr1 | Tstp -> false
  in
  let probe =
    match signal with Probe | Number 0 -> true | _ -> false
  in
  if pid = 0 then if probe then Probe_process else Unsupported_signal
  else if probe then Probe_process
  else if not terminating then Unsupported_signal
  else if tree || pid < 0 then Terminate_tree
  else Terminate_process

(* Original argv order: taskkill /pid <pid> /T /F. *)
let taskkill_argv ~tree pid =
  if tree then [| "taskkill"; "/pid"; string_of_int pid; "/T"; "/F" |]
  else [| "taskkill"; "/pid"; string_of_int pid; "/F" |]

let run_taskkill ~tree pid =
  (* taskkill needs the real pid; a spawn pid is the process
     handle value on Windows (see real_pid). *)
  let pid = match real_pid pid with 0 -> pid | real -> real in
  let devnull = open_devnull [ Unix.O_RDWR ] in
  match
    spawn ~prog:"taskkill" ~argv:(taskkill_argv ~tree pid)
      ~stdin:devnull ~stdout:devnull ~stderr:devnull ()
  with
  | child ->
      Unix.close devnull;
      (match Unix.waitpid [] child with
       | _, Unix.WEXITED 0 -> true
       | _ -> false
       | exception Unix.Unix_error _ -> false)
  | exception Unix.Unix_error _ ->
      Unix.close devnull;
      false

let terminate_one_windows pid =
  (* Sigkill is the one signal Win32 Unix.kill implements
     (TerminateProcess); sigterm raises EINVAL there. *)
  match Unix.kill pid Sys.sigkill with
  | () -> true
  | exception Unix.Unix_error _ -> run_taskkill ~tree:false pid

let probe_windows pid =
  if pid <> 0 && not (process_alive (abs pid)) then
    raise (Unix.Unix_error (Unix.ESRCH, "kill", string_of_int pid))

let kill_tree_windows pid =
  run_taskkill ~tree:true pid || terminate_one_windows pid

let kill pid signal =
  logf "spawn kill pid=%d signal=%d own=%d stack=%s" pid
    (signal_number signal) (Unix.getpid ())
    (Printexc.raw_backtrace_to_string (Printexc.get_callstack 8));
  if not is_windows then Unix.kill pid (signal_number signal)
  else
    match windows_kill_action ~tree:false pid signal with
    | Probe_process -> probe_windows pid
    | Terminate_process ->
        if not (terminate_one_windows pid) then
          raise (Unix.Unix_error (Unix.ESRCH, "kill", string_of_int pid))
    | Terminate_tree ->
        if not (kill_tree_windows (-pid)) then
          raise (Unix.Unix_error (Unix.ESRCH, "kill", string_of_int pid))
    | Unsupported_signal ->
        raise (Unix.Unix_error (Unix.EINVAL, "kill", string_of_int pid))

(* Process-group/tree kill for a setsid child: Unix signals the
   group then the leader (each best-effort, as the historical
   pairs did); Windows taskkills the tree with the root-only
   fallback.  Best-effort once the signal is a terminating one:
   an already-dead tree is not an error for cancel/stop paths.
   [pid] must be positive -- a group/tree root, never 0 or a
   pre-negated group id. *)
let kill_tree pid signal =
  logf "spawn kill_tree pid=%d signal=%d own=%d stack=%s" pid
    (signal_number signal) (Unix.getpid ())
    (Printexc.raw_backtrace_to_string (Printexc.get_callstack 8));
  if pid <= 0 then
    raise (Unix.Unix_error (Unix.EINVAL, "kill", string_of_int pid))
  else if not is_windows then begin
    (try Unix.kill (-pid) (signal_number signal) with _ -> ());
    try Unix.kill pid (signal_number signal) with _ -> ()
  end
  else
    match windows_kill_action ~tree:true pid signal with
    | Probe_process -> probe_windows pid
    | Terminate_tree | Terminate_process -> ignore (kill_tree_windows pid)
    | Unsupported_signal ->
        raise (Unix.Unix_error (Unix.EINVAL, "kill", string_of_int pid))

(* Blocking wait stub: console handles + high-resolution timer
   (spawn_stubs.c).  Returns signaled index, -1 timeout, -2
   error.  Empty array = precise slice sleep. *)
external wait_handles : Unix.file_descr array -> int -> int
  = "caml_spawn_wait"

(* Pipe/console-safe select.  Returns (readable, writable,
   exceptional) like [Unix.select].  On Windows a console reader
   is readable only when a queued input record will produce
   bytes on read (key-down/mouse; resize/focus/key-up records
   are discarded by the stub and resize is polled by size), so
   a caller that then reads never blocks past its timeout.

   Lag fix (2026-12-22, user: conversation less smooth than
   Linux): the previous shape polled every 5ms via
   [Thread.delay], which the default Windows timer resolution
   rounds to ~15.6ms, and re-probed every fd through a
   raising zero-timeout [Unix.select] on every slice.  Keys,
   sqrequest wake-pipe chunks and sqlite replies were each
   detected up to ~15ms late.  Now fds are classified once,
   pure-socket waits are one blocking [Unix.select], console
   readers block in WaitForMultipleObjects (wake on the key
   itself), and pipe readers poll PeekNamedPipe on a precise
   1-2ms timer slice (anonymous pipes have no waitable
   data-ready handle; 1-2ms keeps chunk latency at Linux
   levels for a negligible peek rate). *)
(* EINTR-safe Unix.select: a signal (SIGWINCH on terminal
   resize, SIGCHLD, ...) interrupting the wait must not crash
   the caller -- user crash 2026-12-26: EINTR in select via
   Tui_plugin_js.host_read_line/render_slots killed the TUI.
   Retry with the remaining timeout so the deadline is kept;
   timeout < 0 waits forever. *)
let unix_select readers writers except timeout =
  let deadline =
    if timeout < 0. then None else Some (Unix.gettimeofday () +. timeout)
  in
  let rec go () =
    let remaining =
      match deadline with
      | None -> -1.
      | Some d -> max 0. (d -. Unix.gettimeofday ())
    in
    match Unix.select readers writers except remaining with
    | result -> result
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> go ()
  in
  go ()

let select readers writers except timeout =
  if not is_windows then unix_select readers writers except timeout
  else
    let deadline =
      if timeout < 0. then infinity else Unix.gettimeofday () +. timeout
    in
    (* Classify once.  Socket detection by probing Unix.select
       itself: GetFileType on a Winsock socket can report
       FILE_TYPE_PIPE, which made fd_kind call listening/client
       sockets pipes and PeekNamedPipe never reported them
       readable, so serve never accepted (CI gate POST hung
       30s).  A socket answers a zero-timeout select; a
       pipe/console/file raises. *)
    let classify fd =
      try
        ignore (unix_select [ fd ] [ fd ] [ fd ] 0.0);
        `Socket fd
      with Unix.Unix_error _ -> (
        match fd_kind fd with
        | 1 -> `Pipe fd
        | 2 -> `Console fd
        | _ -> `Ready fd)
    in
    let readers = List.map classify readers in
    let writers = List.map classify writers in
    let except = List.map classify except in
    let all_socket =
      List.for_all (function `Socket _ -> true | _ -> false)
        (readers @ writers @ except)
    in
    if all_socket && (readers <> [] || writers <> [] || except <> [])
    then
      unix_select
        (List.map (function `Socket fd -> fd | _ -> assert false) readers)
        (List.map (function `Socket fd -> fd | _ -> assert false) writers)
        (List.map (function `Socket fd -> fd | _ -> assert false) except)
        timeout
    else if readers = [] && writers = [] && except = [] then begin
      (* Pure sleep (machine.ml): one precise timer wait. *)
      let ms =
        if timeout < 0. then -1
        else max 0 (int_of_float (ceil (timeout *. 1000.)))
      in
      ignore (wait_handles [||] ms);
      ([], [], [])
    end
    else
      let socket_ready fd =
        try
          let r, w, e = unix_select [ fd ] [ fd ] [ fd ] 0.0 in
          (r <> [], w <> [], e <> [])
        with Unix.Unix_error _ -> (false, false, false)
      in
      let console_fds =
        List.filter_map
          (function `Console fd -> Some fd | _ -> None)
          readers
        |> Array.of_list
      in
      let has_pipe_reader =
        List.exists (function `Pipe _ -> true | _ -> false) readers
      in
      let has_socket =
        List.exists (function `Socket _ -> true | _ -> false)
          (readers @ writers @ except)
      in
      let rec loop () =
        let console_kinds =
          List.filter_map
            (function
              | `Console fd -> Some (fd, console_event_kind fd)
              | _ -> None)
            readers
        in
        let readable =
          List.filter_map
            (function
              | `Socket fd ->
                  let r, _, _ = socket_ready fd in
                  if r then Some fd else None
              | `Pipe fd -> if pipe_available fd then Some fd else None
              | `Console fd ->
                  if List.assoc_opt fd console_kinds = Some 1 then Some fd
                  else None
              | `Ready fd -> Some fd)
            readers
        in
        let writable =
          List.filter_map
            (function
              | `Socket fd ->
                  let _, w, _ = socket_ready fd in
                  if w then Some fd else None
              (* Pipe/console/disk writers have no readiness query
                 without blocking; report them writable. *)
              | `Pipe fd | `Console fd | `Ready fd -> Some fd)
            writers
        in
        let exceptional =
          (* A console reader in both [readers] and [except]
             surfaces once, not twice. *)
          (let all =
             List.filter_map
               (function
                 | `Socket fd ->
                     let _, _, e = socket_ready fd in
                     if e then Some fd else None
                 | `Console fd ->
                     if List.assoc_opt fd console_kinds = Some 2 then
                       Some fd
                     else None
                 | `Pipe _ | `Ready _ -> None)
               except
             @ List.filter_map
                 (fun (fd, kind) -> if kind = 2 then Some fd else None)
                 console_kinds
           in
           List.fold_left
             (fun acc fd ->
               if List.exists (fun seen -> seen == fd) acc then acc
               else acc @ [ fd ])
             [] all)
        in
        if readable <> [] || writable <> [] || exceptional <> [] then
          (readable, writable, exceptional)
        else
          let remaining = deadline -. Unix.gettimeofday () in
          if remaining <= 0. then ([], [], [])
          else
            (* Wait strategy: console-only readers block for the
               whole remaining timeout (the handle wakes on the
               key; non-byte records are discarded by
               console_available and the loop re-waits).  With
               pipes/sockets mixed in, cap the slice so their
               readiness is re-checked: 2ms for pipes (streaming
               chunk latency), 10ms for sockets alone. *)
            let slice =
              if Array.length console_fds > 0 && not has_pipe_reader
                 && not has_socket
              then remaining
              else if has_pipe_reader then min remaining 0.002
              else if Array.length console_fds > 0 then
                min remaining 0.01
              else min remaining 0.01
            in
            let slice_ms =
              if slice = infinity then -1
              else max 1 (int_of_float (ceil (slice *. 1000.)))
            in
            let waited =
              if Array.length console_fds > 0 then
                wait_handles console_fds slice_ms
              else wait_handles [||] slice_ms
            in
            (* -2 (wait error): brief precise sleep, never spin. *)
            if waited = -2 then ignore (wait_handles [||] 5);
            loop ()
      in
      loop ()

(* [Unix.set_nonblock] on a Windows pipe is not supported; the
   pipe-safe [select] above is the readiness mechanism there. *)
let set_nonblock fd = if not is_windows then Unix.set_nonblock fd

(* Socket read/write timeout in seconds.  OCaml win32unix passes
   a struct timeval to setsockopt, but Windows SO_RCVTIMEO /
   SO_SNDTIMEO expect a DWORD millisecond count and read tv_sec
   as milliseconds (60.0 -> 60ms, CI gate ETIMEDOUT); encode the
   millisecond count in the tv_sec field there. *)
let set_sockopt_timeout fd option secs =
  let value =
    if is_windows then float_of_int (int_of_float (secs *. 1000.))
    else secs
  in
  Unix.setsockopt_float fd option value

end

module Terminal = struct
(* Terminal raw-mode abstraction (Windows stage 3).

   Every interactive surface (main TUI, mini, wizard, session
   selector, secret prompts) used to open-code
   [Unix.tcgetattr]/[Unix.tcsetattr], which do not exist on
   Windows.  [create] captures the current mode once; [apply]
   and [restore] switch between the requested mode and the
   captured one, so editor suspend/resume and exit restore keep
   their historical shape.

   - POSIX: [create] is [Unix.tcgetattr] (raising exactly where
     it raised before), [apply] is [tcsetattr TCSANOW] of the
     caller's transform of the captured termios, [restore] is
     [tcsetattr TCSANOW] of the captured termios.  Linux
     behaviour is verbatim.
   - Windows: the console counterpart.  Input gets
     ENABLE_VIRTUAL_TERMINAL_INPUT (keys arrive as the escape
     sequences the decoders parse; Enter is CR, ctrl+c is the
     0x03 byte once processed input is off), line/echo/processed
     bits follow the requested [windows] mode, stdout/stderr get
     ENABLE_VIRTUAL_TERMINAL_PROCESSING (ANSI output), and the
     console code pages switch to UTF-8.  Raw surfaces also
     take mouse capture (ENABLE_MOUSE_INPUT +
     ENABLE_WINDOW_INPUT + ENABLE_EXTENDED_FLAGS, quick-edit
     cleared): with quick-edit left on, the click that
     refocuses a legacy conhost window starts a text selection
     instead of delivering mouse input and conhost pauses
     console output until the selection ends, so the TUI reads
     as frozen/laggy after switching back to it (user report
     2026-12-22).  The captured mode is restored on exit, so
     the user's selection setting returns with the shell.
     Secret prompts (Echo_off, line input) leave the mouse
     bits exactly as configured.  A non-console stdin
     (pipe/file) captures nothing and apply/restore are
     no-ops, so line prompts keep working there instead of
     crashing on a missing tcgetattr. *)

type windows_mode =
  | Raw_no_isig (* icanon/echo/isig/ixon/icrnl off: mini, wizard *)
  | Raw_isig (* icanon/echo off, signals kept: session selector *)
  | Echo_off (* line input kept, echo off: secret prompts *)
  | No_cr_translation
      (* VT input only, line/echo untouched: notty owns raw mode
         and clears icanon/echo itself; this only stops the
         console from turning CR into something else first *)

(* Win32 console mode bits (wincon.h). *)
let enable_processed_input = 0x0001
let enable_line_input = 0x0002
let enable_echo_input = 0x0004
let enable_window_input = 0x0008
let enable_mouse_input = 0x0010
let enable_quick_edit_mode = 0x0040
let enable_extended_flags = 0x0080
let enable_virtual_terminal_input = 0x0200
let enable_virtual_terminal_processing = 0x0004
let disable_newline_auto_return = 0x0008

(* Mouse capture for raw surfaces: mouse/window records on,
   quick-edit selection off (extended flags make the
   quick-edit bit take effect).  Mirrors the vendored notty
   console setup in vendor/notty/winsize.c. *)
let mouse_capture original =
  (original land lnot enable_quick_edit_mode)
  lor enable_mouse_input lor enable_window_input
  lor enable_extended_flags

(* Pure mode transforms, exported for tests: the win32 shape is
   verifiable on Linux. *)
let windows_input_mode mode original =
  match mode with
  | Raw_no_isig ->
      mouse_capture
        ((original
          land lnot
                 (enable_line_input lor enable_echo_input
                lor enable_processed_input))
         lor enable_virtual_terminal_input)
  | Raw_isig ->
      mouse_capture
        ((original land lnot (enable_line_input lor enable_echo_input))
         lor enable_virtual_terminal_input)
  | Echo_off -> original land lnot enable_echo_input
  | No_cr_translation ->
      mouse_capture (original lor enable_virtual_terminal_input)

(* VT output processing on, newline auto-return left as the user
   had it: mini/wizard frames mix explicit CR/LF with plain LF
   (print_endline scrollback), unlike the notty frame, which
   positions every row absolutely and disables auto-return in
   the vendored notty setup. *)
let windows_output_mode original =
  original lor enable_virtual_terminal_processing

external console_get_mode : Unix.file_descr -> int
  = "ocaml_term_console_get_mode"

external console_set_mode : Unix.file_descr -> int -> bool
  = "ocaml_term_console_set_mode"

external console_get_cp : bool -> int = "ocaml_term_console_get_cp"
external console_set_cp : bool -> int -> bool
  = "ocaml_term_console_set_cp"

type t = {
  fd : Unix.file_descr;
  (* POSIX captured termios; None on Windows *)
  saved_tc : Unix.terminal_io option;
  applied_tc : Unix.terminal_io option;
  (* Windows captured console modes; -1 = not a console *)
  saved_in_mode : int;
  applied_in_mode : int;
  saved_out_mode : int;
  saved_err_mode : int;
  saved_cp : int;
  saved_out_cp : int;
}

let cp_utf8 = 65001

let create fd ~windows transform =
  if is_windows then begin
    let saved_in_mode = console_get_mode fd in
    {
      fd;
      saved_tc = None;
      applied_tc = None;
      saved_in_mode;
      applied_in_mode =
        (if saved_in_mode < 0 then -1
         else windows_input_mode windows saved_in_mode);
      saved_out_mode = console_get_mode Unix.stdout;
      saved_err_mode = console_get_mode Unix.stderr;
      saved_cp = console_get_cp false;
      saved_out_cp = console_get_cp true;
    }
  end
  else begin
    let saved = Unix.tcgetattr fd in
    {
      fd;
      saved_tc = Some saved;
      applied_tc = Some (transform saved);
      saved_in_mode = -1;
      applied_in_mode = -1;
      saved_out_mode = -1;
      saved_err_mode = -1;
      saved_cp = -1;
      saved_out_cp = -1;
    }
  end

let apply t =
  match t.applied_tc with
  | Some tc -> Unix.tcsetattr t.fd Unix.TCSANOW tc
  | None ->
      if t.applied_in_mode >= 0 then
        ignore (console_set_mode t.fd t.applied_in_mode);
      if t.saved_out_mode >= 0 then
        ignore
          (console_set_mode Unix.stdout
             (windows_output_mode t.saved_out_mode));
      if t.saved_err_mode >= 0 then
        ignore
          (console_set_mode Unix.stderr
             (windows_output_mode t.saved_err_mode));
      if t.saved_cp > 0 then ignore (console_set_cp false cp_utf8);
      if t.saved_out_cp > 0 then ignore (console_set_cp true cp_utf8)

let restore t =
  match t.saved_tc with
  | Some tc -> Unix.tcsetattr t.fd Unix.TCSANOW tc
  | None ->
      if t.saved_in_mode >= 0 then
        ignore (console_set_mode t.fd t.saved_in_mode);
      if t.saved_out_mode >= 0 then
        ignore (console_set_mode Unix.stdout t.saved_out_mode);
      if t.saved_err_mode >= 0 then
        ignore (console_set_mode Unix.stderr t.saved_err_mode);
      if t.saved_cp > 0 then ignore (console_set_cp false t.saved_cp);
      if t.saved_out_cp > 0 then
        ignore (console_set_cp true t.saved_out_cp)

(* Controlling-terminal device for input when stdin is piped:
   /dev/tty on POSIX, CONIN$ on Windows. *)
let controlling_terminal_path =
  if is_windows then "CONIN$" else "/dev/tty"

(* Strip the CR a Windows console line leaves behind
   (input_line removes only LF).  Identity on POSIX, where a
   trailing CR is the user's byte. *)
let strip_line_cr line =
  if
    is_windows && String.length line > 0
    && line.[String.length line - 1] = '\r'
  then String.sub line 0 (String.length line - 1)
  else line

end

module Shell = struct
(* shell/select.ts: configured/environment shell resolution.
   Windows branches (gitbash, COMSPEC, app execution aliases) keep
   their shape behind [platform]; the Linux target resolves through
   executable checks and PATH like the original unix path. *)

type platform = Unix | Darwin | Win32

let platform =
  match os with Windows | Cygwin -> Win32 | Darwin -> Darwin | Linux | Other_unix -> Unix

type meta = { deny : bool; login : bool; ps : bool }

let meta_table =
  [
    ("bash", { deny = false; login = true; ps = false });
    ("dash", { deny = false; login = true; ps = false });
    ("fish", { deny = true; login = true; ps = false });
    ("ksh", { deny = false; login = true; ps = false });
    ("nu", { deny = true; login = false; ps = false });
    ("powershell", { deny = false; login = false; ps = true });
    ("pwsh", { deny = false; login = false; ps = true });
    ("sh", { deny = false; login = true; ps = false });
    ("zsh", { deny = false; login = true; ps = false });
  ]

let windows_path file = String.map (fun c -> if c = '\\' then '/' else c) file

let is_windows_named file =
  platform = Win32
  ||
  let lower = String.lowercase_ascii file in
  String.contains file '\\'
  || (String.length lower >= 4
     && String.sub lower (String.length lower - 4) 4 = ".exe")
  || (String.length file >= 3
     && (match file.[0] with 'A' .. 'Z' | 'a' .. 'z' -> true | _ -> false)
     && file.[1] = ':'
     && (file.[2] = '\\' || file.[2] = '/'))

let name file =
  let base =
    if is_windows_named file then Filename.basename (windows_path file)
    else Filename.basename file
  in
  let lower = String.lowercase_ascii base in
  if
    is_windows_named file
    && String.length lower > 4
    && String.sub lower (String.length lower - 4) 4 = ".exe"
  then String.sub lower 0 (String.length lower - 4)
  else lower

let meta file = List.assoc_opt (name file) meta_table
let compatible file = match meta file with Some m -> not m.deny | None -> true
let login file = match meta file with Some m -> m.login | None -> false
let ps file = match meta file with Some m -> m.ps | None -> false

let args file command =
  match name file with
  | "cmd" -> [ "/c"; command ]
  | _ when ps file ->
      [ "-NoLogo"; "-NoProfile"; "-NonInteractive"; "-Command"; command ]
  | "zsh" -> [ "+o"; "nomatch"; "-c"; command ]
  | _ -> [ "-c"; command ]

let find_executable ?bin name = Which.which ?bin name

let is_file path =
  (* select.ts executable: check the app execution alias first,
     stat throws EACCES for it (Store pwsh.exe). *)
  Which.is_app_execution_alias path
  || try (Unix.stat path).Unix.st_kind = Unix.S_REG
     with Unix.Unix_error _ -> false

let rooted file =
  let path = windows_path file in
  Filename.is_relative path = false
  || (String.length path >= 3 && path.[1] = ':' && path.[2] = '/')

let gitbash ?options_gitbash ?bin () =
  if platform <> Win32 then None
  else
    match options_gitbash with
    | Some file -> Some file
    | None -> (
        match find_executable ?bin "git" with
        | None -> None
        | Some git ->
            let file =
              Filename.concat
                (Filename.dirname (Filename.dirname git))
                (Filename.concat "bin" "bash.exe")
            in
            try
              if (Unix.stat file).Unix.st_size > 0 then Some file else None
            with Unix.Unix_error _ -> None)

let full ?options_gitbash ?bin file =
  if platform <> Win32 then file
  else
    let shell = windows_path file in
    if Filename.dirname shell <> "." then
      if String.length shell > 0 && shell.[0] = '/' && name shell = "bash"
      then Option.value (gitbash ?options_gitbash ?bin ()) ~default:shell
      else shell
    else if name shell = "bash" then
      match gitbash ?options_gitbash ?bin () with
      | Some file -> file
      | None -> Option.value (find_executable ?bin shell) ~default:shell
    else Option.value (find_executable ?bin shell) ~default:shell

let executable ?options_gitbash ?bin file =
  let shell = full ?options_gitbash ?bin file in
  if rooted shell then
    (* select.ts executable: rooted shell returned as given, no
       realpath (/bin/bash stays /bin/bash). *)
    if is_file shell then Some shell else None
  else find_executable ?bin shell

let win ?options_gitbash ?bin () =
  let candidates =
    [
      find_executable ?bin "pwsh";
      find_executable ?bin "powershell";
      gitbash ?options_gitbash ?bin ();
      Some
        (match Sys.getenv_opt "COMSPEC" with
         | Some comspec when comspec <> "" -> comspec
         | _ -> "cmd.exe");
    ]
    |> List.filter_map Fun.id
    |> List.map (full ?options_gitbash ?bin)
  in
  List.fold_left
    (fun acc item -> if List.mem item acc then acc else acc @ [ item ])
    [] candidates

let unix_shells () =
  let text =
    try
      let channel = open_in "/etc/shells" in
      let buffer = Buffer.create 256 in
      (try
         while true do
           Buffer.add_channel buffer channel 256
         done
       with End_of_file -> ());
      close_in channel;
      Buffer.contents buffer
    with Sys_error _ -> ""
  in
  if text <> "" then
    text |> String.split_on_char '\n'
    |> List.filter (fun line ->
           String.trim line <> ""
           && not (String.length line > 0 && line.[0] = '#'))
    |> List.fold_left
         (fun acc item -> if List.mem item acc then acc else acc @ [ item ])
         []
  else [ "/bin/bash"; "/bin/zsh"; "/bin/sh" ]

let fallback ?bin () =
  if platform = Darwin then "/bin/zsh"
  else
    match find_executable ?bin "bash" with
    | Some bash -> bash
    | None -> "/bin/sh"

let select ?options_gitbash ?bin ?compatible_only file =
  let from file =
    if
      Option.value compatible_only ~default:false && not (compatible file)
    then None
    else executable ?options_gitbash ?bin file
  in
  match Option.bind file from with
  | Some shell -> shell
  | None -> if platform = Win32 then List.hd (win ?options_gitbash ?bin ()) else fallback ?bin ()

let environment ?bin ?compatible_only () =
  select ?bin ?compatible_only (Sys.getenv_opt "SHELL")

type priority = Config | Compat

let default_configured : (string option * string) option ref = ref None
let default_compatible : (string option * string) option ref = ref None

let resolve_reset () =
  default_configured := None;
  default_compatible := None

let resolve ?options_gitbash ?bin priority config_shell =
  let compatible_only = priority = Compat in
  match config_shell with
  | Some shell -> select ?options_gitbash ?bin ~compatible_only (Some shell)
  | None ->
      if options_gitbash <> None then
        select ?options_gitbash ?bin ~compatible_only (Sys.getenv_opt "SHELL")
      else
        let cache =
          if priority = Compat then default_compatible else default_configured
        in
        match !cache with
        | Some (cached_bin, value) when cached_bin = bin -> value
        | _ ->
            let value = environment ?bin ~compatible_only () in
            cache := Some (bin, value);
            value

type item = { path : string; name : string; acceptable : bool }

let info ?options_gitbash ?bin file =
  let item = full ?options_gitbash ?bin file in
  let n = name item in
  {
    path = item;
    name = (if executable ?options_gitbash ?bin n <> None then n else item);
    acceptable = compatible item;
  }

let list ?options_gitbash ?bin () =
  let shells =
    if platform = Win32 then win ?options_gitbash ?bin () else unix_shells ()
  in
  shells
  |> List.filter (fun shell -> executable ?options_gitbash ?bin shell <> None)
  |> List.map (info ?options_gitbash ?bin)

(* Service state: configured shell via transform editors, reload
   replays them; resolve reads the current value afresh. *)
type t = {
  mutable shell : string option;
  mutable transforms : (string option ref -> unit) list;
  bin : string option;
  options_gitbash : string option;
  on_updated : unit -> unit;
}

let create ?bin ?options_gitbash ?(on_updated = fun () -> ()) () =
  { shell = None; transforms = []; bin; options_gitbash; on_updated }

let reload t =
  let before = t.shell in
  let editor = ref None in
  List.iter (fun transform -> transform editor) t.transforms;
  t.shell <- !editor;
  if t.shell <> before then t.on_updated ()

let transform t editor =
  t.transforms <- t.transforms @ [ (fun cell -> editor (fun shell -> cell := Some shell)) ];
  reload t

let resolve_service t priority =
  resolve ?options_gitbash:t.options_gitbash ?bin:t.bin priority t.shell

let list_service t = list ?options_gitbash:t.options_gitbash ?bin:t.bin ()

end

module Deps = struct
(* Startup system-dependency check (user-requested; the original
   bundles its runtime, this build uses system tools and must not
   bundle them). Required tools gate startup with a clear message
   instead of a TUI that silently cannot submit/persist; optional
   tools only warn. External commands used at runtime, from grep
   of execvp/create_process/run_capture across lib/:
   required: sqlite3 (session/credential DB).
   optional: curl (HTTP fallback when the bundled sqrequest is
   absent; provider/catalog/OAuth/MCP/webfetch all run through
   sqrequest first, so a system without curl still works),
   zstd/gzip (body compression; plain fallback), ffmpeg
   (image resize), git (project/worktree/snapshot), openssl
   (AWS/GCP credential signing), rg (grep tool fast path),
   bash/sh (shell tool). Bun/Node are NOT dependencies (0.1.13):
   provider requests run through the bundled sqrequest program
   next to the executable, so deps never reports bun missing. *)

type dep = { name : string; purpose : string; required : bool }

let required_deps =
  [
    { name = "sqlite3"; purpose = "session and credential database"; required = true };
  ]

let optional_deps =
  [
    { name = "curl"; purpose = "HTTP fallback if sqrequest is missing"; required = false };
    { name = "zstd"; purpose = "request compression (falls back to plain)"; required = false };
    { name = "gzip"; purpose = "request compression (falls back to plain)"; required = false };
    { name = "ffmpeg"; purpose = "image resizing"; required = false };
    { name = "git"; purpose = "project, worktree and snapshot features"; required = false };
    { name = "openssl"; purpose = "cloud credential signing"; required = false };
    { name = "rg"; purpose = "fast grep tool"; required = false };
  ]

(* Detection mirrors runtime resolution, which mirrors the
   original: [which] searches PATH with the global bin directory
   appended (util/which.ts), rg additionally honors
   OPENCODE_RIPGREP_PATH and the copy the original downloads to
   bin/ripgrep/<version>/rg (ripgrep/binary.ts [installed]), and
   ffmpeg honors OPENCODE_FFMPEG_PATH. Checking PATH alone
   reported tools installed in the global bin (or pointed to by
   the env overrides) as missing while the runtime used them,
   and vice versa. A directory named like the tool is not an
   executable (which requires a regular file). *)
let env_override name =
  match name with
  | "rg" -> Some "OPENCODE_RIPGREP_PATH"
  | "ffmpeg" -> Some "OPENCODE_FFMPEG_PATH"
  | _ -> None

let downloaded_rg bin =
  let root = Filename.concat bin "ripgrep" in
  let candidate dir = Filename.concat (Filename.concat root dir) "rg" in
  if Which.is_executable (candidate "16.0.0") then
    Some (candidate "16.0.0")
  else
    match Sys.readdir root with
    | exception Sys_error _ -> None
    | entries ->
        Array.to_list entries |> List.sort String.compare
        |> List.find_map (fun dir ->
               let path = candidate dir in
               if Which.is_executable path then Some path else None)

let find_tool ?(path = None) ?(bin = None) ?(getenv = None) name =
  let getenv =
    match getenv with
    | Some getenv -> getenv
    | None -> if path = None then Sys.getenv_opt else fun _ -> None
  in
  let env =
    match path with
    | Some path -> Some [ ("PATH", path) ]
    | None -> None
  in
  (* OPENCODE_FFMPEG_PATH is authoritative when set (a stale
     override disables resizing, matching Image_resize), while
     OPENCODE_RIPGREP_PATH falls through like the original. *)
  match (name, getenv "OPENCODE_FFMPEG_PATH") with
  | "ffmpeg", Some override when override <> "" ->
      if Which.is_executable override then Some override else None
  | _ -> (
      match Which.which ?env ?bin name with
      | Some _ as found -> found
      | None -> (
      match env_override name with
      | Some var -> (
          match getenv var with
          | Some override
            when override <> "" && Which.is_executable override ->
              Some override
          | _ -> (
              match (name, bin) with
              | "rg", Some bin -> downloaded_rg bin
              | _ -> None))
          | None -> None))

let find_in_path ?(path = None) ?(bin = None) ?(getenv = None) name = find_tool ~path ~bin ~getenv name

let present ?(path = None) ?(bin = None) ?(getenv = None) name =
  Option.is_some (find_tool ~path ~bin ~getenv name)

let missing ?(path = None) ?(bin = None) ?(getenv = None) deps =
  List.filter (fun dep -> not (present ~path ~bin ~getenv dep.name)) deps

(* Package managers we can drive for the install prompt. Detection
   order matches the manual hint below. *)
type manager = Apt | Brew | Pacman | Dnf

(* Manager choice is per-OS: macOS only brew (an apt-get on PATH
   there is not the system manager), Windows ships bundled deps
   in the zip so no install prompt, Linux keeps the historical
   detection order. *)
let detect_manager_for os ?(path = None) () =
  match os with
  | Windows -> None
  | Darwin -> if present ~path "brew" then Some Brew else None
  | Linux | Cygwin | Other_unix ->
      if present ~path "apt-get" then Some Apt
      else if present ~path "brew" then Some Brew
      else if present ~path "pacman" then Some Pacman
      else if present ~path "dnf" then Some Dnf
      else None

let detect_manager ?(path = None) () = detect_manager_for os ~path ()

(* Tool name -> package name per manager. *)
let package_name manager name =
  match (manager, name) with
  | _, "rg" -> "ripgrep"
  | Apt, "sqlite3" -> "sqlite3"
  | _, "sqlite3" -> "sqlite"
  | _, name -> name

let install_hint ?(path = None) names =
  match detect_manager ~path () with
  | Some manager ->
      let pkgs =
        String.concat " " (List.map (package_name manager) names)
      in
      (match manager with
       | Apt -> "sudo apt install " ^ pkgs
       | Brew -> "brew install " ^ pkgs
       | Pacman -> "sudo pacman -S " ^ pkgs
       | Dnf -> "sudo dnf install " ^ pkgs)
  | None ->
      "install with your system package manager: " ^ String.concat " " names

(* Non-interactive install command for [names] (tool names). sudo
   is prefixed when not root (never for brew); None when sudo would
   be needed but is not available. *)
let install_argv ?(path = None) ~euid manager names =
  let pkgs = List.map (package_name manager) names in
  let base =
    match manager with
    | Apt -> "apt-get" :: "install" :: "-y" :: pkgs
    | Brew -> "brew" :: "install" :: pkgs
    | Pacman -> "pacman" :: "-S" :: "--noconfirm" :: pkgs
    | Dnf -> "dnf" :: "install" :: "-y" :: pkgs
  in
  if manager = Brew || euid = 0 then Some base
  else if present ~path "sudo" then Some ("sudo" :: base)
  else None

(* Returns (exit_code option, message): Some code = do not start. *)
let check ?(path = None) ?(bin = None) ?(getenv = None) () =
  let missing_required = missing ~path ~bin ~getenv required_deps in
  let missing_optional = missing ~path ~bin ~getenv optional_deps in
  let optional_names = List.map (fun d -> d.name) missing_optional in
  if missing_required <> [] then
    let lines =
      [ "opencode: missing required system dependencies:" ]
      @ List.map
          (fun d -> Printf.sprintf "  %s - %s" d.name d.purpose)
          missing_required
      @ [
          "Install them, then run opencode again:";
          "  "
          ^ install_hint ~path (List.map (fun d -> d.name) missing_required);
        ]
    in
    (Some 1, String.concat "\n" lines)
  else if optional_names <> [] then
    ( None,
      "opencode: optional tools not found (some features disabled): "
      ^ String.concat ", " optional_names )
  else (None, "")

(* First run: full dependency list with installed status and one
   combined install command for whatever is missing. The marker
   lives in the state directory; later runs only surface missing
   required tools (check above). *)
let marker_path state_dir = Filename.concat state_dir "deps-checked"

let first_run_message ?(path = None) ?(bin = None) ?(getenv = None) ?(hint = true) () =
  let line dep =
    Printf.sprintf "  [%s] %s (%s) - %s"
      (if present ~path ~bin ~getenv dep.name then "installed" else "missing")
      dep.name
      (if dep.required then "required" else "optional")
      dep.purpose
  in
  let missing_names =
    List.map (fun d -> d.name) (missing ~path ~bin ~getenv (required_deps @ optional_deps))
  in
  String.concat "\n"
    ([
       "opencode: first run - system dependencies:";
     ]
    @ List.map line required_deps
    @ List.map line optional_deps
    @
    if missing_names = [] then [ "All dependencies are installed." ]
    else if not hint then []
    else
      [
        "Install the missing ones with:";
        "  " ^ install_hint ~path missing_names;
      ])

let first_run ?(path = None) ?(bin = None) ?(getenv = None) ~state_dir () =
  let marker = marker_path state_dir in
  if Sys.file_exists marker then None
  else begin
    (try
       let rec mkdir_p dir =
         if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
           mkdir_p (Filename.dirname dir);
           try Unix.mkdir dir 0o755
           with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
         end
       in
       mkdir_p state_dir;
       let oc = open_out marker in
       output_string oc "1\n";
       close_out oc
     with _ -> ());
    Some (first_run_message ~path ~bin ~getenv ())
  end

(* ---------- install prompt (user-requested) ----------
   On first run, and on later runs while required tools are
   missing, list every missing dependency with its purpose, then
   ask in English whether to install them now (y/n). Yes runs the
   detected package manager (sudo when needed, command shown) and
   re-checks; no (or EOF, or no package manager, or not a TTY)
   keeps the plain check behaviour above. Dependencies are never
   bundled. IO is injected for tests. *)

let missing_all ?(path = None) ?(bin = None) ?(getenv = None) () =
  missing ~path ~bin ~getenv (required_deps @ optional_deps)

let missing_list_message deps =
  String.concat "\n"
    ("Some system dependencies are missing:"
     :: List.map
          (fun d ->
            Printf.sprintf "  %s (%s) - %s"
              d.name
              (if d.required then "required" else "optional")
              d.purpose)
          deps)

let yes_answer = function
  | None -> false
  | Some line ->
      let line = String.lowercase_ascii (String.trim line) in
      line = "y" || line = "yes"

(* Default install runner: inherit the terminal so sudo can ask
   for a password and the package manager can show progress. *)
let run_install argv =
  match argv with
  | [] -> 1
  | prog :: _ -> (
      try
        let pid =
          Unix.create_process prog (Array.of_list argv) Unix.stdin
            Unix.stdout Unix.stderr
        in
        match Unix.waitpid [] pid with
        | _, Unix.WEXITED code -> code
        | _, Unix.WSIGNALED _ | _, Unix.WSTOPPED _ -> 1
      with Unix.Unix_error _ -> 1)

type gate_result = { exit_code : int option; message : string }

let gate ?(path = None) ?(bin = None) ?(getenv = None) ~state_dir ~interactive ~read_line ~write ~run_command
    ~euid () =
  let first = not (Sys.file_exists (marker_path state_dir)) in
  let missing_deps = missing_all ~path ~bin ~getenv () in
  let required_missing =
    List.exists (fun d -> d.required) missing_deps
  in
  let prompt_argv =
    if
      interactive && missing_deps <> [] && (first || required_missing)
    then
      match detect_manager ~path () with
      | Some manager ->
          install_argv ~path ~euid manager
            (List.map (fun d -> d.name) missing_deps)
      | None -> None
    else None
  in
  if first then begin
    (* write the marker (first_run) but print the list ourselves
       so the manual install hint can be suppressed when the
       prompt follows *)
    ignore (first_run ~path ~bin ~getenv ~state_dir ());
    write
      (first_run_message ~path ~bin ~getenv ~hint:(prompt_argv = None) () ^ "\n")
  end;
  (match prompt_argv with
   | Some argv ->
       write (missing_list_message missing_deps ^ "\n");
       write "Install them now? (y/n) ";
       if yes_answer (read_line ()) then begin
         write
           ("Running: " ^ String.concat " " argv ^ "\n");
         let code = run_command argv in
         if code <> 0 then
           write
             (Printf.sprintf
                "opencode: dependency install failed (exit %d).\n" code)
       end
   | None -> ());
  let exit_code, message = check ~path ~bin ~getenv () in
  { exit_code; message }

end

module Git = struct
(* util/git-executable.ts: resolving the git executable per platform.
   On macOS /usr/bin/git is the Apple shim, which prompts to install
   developer tools when none exist; resolve through the developer
   directories instead, and fall back to a PATH lookup ("git") when
   no real git is found. On Linux the process lookup is left alone. *)

let darwin_shim = "/usr/bin/git"
let xcode_select_link = "/var/db/xcode_select_link"

let default_developer_dirs =
  [ "/Applications/Xcode.app/Contents/Developer"; "/Library/Developer/CommandLineTools" ]

(* path.posix.resolve / join / isAbsolute for the shapes used here:
   absolute paths with "." and ".." segments normalized away. *)
let posix_normalize path =
  let absolute = String.length path > 0 && path.[0] = '/' in
  let segments =
    List.fold_left
      (fun acc segment ->
        match segment with
        | "" | "." -> acc
        | ".." -> ( match acc with _ :: rest -> rest | [] -> acc)
        | segment -> segment :: acc)
      [] (String.split_on_char '/' path)
  in
  let joined = String.concat "/" (List.rev segments) in
  if absolute then "/" ^ joined else if joined = "" then "." else joined

let posix_is_absolute path = String.length path > 0 && path.[0] = '/'
let posix_join dir file = posix_normalize (dir ^ "/" ^ file)

(* path.resolve on the host platform. The replica runs on Linux, where
   resolve is posix; a relative Windows candidate resolves against the
   working directory the same way. *)
let host_resolve path =
  if posix_is_absolute path then posix_normalize path
  else posix_normalize (Sys.getcwd () ^ "/" ^ path)

let read_xcode_select_link link =
  if not (Sys.file_exists link) then None
  else try Some (Unix.realpath link) with Unix.Unix_error _ -> None

(* DEVELOPER_DIR (trimmed) wins outright; otherwise the xcode-select
   link's target comes first, then the default directories. *)
let darwin_developer_dirs ?developer_dir ?(read_link = read_xcode_select_link) () =
  let developer_dir =
    match developer_dir with
    | Some _ as given -> given
    | None -> (
        match Sys.getenv_opt "DEVELOPER_DIR" with
        | Some value -> Some (String.trim value)
        | None -> None)
  in
  match developer_dir with
  | Some dir when dir <> "" -> [ dir ]
  | _ -> (
      match read_link xcode_select_link with
      | Some selected -> selected :: default_developer_dirs
      | None -> default_developer_dirs)

let resolve_git_executable ?developer_dirs ?exists platform resolved =
  let exists = match exists with Some exists -> exists | None -> Sys.file_exists in
  match platform with
  | "win32" -> ( match resolved with Some resolved -> host_resolve resolved | None -> "git")
  | "darwin" -> (
      match resolved with
      | None -> "git"
      | Some resolved ->
          let full = host_resolve resolved in
          if full <> darwin_shim then full
          else
            let dirs =
              match developer_dirs with
              | Some dirs -> dirs
              | None -> darwin_developer_dirs ()
            in
            let candidates =
              dirs
              |> List.filter (fun dir -> dir <> "" && posix_is_absolute dir)
              |> List.map (fun dir -> posix_join dir "usr/bin/git")
            in
            match
              List.find_opt
                (fun candidate -> candidate <> darwin_shim && exists candidate)
                candidates
            with
            | Some candidate -> candidate
            | None -> "git")
  | _ -> "git"

(* The lazy process-wide resolution: only win32/darwin consult the PATH
   lookup result; other platforms leave lookup to the process. *)
let git_executable platform which_git =
  let resolved =
    if platform = "win32" || platform = "darwin" then which_git () else None
  in
  resolve_git_executable platform resolved

(* Host resolution, cached: win32/darwin consult the PATH lookup
   (darwin must dodge the /usr/bin/git shim), Linux leaves lookup
   to the process. *)
let host_executable =
  lazy (git_executable node_platform (fun () -> Which.which "git"))

let executable () = Lazy.force host_executable
end

module Open = struct
(* Default opener argv for a URL/path, best effort.  Windows uses
   explorer.exe, not [cmd /c start]: start re-parses the URL as
   shell syntax, so the [&] in an OAuth query string would split
   it into separate commands; explorer takes the URL as one
   argument.  macOS is [open]; Linux xdg-open, falling back to
   [open] where xdg-utils is absent. *)
let argv_for os exists target =
  let program =
    match os with
    | Windows -> Some "explorer.exe"
    | Darwin -> Some "open"
    | Cygwin -> Some "cygstart"
    | Linux | Other_unix ->
        if exists "/usr/bin/xdg-open" then Some "xdg-open"
        else if exists "/usr/bin/open" then Some "open"
        else None
  in
  Option.map (fun program -> [| program; target |]) program

let argv target =
  match termux_prefix with
  | Some prefix
    when Sys.file_exists (prefix ^ "/bin/termux-open-url") ->
      Some [| "termux-open-url"; target |]
  | _ -> argv_for os Sys.file_exists target
end

module Clipboard = struct
(* Host clipboard write commands in preference order.  The TUI
   layer owns OSC 52/tmux/remote policy and display filtering;
   which tools exist per OS, and how a command line becomes an
   argv without a POSIX shell, lives here.  Windows has no
   /bin/sh: clip.exe runs directly. *)
let write_commands_for os ~wsl =
  if wsl then [ "clip.exe" ]
  else
    match os with
    | Windows -> [ "clip.exe" ]
    | Darwin -> [ "pbcopy" ]
    | Cygwin -> [ "clip.exe"; "putclip" ]
    | Linux | Other_unix ->
        [
          "pbcopy";
          "wl-copy";
          "xclip -selection clipboard";
          "xsel --clipboard --input";
          "clip.exe";
        ]

let write_commands () =
  if is_termux then [ "termux-clipboard-set" ]
  else write_commands_for os ~wsl:is_wsl

(* A write command as an argv: single-tool commands exec
   directly everywhere; the two Linux flag forms keep the
   historical /bin/sh -c shape. *)
let argv_of_command command =
  match String.split_on_char ' ' command with
  | [ single ] -> [| single |]
  | _ -> [| "/bin/sh"; "-c"; command |]
end

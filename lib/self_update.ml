(* /update self-update engine (user 2027-01-01): updates ONLY
   ococ's own GitHub Releases (main binary + lite16/10 +
   sqrequest + plugins), never upstream opencode. The original
   /update dialog shape is kept in the TUI, but its check/apply
   target ococ latest instead of opencode.ai (user ruling:
   do not point at the original).
   Mechanism mirrors install.sh: prebuilt Release assets only,
   no source compile, no checksum verification, no GitHub API
   (latest resolved through the releases/latest redirect).
   Atomic replace (temp file + rename in the same directory, a
   running binary is never truncated); on failure the previous
   files are restored from backups. Plugin enable/disable state
   is untouched -- updating a plugin never enables it.
   Test hooks (also useful for mirrors):
   OCOC_UPDATE_BASE_URL  default https://github.com/layola13/ococ
   OCOC_UPDATE_BIN_DIR   default ~/.local/bin
   OCOC_UPDATE_CONFIG_DIR default OPENCODE_CONFIG_DIR or
                          $XDG_CONFIG_HOME/opencode or ~/.config/opencode
   OCOC_UPDATE_CURRENT   internal version override *)

let current_internal = "0.1.267"
let upstream_version = "2.6.6"

let known_plugins =
  [ "cxu"; "cxu-savmtool"; "cxu-web"; "swarm"; "savm-safe";
    "priten-rule"; "openairouter" ]

type action =
  | All
  | Main of string option (* target internal version *)
  | Plugins
  | Plugin of string
  | Check
  | Status
  | Cancel
  | Help

let usage =
  "/update [all|main [version]|plugins|plugin <name>|check|status|cancel]\n\
   No argument updates everything (main + lite16/10 + sqrequest + plugins) \
   to the latest ococ release. check only reports, status shows the last \
   check/result."

(* Accept 0.1.251, v0.1.251, v2.6.6-0.1.251, 251. *)
let normalize_version raw =
  let raw = String.trim raw in
  let raw =
    if String.starts_with ~prefix:"v" raw then
      String.sub raw 1 (String.length raw - 1)
    else raw
  in
  let raw =
    match String.rindex_opt raw '-' with
    | Some i -> String.sub raw (i + 1) (String.length raw - i - 1)
    | None -> raw
  in
  if
    String.length raw > 0
    && String.for_all (fun c -> c >= '0' && c <= '9') raw
  then Some ("0.1." ^ raw)
  else if
    String.length raw > 4
    && String.for_all (fun c -> (c >= '0' && c <= '9') || c = '.') raw
  then Some raw
  else None

let parse_args args =
  let words =
    String.split_on_char ' ' (String.trim args)
    |> List.filter (fun w -> w <> "")
  in
  match words with
  | [] | [ "all" ] -> Ok All
  | [ "main" ] -> Ok (Main None)
  | [ "main"; version ] -> (
      match normalize_version version with
      | Some v -> Ok (Main (Some v))
      | None -> Error ("Unknown version: " ^ version ^ "\n" ^ usage))
  | [ version ] when normalize_version version <> None ->
      Ok (Main (normalize_version version))
  | [ "plugins" ] -> Ok Plugins
  | [ "plugin"; name ] ->
      if List.mem name known_plugins then Ok (Plugin name)
      else
        Error
          ("Unknown plugin: " ^ name ^ " (known: "
          ^ String.concat ", " known_plugins ^ ")")
  | [ "check" ] -> Ok Check
  | [ "status" ] -> Ok Status
  | [ "cancel" ] -> Ok Cancel
  | [ "help" ] | [ "--help" ] | [ "-h" ] -> Ok Help
  | _ -> Error usage

let env_or name default =
  match Sys.getenv_opt name with
  | Some value when value <> "" -> value
  | _ -> default

let base_url () =
  env_or "OCOC_UPDATE_BASE_URL" "https://github.com/layola13/ococ"

let current_version () =
  env_or "OCOC_UPDATE_CURRENT" current_internal

let home_dir () = env_or "HOME" "/tmp"

let bin_dir () =
  env_or "OCOC_UPDATE_BIN_DIR"
    (Filename.concat (Filename.concat (home_dir ()) ".local") "bin")

let config_dir () =
  match Sys.getenv_opt "OCOC_UPDATE_CONFIG_DIR" with
  | Some value when value <> "" -> value
  | _ -> (
      match Sys.getenv_opt "OPENCODE_CONFIG_DIR" with
      | Some value when value <> "" -> value
      | _ ->
          let xdg =
            env_or "XDG_CONFIG_HOME"
              (Filename.concat (home_dir ()) ".config")
          in
          Filename.concat xdg "opencode")

let platform () =
  let arch = Platform.arch in
  if Platform.is_darwin then
    if arch = "arm64" then Ok "darwin-arm64"
    else Error ("Unsupported platform: darwin-" ^ arch)
  else if Platform.is_linux then
    if arch = "x64" then Ok "linux-x64"
    else if arch = "arm64" then Ok "linux-arm64"
    else Error ("Unsupported platform: linux-" ^ arch)
  else Error "Self-update is not supported on this platform yet; download the release manually."

(* ---------- subprocess helpers ---------- *)

let run_capture argv =
  let read_fd, write_fd = Unix.pipe () in
  let pid =
    Unix.create_process argv.(0) argv Unix.stdin write_fd write_fd
  in
  Unix.close write_fd;
  let buf = Buffer.create 4096 in
  let chunk = Bytes.create 4096 in
  let rec loop () =
    match Unix.read read_fd chunk 0 4096 with
    | 0 -> ()
    | n ->
        Buffer.add_subbytes buf chunk 0 n;
        loop ()
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ()
  in
  loop ();
  Unix.close read_fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with
    | Unix.WEXITED code -> code
    | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> -1
  in
  (code, Buffer.contents buf)

let cancelled = ref false
let cancel () = cancelled := true

let curl_download ~url ~dest =
  if !cancelled then Error "Update cancelled."
  else
    let code, out =
      run_capture
        [| "curl"; "-fL"; "--retry"; "3"; "-A"; "ococ-installer";
           "-o"; dest; url |]
    in
    if code = 0 then Ok ()
    else
      Error
        (Printf.sprintf "Download failed (%s): %s" url
           (String.trim out))

(* Latest tag through the redirect, no GitHub API (install.sh).
   [fetch] returns the effective URL after redirects. *)
let latest_tag_with fetch =
  match fetch (base_url () ^ "/releases/latest") with
  | Error _ ->
      Error
        "Could not check for updates (network unreachable?). Nothing was changed."
  | Ok out ->
    let url = String.trim out in
    match String.rindex_opt url '/' with
    | Some i ->
        let tag = String.sub url (i + 1) (String.length url - i - 1) in
        if tag = "" then Error "Could not resolve the latest ococ release."
        else Ok tag
    | None -> Error "Could not resolve the latest ococ release."

let latest_tag () =
  latest_tag_with (fun url ->
      let code, out =
        run_capture
          [| "curl"; "-fsSL"; "-A"; "ococ-installer"; "-o"; "/dev/null";
             "-w"; "%{url_effective}"; url |]
      in
      if code = 0 then Ok out else Error "curl failed")

let tag_of_version version = "v" ^ upstream_version ^ "-" ^ version

let version_of_tag tag =
  match normalize_version tag with
  | Some version -> version
  | None -> tag

let compare_versions a b =
  let parts v =
    String.split_on_char '.' v
    |> List.map (fun p -> Option.value (int_of_string_opt p) ~default:0)
  in
  compare (parts a) (parts b)

(* ---------- filesystem helpers ---------- *)

let rec mkdir_p dir =
  if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
    mkdir_p (Filename.dirname dir);
    try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

let read_file path =
  try
    let ic = open_in_bin path in
    let content = really_input_string ic (in_channel_length ic) in
    close_in ic;
    Some content
  with _ -> None

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let rec remove_tree path =
  if Sys.file_exists path then
    if Sys.is_directory path then begin
      Array.iter
        (fun name -> remove_tree (Filename.concat path name))
        (Sys.readdir path);
      Unix.rmdir path
    end
    else Unix.unlink path

let copy_file src dest =
  let ic = open_in_bin src in
  let oc = open_out_bin dest in
  let chunk = Bytes.create 65536 in
  let rec loop () =
    match input ic chunk 0 65536 with
    | 0 -> ()
    | n ->
        output oc chunk 0 n;
        loop ()
  in
  loop ();
  close_in ic;
  close_out oc

(* Atomic install: copy beside the destination, chmod, rename.
   A running binary keeps its old inode; never truncated. *)
let install_file ~src ~dest =
  mkdir_p (Filename.dirname dest);
  let tmp =
    Printf.sprintf "%s.tmp-%d" dest (Unix.getpid ())
  in
  (try Unix.unlink tmp with _ -> ());
  copy_file src tmp;
  Unix.chmod tmp 0o755;
  Unix.rename tmp dest

let extract_tar ~archive ~dir =
  mkdir_p dir;
  let code, out =
    run_capture [| "tar"; "-xzf"; archive; "-C"; dir |]
  in
  if code = 0 then Ok ()
  else Error ("Could not unpack " ^ Filename.basename archive ^ ": " ^ String.trim out)

let find_file dir names =
  let rec walk path =
    if Sys.file_exists path && not (Sys.is_directory path) then
      if List.mem (Filename.basename path) names then Some path else None
    else if Sys.file_exists path then
      Array.fold_left
        (fun acc name ->
          match acc with
          | Some _ -> acc
          | None -> walk (Filename.concat path name))
        None (Sys.readdir path)
    else None
  in
  walk dir

(* ---------- status file ---------- *)

let status_path () = Filename.concat (config_dir ()) "update-status.json"

let record_status ~result ~from_version ~to_version =
  mkdir_p (config_dir ());
  let json =
    Json.Object
      [ ("at", Json.Number (string_of_float (Unix.gettimeofday ())));
        ("result", Json.String result);
        ("from", Json.String from_version);
        ("to", Json.String to_version) ]
  in
  try write_file (status_path ()) (Json.to_string json) with _ -> ()

let status_lines () =
  match read_file (status_path ()) with
  | None -> [ "No update check recorded yet. Run /update check." ]
  | Some content -> (
      match Json.parse content with
      | Ok json ->
          let get key =
            match Json.find key json with
            | Some (Json.String value) -> value
            | Some (Json.Number value) -> value
            | _ -> "?"
          in
          [ Printf.sprintf "Last update: %s (%s -> %s) at %s"
              (get "result") (get "from") (get "to") (get "at");
            "Current: ococ " ^ current_version ();
            "Release: " ^ base_url () ^ "/releases/latest" ]
      | Error _ -> [ "Update status file is unreadable." ])

(* Slash ghost hint state (user 2027-01-02): derived from the
   last recorded check only -- never a network call on the
   render path. Mtime-cached so prompt_lines can ask every
   frame. "update:available" when the recorded target is
   newer than the running version, "update:current" when a
   check/install settled at or below it, [] when unknown. *)
let hint_cache : (string * float * string list) option ref = ref None

let hint_state () =
  let path = status_path () in
  let mtime =
    try (Unix.stat path).Unix.st_mtime with _ -> -1.
  in
  match !hint_cache with
  | Some (cached_path, cached_mtime, state)
    when cached_path = path && cached_mtime = mtime ->
      state
  | _ ->
      let state =
        match read_file path with
        | None -> []
        | Some content -> (
            match Json.parse content with
            | Ok json -> (
                match
                  ( Json.find "result" json,
                    Json.find "to" json )
                with
                | Some (Json.String result), Some (Json.String target)
                  when result = "checked" || result = "installed" ->
                    if compare_versions target (current_version ()) > 0
                    then [ "update:available" ]
                    else [ "update:current" ]
                | _ -> [])
            | Error _ -> [])
      in
      hint_cache := Some (path, mtime, state);
      state

(* ---------- check ---------- *)

let plugin_version name =
  let path =
    Filename.concat
      (Filename.concat (Filename.concat (config_dir ()) "plugins") name)
      "VERSION"
  in
  match read_file path with
  | Some content -> String.trim content
  | None -> "not installed"

let check_lines () =
  match latest_tag () with
  | Error message -> Error message
  | Ok tag ->
      let latest = version_of_tag tag in
      let current = current_version () in
      record_status ~result:"checked" ~from_version:current
        ~to_version:latest;
      let main_line =
        if compare_versions latest current > 0 then
          Printf.sprintf "ococ %s -> %s available (/update to install)"
            current latest
        else Printf.sprintf "ococ %s is up to date" current
      in
      Ok
        (main_line
        :: List.map
             (fun name ->
               Printf.sprintf "plugin %s %s -> %s" name
                 (plugin_version name) latest)
             known_plugins
        @ [ "Release: " ^ base_url () ^ "/releases/tag/" ^ tag ])

(* Latest internal version for the startup toast; None when
   current, disabled, or unreachable. Never auto-installs. *)
let latest_available () =
  if
    match Sys.getenv_opt "OPENCODE_DISABLE_AUTOUPDATE" with
    | Some value -> List.mem (String.lowercase_ascii value) [ "1"; "true" ]
    | None -> false
  then None
  else
    match latest_tag () with
    | Ok tag ->
        let latest = version_of_tag tag in
        if compare_versions latest (current_version ()) > 0 then
          Some latest
        else None
    | Error _ -> None

(* ---------- install ---------- *)

type backup = { dest : string; saved : string option }

let backup_file dest =
  if Sys.file_exists dest then begin
    let saved =
      Printf.sprintf "%s.bak-%d" dest (Unix.getpid ())
    in
    copy_file dest saved;
    { dest; saved = Some saved }
  end
  else { dest; saved = None }

let restore_backups backups =
  List.iter
    (fun backup ->
      match backup.saved with
      | Some saved ->
          (try install_file ~src:saved ~dest:backup.dest with _ -> ());
          (try Unix.unlink saved with _ -> ())
      | None -> (try Unix.unlink backup.dest with _ -> ()))
    backups

let drop_backups backups =
  List.iter
    (fun backup ->
      match backup.saved with
      | Some saved -> (try Unix.unlink saved with _ -> ())
      | None -> ())
    backups

let verify_binary path =
  let code, _ = run_capture [| path; "--version" |] in
  code = 0

let install_main ~progress ~tag ~version ~tmp =
  match platform () with
  | Error message -> Error message
  | Ok plat ->
      let base = base_url () ^ "/releases/download/" ^ tag in
      let bin = bin_dir () in
      mkdir_p bin;
      let jobs =
        [ (Printf.sprintf "opencode-%s.tar.gz" plat, true,
           [ ("opencode", Filename.concat bin "opencode");
             ("opencode", Filename.concat bin "ococ");
             ("opencode", Filename.concat bin "cxu");
             ("sqrequest", Filename.concat bin "sqrequest") ]);
          (Printf.sprintf "opencode-%s-lite16m.tar.gz" plat, false,
           [ ("opencode", Filename.concat bin "ococ16");
             ("opencode-fast", Filename.concat bin "ococ16") ]);
          (Printf.sprintf "opencode-%s-lite10m.tar.gz" plat, false,
           [ ("opencode", Filename.concat bin "ococ10");
             ("opencode-fast", Filename.concat bin "ococ10") ]) ]
      in
      let backups = ref [] in
      let rec go = function
        | [] -> Ok ()
        | (asset, required, targets) :: rest ->
            if !cancelled then Error "Update cancelled."
            else begin
              progress ("Downloading " ^ asset ^ "…");
              let archive = Filename.concat tmp asset in
              match curl_download ~url:(base ^ "/" ^ asset) ~dest:archive with
              | Error message ->
                  if required then Error message
                  else begin
                    progress ("Skipped " ^ asset ^ " (not in this release)");
                    go rest
                  end
              | Ok () -> (
                  let dir = Filename.concat tmp (asset ^ ".d") in
                  match extract_tar ~archive ~dir with
                  | Error message -> Error message
                  | Ok () ->
                      (* first matching target name wins per dest *)
                      let seen = ref [] in
                      let rec place = function
                        | [] -> Ok ()
                        | (name, dest) :: more ->
                            if List.mem dest !seen then place more
                            else (
                              match find_file dir [ name ] with
                              | None -> place more
                              | Some src ->
                                  if name = "opencode" && not (verify_binary src)
                                  then
                                    Error
                                      "Downloaded binary does not run; keeping the current version."
                                  else begin
                                    seen := dest :: !seen;
                                    backups := backup_file dest :: !backups;
                                    install_file ~src ~dest;
                                    progress
                                      ("Installed " ^ Filename.basename dest
                                      ^ " " ^ version);
                                    place more
                                  end)
                      in
                      match place targets with
                      | Error message -> Error message
                      | Ok () -> go rest)
            end
      in
      (match go jobs with
       | Ok () ->
           (* ococ alias beside opencode, like install.sh *)
           let ococ = Filename.concat bin "ococ" in
           (try Unix.unlink ococ with _ -> ());
           (try Unix.symlink "opencode" ococ with _ -> ());
           drop_backups !backups;
           Ok ()
       | Error message ->
           restore_backups !backups;
           Error (message ^ " Rolled back to the previous version."))

let install_plugin ~progress ~tag ~version ~tmp name =
  match platform () with
  | Error message -> Error message
  | Ok plat ->
      let asset =
        Printf.sprintf "%s-plugin-%s-%s.tgz" name version plat
      in
      progress ("Downloading " ^ asset ^ "…");
      let archive = Filename.concat tmp asset in
      let url = base_url () ^ "/releases/download/" ^ tag ^ "/" ^ asset in
      match curl_download ~url ~dest:archive with
      | Error message -> Error message
      | Ok () -> (
          let dir = Filename.concat tmp (asset ^ ".d") in
          match extract_tar ~archive ~dir with
          | Error message -> Error message
          | Ok () ->
              let source =
                let nested = Filename.concat dir name in
                if Sys.file_exists nested && Sys.is_directory nested then
                  nested
                else dir
              in
              let plugins_dir =
                Filename.concat (config_dir ()) "plugins"
              in
              mkdir_p plugins_dir;
              let dest = Filename.concat plugins_dir name in
              let staged =
                Printf.sprintf "%s.tmp-%d" dest (Unix.getpid ())
              in
              remove_tree staged;
              let code, out =
                run_capture [| "cp"; "-R"; source; staged |]
              in
              if code <> 0 then
                Error ("Could not stage plugin " ^ name ^ ": " ^ String.trim out)
              else
                let installed_version =
                  match
                    read_file (Filename.concat staged "VERSION")
                  with
                  | Some content -> String.trim content
                  | None -> "unknown"
                in
                if installed_version <> version then begin
                  remove_tree staged;
                  Error
                    (Printf.sprintf
                       "Plugin %s version mismatch: package is %s, expected %s. Keeping the current plugin."
                       name installed_version version)
                end
                else begin
                  let saved =
                    Printf.sprintf "%s.bak-%d" dest (Unix.getpid ())
                  in
                  remove_tree saved;
                  let had_old = Sys.file_exists dest in
                  if had_old then Unix.rename dest saved;
                  (try Unix.rename staged dest
                   with exn ->
                     if had_old then
                       (try Unix.rename saved dest with _ -> ());
                     raise exn);
                  remove_tree saved;
                  (* old singular plugin/ residue, like install.sh *)
                  remove_tree
                    (Filename.concat
                       (Filename.concat (config_dir ()) "plugin")
                       name);
                  progress ("Installed plugin " ^ name ^ " " ^ version);
                  Ok ()
                end)

let with_tmp f =
  let tmp =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "ococ-update-%d" (Unix.getpid ()))
  in
  remove_tree tmp;
  mkdir_p tmp;
  let result = try f tmp with exn -> Error (Printexc.to_string exn) in
  remove_tree tmp;
  result

let run ~progress action =
  cancelled := false;
  match action with
  | Help -> Ok [ usage ]
  | Status -> Ok (status_lines ())
  | Cancel ->
      cancel ();
      Ok [ "Update cancellation requested." ]
  | Check -> check_lines ()
  | All | Main _ | Plugins | Plugin _ -> (
      let target =
        match action with
        | Main (Some version) -> Ok (tag_of_version version, version)
        | _ -> (
            match latest_tag () with
            | Ok tag -> Ok (tag, version_of_tag tag)
            | Error message -> Error message)
      in
      match target with
      | Error message -> Error message
      | Ok (tag, version) ->
          let current = current_version () in
          let result =
            with_tmp (fun tmp ->
                let main_step () =
                  match action with
                  | All | Main _ ->
                      install_main ~progress ~tag ~version ~tmp
                  | _ -> Ok ()
                in
                let plugin_step () =
                  match action with
                  | All | Plugins ->
                      let rec go = function
                        | [] -> Ok ()
                        | name :: rest -> (
                            match
                              install_plugin ~progress ~tag ~version ~tmp
                                name
                            with
                            | Ok () -> go rest
                            | Error message -> Error message)
                      in
                      go known_plugins
                  | Plugin name ->
                      install_plugin ~progress ~tag ~version ~tmp name
                  | _ -> Ok ()
                in
                match main_step () with
                | Error message -> Error message
                | Ok () -> plugin_step ())
          in
          (match result with
           | Ok () ->
               record_status ~result:"installed" ~from_version:current
                 ~to_version:version;
               Ok
                 [ Printf.sprintf
                     "Updated ococ %s -> %s. Restart to use the new version; this session is kept."
                     current version ]
           | Error message ->
               record_status ~result:"failed" ~from_version:current
                 ~to_version:version;
               Error message))

let run_args ~progress args =
  match parse_args args with
  | Error message -> Error message
  | Ok action -> run ~progress action

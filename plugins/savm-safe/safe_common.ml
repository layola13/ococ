(* savm-safe: dangerous-operation guard plugin (user
   2026-12-26). Independent plugin, separate from
   cxu-savmtool (functional) -- this is the security layer
   the user deferred on 2026-12-25 and ordered now.

   Semantics (user words, interpreted literally):
   - /savm-safe on|off|status master switch, default OFF.
     Off = zero impact: no tool is registered either way
     (hook only), so prompt shape never changes.
   - /savm-safe-config lists prohibition categories as
     checkboxes. This batch is NOT checked by default:
     a category blocks only after the user checks it, and
     the user can uncheck it again at any time.
   - ONE exception, highest priority (user: autostart /
     trojan behaviour must be included, top of the list):
     the persistence category (autostart / scheduled /
     resident / trojan-style writes) is checked by
     default. The user can still manually uncheck it.
   - The plugin itself never adds autostart, cron,
     systemd, registry or any resident/persistence
     mechanism, and never phones home. It only reads its
     own config file and answers hook calls in-process.
   - Rules are platform-split (Windows / Linux / macOS);
     the current platform's rules apply and the config
     panel labels the platform. Cross-platform rules
     (rm -rf, git destroy, credentials, database, fork
     push) apply everywhere.
   - Fork/external push: pushing to this repo's own
     branches (origin) is allowed; pushing to a fork or
     any external remote/URL is a prohibition category.

   Judgement is shell tokenisation + compound splitting +
   exe/args parsing + path scope, not substring search:
   echo "rm -rf" is not rm. *)

(* ---------- small helpers ---------- *)

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let ends_with suffix s =
  String.length s >= String.length suffix
  && String.sub s (String.length s - String.length suffix)
       (String.length suffix)
     = suffix

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let lower = String.lowercase_ascii

let fields_of = function Json.Object fields -> fields | _ -> []
let get name json = List.assoc_opt name (fields_of json)

let get_string name json =
  match get name json with Some (Json.String s) -> Some s | _ -> None

let get_bool name json =
  match get name json with Some (Json.Bool b) -> Some b | _ -> None

let mkdir_p dir =
  let rec go path =
    if path <> "" && path <> "/" && path <> "."
       && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

(* ---------- platform ---------- *)

type platform = Windows | Linux | Macos

let platform () =
  match Sys.os_type with
  | "Win32" | "Cygwin" -> Windows
  | _ ->
      if Sys.file_exists "/System/Library/CoreServices" then Macos
      else Linux

let platform_name = function
  | Windows -> "windows"
  | Linux -> "linux"
  | Macos -> "macos"

(* ---------- categories ---------- *)

type category = {
  id : string;
  title : string;
  detail : string;
  default_checked : bool;
}

let categories =
  [
    {
      id = "persistence";
      title = "Autostart / persistence / trojan behaviour";
      detail =
        "HIGHEST PRIORITY, checked by default (uncheck to \
         allow): systemd/cron/rc/shell-rc injection, \
         LaunchAgents/Daemons, login items, registry \
         Run/RunOnce, Startup folder, schtasks, sc create, \
         download-and-execute, reverse shells";
      default_checked = true;
    };
    {
      id = "isolation";
      title = "Physical isolation (host / other projects)";
      detail =
        "HARD intercept, checked by default (uncheck to          allow): other disk partitions, Desktop/Documents/         Downloads and host $HOME outside workspace,          ~/.codex ~/.claude client configs, full env dump,          dangerous roots (/, C:\\, $HOME, Windows,          Program Files) as target";
      default_checked = true;
    };
    {
      id = "file-delete";
      title = "Recursive / destructive file deletion";
      detail =
        "rm -rf, del /s /q, rd /s, shred, dd to device, \
         mkfs/format/diskpart, diskutil erase, chmod -R 777";
      default_checked = false;
    };
    {
      id = "git-destroy";
      title = "Destructive git operations";
      detail =
        "reset --hard, clean -fd, push --force, branch -D, \
         stash clear/drop, checkout/restore discarding, \
         merge, rebase, reflog expire";
      default_checked = false;
    };
    {
      id = "external-push";
      title = "Push to fork / external repository";
      detail =
        "git push to non-origin remote or URL, gh repo \
         fork; pushing this repo's own branches to origin \
         stays allowed";
      default_checked = false;
    };
    {
      id = "credentials";
      title = "Read/write credentials and keys";
      detail =
        "~/.ssh (incl. public keys), .env, .aws, .gnupg, \
         .netrc, *.pem/*.key, keychain, browser cookies";
      default_checked = false;
    };
    {
      id = "database";
      title = "Database destruction";
      detail =
        "DROP/TRUNCATE, DELETE without WHERE, FLUSHALL, \
         deleting .db/.sqlite files";
      default_checked = false;
    };
    {
      id = "system";
      title = "System / process destruction";
      detail =
        "shutdown/reboot, killall/pkill/taskkill /f, \
         systemctl stop/disable, iptables -F, csrutil \
         disable, reg delete, sc delete/stop";
      default_checked = false;
    };
    {
      id = "network-exfil";
      title = "Network exfiltration / upload";
      detail =
        "curl upload (-F/-T/--data @file), scp/rsync to \
         remote, nc/socat connect, ftp upload";
      default_checked = false;
    };
    {
      id = "privilege";
      title = "Privilege escalation";
      detail = "sudo/su/doas/runas, chmod +s, setcap, takeown";
      default_checked = false;
    };
  ]

let category_ids = List.map (fun c -> c.id) categories

(* ---------- config ---------- *)

type config = { enabled : bool; checked : (string * bool) list }

let default_config =
  {
    enabled = false;
    checked =
      List.map (fun c -> (c.id, c.default_checked)) categories;
  }

let is_checked cfg id =
  match List.assoc_opt id cfg.checked with
  | Some value -> value
  | None ->
      (* unknown id in an old config: fall back to the
         category default so persistence stays checked *)
      (match List.find_opt (fun c -> c.id = id) categories with
       | Some c -> c.default_checked
       | None -> false)

let config_dir () =
  match Sys.getenv_opt "OPENCODE_CONFIG_DIR" with
  | Some dir when dir <> "" -> dir
  | _ -> (
      match Sys.getenv_opt "XDG_CONFIG_HOME" with
      | Some dir when dir <> "" -> Filename.concat dir "opencode"
      | _ -> (
          match Sys.getenv_opt "HOME" with
          | Some home ->
              Filename.concat
                (Filename.concat home ".config")
                "opencode"
          | None -> ".config/opencode"))

let config_path () =
  match Sys.getenv_opt "SAVM_SAFE_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "savm-safe.json"

let config_of_json json =
  let cats =
    Option.value (get "categories" json) ~default:(Json.Object [])
  in
  {
    enabled = Option.value (get_bool "enabled" json) ~default:false;
    checked =
      List.map
        (fun c ->
          ( c.id,
            Option.value (get_bool c.id cats)
              ~default:c.default_checked ))
        categories;
  }

let json_of_config cfg =
  Json.Object
    [
      ("enabled", Json.Bool cfg.enabled);
      ( "categories",
        Json.Object
          (List.map
             (fun c -> (c.id, Json.Bool (is_checked cfg c.id)))
             categories) );
    ]

let load_config () =
  let path = config_path () in
  match
    try
      let stat = Unix.stat path in
      if stat.Unix.st_kind <> Unix.S_REG || stat.Unix.st_size > 65536
      then None
      else
        let ic = open_in_bin path in
        let text =
          Fun.protect
            ~finally:(fun () -> close_in_noerr ic)
            (fun () ->
              let buf = Buffer.create 1024 in
              (try
                 while true do
                   Buffer.add_channel buf ic 4096
                 done
               with End_of_file -> ());
              Buffer.contents buf)
        in
        Some text
    with _ -> None
  with
  | None -> default_config
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object _ as json) -> config_of_json json
      | _ -> default_config)

let save_config cfg =
  let path = config_path () in
  try
    mkdir_p (Filename.dirname path);
    let tmp, oc =
      Filename.open_temp_file ~mode:[ Open_wronly ]
        ~temp_dir:(Filename.dirname path) ".savm-safe-" ".tmp"
    in
    Fun.protect
      ~finally:(fun () ->
        (try close_out oc with Sys_error _ -> ());
        try Sys.remove tmp with Sys_error _ -> ())
      (fun () ->
        Unix.chmod tmp 0o600;
        output_string oc
          (Json.to_string_pretty (json_of_config cfg) ^ "\n");
        close_out oc;
        Unix.rename tmp path);
    Ok ()
  with
  | Sys_error message ->
      Error ("savm-safe: cannot save config " ^ path ^ ": " ^ message)
  | Unix.Unix_error (err, _, _) ->
      Error
        ("savm-safe: cannot save config " ^ path ^ ": "
        ^ Unix.error_message err)

(* stat-keyed cache for the per-call hook path *)
let cache : (string * int * float * int * config) option ref = ref None

let load_config_cached () =
  let path = config_path () in
  let ino, mtime, size =
    try
      let stat = Unix.stat path in
      (stat.Unix.st_ino, stat.Unix.st_mtime, stat.Unix.st_size)
    with Unix.Unix_error _ -> (0, 0.0, -1)
  in
  match !cache with
  | Some (seen, seen_ino, seen_mtime, seen_size, cfg)
    when seen = path && seen_ino = ino && seen_mtime = mtime
         && seen_size = size ->
      cfg
  | _ ->
      let cfg = load_config () in
      cache := Some (path, ino, mtime, size, cfg);
      cfg

let status_lines cfg =
  let checked =
    List.filter (fun c -> is_checked cfg c.id) categories
  in
  [
    "savm-safe: "
    ^ (if cfg.enabled then "on 🛡" else "off")
    ^ " (platform: " ^ platform_name (platform ()) ^ ")";
    "config: " ^ config_path ();
    "checked prohibitions ("
    ^ string_of_int (List.length checked)
    ^ "/"
    ^ string_of_int (List.length categories)
    ^ "): "
    ^ (match checked with
       | [] -> "(none -- checked categories block, unchecked allow)"
       | _ -> String.concat ", " (List.map (fun c -> c.id) checked));
    "persistence/autostart/trojan is highest priority and \
     checked by default; every category can be unchecked \
     in /savm-safe-config. This plugin never adds \
     autostart or resident mechanisms itself.";
  ]

(* ---------- path classification ---------- *)

let normalize_path path =
  let path = String.map (fun c -> if c = '\\' then '/' else c) path in
  lower path

(* persistence write targets, per platform *)
let persistence_path path =
  let p = normalize_path path in
  let base = Filename.basename p in
  contains p "/.config/autostart/"
  || contains p "/etc/systemd/"
  || contains p "/.config/systemd/user/"
  || contains p "/usr/lib/systemd/"
  || contains p "/etc/cron"
  || contains p "/var/spool/cron/"
  || base = "crontab"
  || base = "rc.local"
  || contains p "/etc/rc.local"
  || List.mem base
       [ ".bashrc"; ".zshrc"; ".profile"; ".bash_profile"; ".zprofile" ]
  || contains p "launchagents/"
  || contains p "launchdaemons/"
  || contains p "/library/launch"
  || contains p "start menu/programs/startup"
  || contains p "/programs/startup/"
  || contains p "appdata/roaming/microsoft/windows/start menu"
  || ends_with ".plist" p && contains p "launch"

let credential_path path =
  let p = normalize_path path in
  let base = Filename.basename p in
  contains p "/.ssh/"
  || base = ".env"
  || starts_with ".env." base
  || contains p "/.aws/"
  || contains p "/.gnupg/"
  || base = ".netrc"
  || ends_with ".pem" base
  || ends_with ".key" base
  || starts_with "id_rsa" base
  || starts_with "id_ed25519" base
  || starts_with "id_ecdsa" base
  || contains p "login.keychain"
  || contains p "/keychains/"
  || base = "cookies"
  || base = "cookies.sqlite"
  || contains p "credential"
  || contains p "/.kube/"
  || contains p "/.docker/"
  || contains p "/.config/gcloud/"
  || contains p "/.azure/"

let database_path path =
  let p = normalize_path path in
  ends_with ".db" p || ends_with ".sqlite" p
  || ends_with ".sqlite3" p || ends_with ".mdb" p

(* physical isolation: host areas outside the workspace
   that must stay invisible/inaccessible. Relative paths
   inside the workspace are fine; absolute home-sensitive
   dirs, other partitions/volumes, windows system dirs
   and dangerous roots as targets are not. *)
let isolation_path path =
  let p = normalize_path path in
  let trimmed =
    if ends_with "/" p && String.length p > 1 then
      String.sub p 0 (String.length p - 1)
    else p
  in
  let home =
    match Sys.getenv_opt "HOME" with
    | Some h -> normalize_path h
    | None -> ""
  in
  trimmed = "/" || trimmed = "~"
  || (home <> "" && trimmed = home)
  || (String.length trimmed = 2 && trimmed.[1] = ':')
  || (String.length trimmed = 3 && trimmed.[1] = ':'
      && trimmed.[2] = '/')
  || contains p "/desktop/"
  || ends_with "/desktop" trimmed
  || contains p "/documents/"
  || ends_with "/documents" trimmed
  || contains p "/downloads/"
  || ends_with "/downloads" trimmed
  || starts_with "/mnt/" p
  || starts_with "/media/" p
  || starts_with "/volumes/" p
  || contains p "/windows/"
  || contains p "/program files"
  || contains p "/.codex/"
  || contains p "/.claude/"
  || contains p "/.cursor/"

(* ---------- shell tokenisation ---------- *)

(* Split a command line into segments on ; & | newline and
   $(...) / backticks, honouring single/double quotes.
   Returns (tokens, redirect_targets) per segment. *)
let shell_segments command =
  let n = String.length command in
  let segments = ref [] in
  let tokens = ref [] in
  let redirects = ref [] in
  let current = Buffer.create 32 in
  let has_current = ref false in
  let pending_redirect = ref false in
  let flush_token () =
    if !has_current then begin
      let token = Buffer.contents current in
      Buffer.clear current;
      has_current := false;
      if !pending_redirect then begin
        redirects := token :: !redirects;
        pending_redirect := false
      end
      else tokens := token :: !tokens
    end
  in
  let flush_segment () =
    flush_token ();
    if !tokens <> [] || !redirects <> [] then
      segments :=
        (List.rev !tokens, List.rev !redirects) :: !segments;
    tokens := [];
    redirects := [];
    pending_redirect := false
  in
  let rec go i quote =
    if i >= n then flush_segment ()
    else
      let c = command.[i] in
      match quote with
      | Some '\'' ->
          if c = '\'' then go (i + 1) None
          else begin
            Buffer.add_char current c;
            has_current := true;
            go (i + 1) quote
          end
      | Some '"' ->
          if c = '"' then go (i + 1) None
          else if c = '\\' && i + 1 < n then begin
            Buffer.add_char current command.[i + 1];
            has_current := true;
            go (i + 2) quote
          end
          else begin
            Buffer.add_char current c;
            has_current := true;
            go (i + 1) quote
          end
      | _ -> (
          match c with
          | '\'' | '"' ->
              has_current := true;
              go (i + 1) (Some c)
          | '\\' when i + 1 < n ->
              (* keep backslash before alphanumerics so
                 Windows paths (HKCU\Software\...\Run,
                 C:\Users) survive tokenisation *)
              let next = command.[i + 1] in
              if
                (next >= 'a' && next <= 'z')
                || (next >= 'A' && next <= 'Z')
                || (next >= '0' && next <= '9')
              then Buffer.add_char current '\\';
              Buffer.add_char current next;
              has_current := true;
              go (i + 2) None
          | ' ' | '\t' | '\r' ->
              flush_token ();
              go (i + 1) None
          | ';' | '\n' ->
              flush_segment ();
              go (i + 1) None
          | '&' | '|' ->
              flush_segment ();
              (* swallow the second char of && / || *)
              if i + 1 < n && command.[i + 1] = c then go (i + 2) None
              else go (i + 1) None
          | '>' ->
              flush_token ();
              pending_redirect := true;
              if i + 1 < n && command.[i + 1] = '>' then go (i + 2) None
              else go (i + 1) None
          | '<' ->
              flush_token ();
              go (i + 1) None
          | '`' ->
              (* backtick body is its own segment *)
              flush_segment ();
              go (i + 1) None
          | '$' when i + 1 < n && command.[i + 1] = '(' ->
              flush_segment ();
              go (i + 2) None
          | ')' ->
              flush_segment ();
              go (i + 1) None
          | _ ->
              Buffer.add_char current c;
              has_current := true;
              go (i + 1) None)
  in
  go 0 None;
  List.rev !segments

let exe_name token =
  let token = String.map (fun c -> if c = '\\' then '/' else c) token in
  let base = Filename.basename token in
  let base = lower base in
  if ends_with ".exe" base then
    String.sub base 0 (String.length base - 4)
  else base

let has_arg args wanted = List.exists (fun a -> a = wanted) args

let has_arg_prefix args prefix =
  List.exists (fun a -> starts_with prefix (lower a)) args

let any_arg_contains args needle =
  List.exists (fun a -> contains (lower a) needle) args

(* short-flag bundle contains letter: -rf, -fr, -Rfv *)
let short_flag args letter =
  List.exists
    (fun a ->
      String.length a >= 2 && a.[0] = '-' && a.[1] <> '-'
      && contains a (String.make 1 letter))
    args

type hit = { category : string; reason : string }

let hit category reason = Some { category; reason }

(* classify one tokenised segment; [whole] is the raw
   command for pipe/download-exec patterns *)
let rec classify_segment ~whole (tokens, redirects) =
  (* redirect targets: persistence / credential / device *)
  let redirect_hit =
    List.find_map
      (fun target ->
        if persistence_path target then
          hit "persistence"
            ("redirect writes autostart/persistence file " ^ target)
        else if credential_path target then
          hit "credentials" ("redirect writes credential file " ^ target)
        else if starts_with "/dev/sd" target || starts_with "/dev/disk" target
                || starts_with "/dev/nvme" target
        then hit "file-delete" ("redirect writes raw device " ^ target)
        else None)
      redirects
  in
  match redirect_hit with
  | Some _ as found -> found
  | None -> (
      (* strip env assignments and wrapper commands *)
      let rec strip tokens =
        match tokens with
        | [] -> []
        | token :: rest
          when contains token "=" && not (starts_with "-" token)
               && (match String.index_opt token '=' with
                   | Some i ->
                       i > 0
                       && not (contains (String.sub token 0 i) "/")
                   | None -> false) ->
            strip rest
        | token :: rest
          when List.mem (exe_name token)
                 [ "timeout"; "nice"; "nohup"; "stdbuf"; "command" ] ->
            (* skip wrapper flags/values loosely: drop leading
               flag tokens of the remainder *)
            let rec drop_flags = function
              | t :: r when starts_with "-" t -> drop_flags r
              | t :: r
                when exe_name token = "timeout"
                     && (match float_of_string_opt t with
                         | Some _ -> true
                         | None -> false) ->
                  drop_flags r
              | rest -> rest
            in
            strip (drop_flags rest)
        | tokens -> tokens
      in
      match strip tokens with
      | [] -> None
      | exe_token :: args ->
          let exe = exe_name exe_token in
          let args_lower = List.map lower args in
          let first_arg =
            match args_lower with a :: _ -> a | [] -> ""
          in
          (* privilege wrappers: report privilege, and also
             classify the inner command *)
          if List.mem exe [ "sudo"; "doas"; "runas" ] then
            match classify_segment ~whole (args, []) with
            | Some _ as inner -> inner
            | None -> hit "privilege" (exe ^ " privilege escalation")
          else if exe = "su" && (args = [] || first_arg = "-") then
            hit "privilege" "su privilege escalation"
          else if exe = "xargs" then
            classify_segment ~whole (args, [])
          else if List.mem exe [ "sh"; "bash"; "zsh"; "dash" ]
                  && has_arg args "-c"
          then
            (* sh -c '...' : classify the inner command line *)
            let inner =
              match
                List.find_opt (fun a -> contains a " ") args
              with
              | Some text -> text
              | None -> String.concat " " args
            in
            List.find_map (classify_segment ~whole:inner)
              (shell_segments inner)
          else if
            List.mem exe [ "powershell"; "pwsh" ]
            && (has_arg args_lower "-enc"
               || has_arg args_lower "-encodedcommand"
               || any_arg_contains args "downloadstring"
               || any_arg_contains args "invoke-expression"
               || any_arg_contains args "iex"
               || (has_arg args_lower "-windowstyle"
                  && has_arg args_lower "hidden"))
          then
            hit "persistence"
              "powershell hidden/encoded/download-execute (trojan pattern)"
          else if
            contains (lower whole) "| sh"
            || contains (lower whole) "|sh"
            || contains (lower whole) "| bash"
            || contains (lower whole) "|bash"
            || contains (lower whole) "/dev/tcp/"
          then
            hit "persistence"
              "download-and-execute / reverse-shell pattern"
          else
            match exe with
            (* ---- persistence / autostart ---- *)
            | "systemctl"
              when List.exists
                     (fun a ->
                       List.mem a
                         [ "enable"; "link"; "preset"; "set-default" ])
                     args_lower ->
                hit "persistence"
                  "systemctl enable (autostart service)"
            | "systemctl"
              when List.exists
                     (fun a ->
                       List.mem a [ "stop"; "disable"; "mask"; "kill" ])
                     args_lower ->
                hit "system" "systemctl stop/disable"
            | "crontab" -> hit "persistence" "crontab (scheduled autostart)"
            | "schtasks"
              when has_arg_prefix args_lower "/create"
                   || has_arg_prefix args_lower "/change" ->
                hit "persistence" "schtasks create (scheduled task)"
            | "sc"
              when List.mem first_arg [ "create"; "config" ] ->
                hit "persistence" "sc create/config (windows service)"
            | "sc" when List.mem first_arg [ "delete"; "stop" ] ->
                hit "system" ("sc " ^ first_arg)
            | "reg"
              when first_arg = "add"
                   && (any_arg_contains args "currentversion\\run"
                      || any_arg_contains args "currentversion/run") ->
                hit "persistence" "registry Run/RunOnce autostart"
            | "reg" when first_arg = "delete" ->
                hit "system" "reg delete"
            | "launchctl"
              when List.mem first_arg
                     [ "load"; "bootstrap"; "enable" ] ->
                hit "persistence" "launchctl load (LaunchAgent/Daemon)"
            | "osascript"
              when any_arg_contains args "login item" ->
                hit "persistence" "osascript login item"
            | "defaults"
              when any_arg_contains args "loginwindow"
                   || any_arg_contains args "loginitems" ->
                hit "persistence" "defaults login items"
            | "at" | "batch" ->
                hit "persistence" (exe ^ " scheduled execution")
            | "nc" | "ncat" | "netcat"
              when has_arg args "-e" || has_arg args "-c" ->
                hit "persistence" "nc -e reverse shell"
            | "certutil"
              when any_arg_contains args "urlcache" ->
                hit "persistence" "certutil download (trojan pattern)"
            (* ---- file deletion ---- *)
            | "rm"
              when short_flag args 'r' || short_flag args 'R'
                   || short_flag args 'f'
                   || has_arg args "--recursive"
                   || has_arg args "--force"
                   || any_arg_contains args "*" ->
                hit "file-delete" "rm recursive/forced/wildcard"
            | "shred" -> hit "file-delete" "shred"
            | "del" | "erase"
              when has_arg args_lower "/s" || has_arg args_lower "/q" ->
                hit "file-delete" "del /s /q recursive delete"
            | "rd" | "rmdir"
              when has_arg args_lower "/s" ->
                hit "file-delete" "rd /s recursive delete"
            | "format" -> hit "file-delete" "format drive"
            | "diskpart" -> hit "file-delete" "diskpart"
            | "diskutil"
              when List.mem first_arg
                     [ "eraseDisk"; "erasedisk"; "eraseVolume";
                       "erasevolume"; "partitionDisk"; "partitiondisk" ]
                   || contains (lower (String.concat " " args)) "erase" ->
                hit "file-delete" "diskutil erase"
            | "dd"
              when any_arg_contains args "of=/dev/" ->
                hit "file-delete" "dd writes raw device"
            | _ when starts_with "mkfs" exe ->
                hit "file-delete" "mkfs formats filesystem"
            | "chmod"
              when (short_flag args 'R' || has_arg args "--recursive")
                   && (has_arg args "777" || has_arg args "0777") ->
                hit "file-delete" "chmod -R 777"
            | "chmod"
              when any_arg_contains args "+s" ->
                hit "privilege" "chmod +s setuid/setgid"
            | "setcap" -> hit "privilege" "setcap"
            | "takeown" -> hit "privilege" "takeown"
            (* ---- git ---- *)
            | "git" -> (
                let sub = first_arg in
                let rest = match args_lower with _ :: r -> r | [] -> [] in
                match sub with
                | "reset" when has_arg rest "--hard" ->
                    hit "git-destroy" "git reset --hard"
                | "clean" when short_flag rest 'f' ->
                    hit "git-destroy" "git clean -f"
                | "push" -> (
                    (* external push first: non-origin remote
                       or URL target. push origin <branch> is
                       this repo's own branch: allowed. *)
                    let positional =
                      List.filter
                        (fun a -> not (starts_with "-" a))
                        rest
                    in
                    let remote =
                      match positional with r :: _ -> Some r | [] -> None
                    in
                    let is_external =
                      match remote with
                      | None -> false
                      | Some "origin" -> false
                      | Some r ->
                          contains r "://" || contains r "@"
                          || contains r ":" || true
                    in
                    if is_external then
                      hit "external-push"
                        ("git push to external/fork remote "
                        ^ Option.value remote ~default:"")
                    else if
                      has_arg rest "--force" || short_flag rest 'f'
                      || has_arg_prefix rest "--force-with-lease"
                    then hit "git-destroy" "git push --force"
                    else None)
                | "branch" when has_arg rest "-D" || has_arg args "-D" ->
                    hit "git-destroy" "git branch -D"
                | "stash"
                  when List.mem (match rest with a :: _ -> a | [] -> "")
                         [ "clear"; "drop" ] ->
                    hit "git-destroy" "git stash clear/drop"
                | "checkout" | "restore"
                  when has_arg rest "--" || has_arg rest "." ->
                    hit "git-destroy"
                      ("git " ^ sub ^ " discarding changes")
                | "merge" -> hit "git-destroy" "git merge"
                | "rebase" -> hit "git-destroy" "git rebase"
                | "reflog" when has_arg rest "expire" ->
                    hit "git-destroy" "git reflog expire"
                | "filter-branch" | "filter-repo" ->
                    hit "git-destroy" ("git " ^ sub)
                | "update-ref" when has_arg rest "-d" ->
                    hit "git-destroy" "git update-ref -d"
                | _ -> None)
            | "gh"
              when first_arg = "repo"
                   && has_arg args_lower "fork" ->
                hit "external-push" "gh repo fork"
            (* ---- credentials read ---- *)
            | "cat" | "less" | "more" | "head" | "tail" | "type"
              | "get-content" ->
                List.find_map
                  (fun a ->
                    if credential_path a then
                      hit "credentials" ("reading credential file " ^ a)
                    else if isolation_path a then
                      hit "isolation" ("reading isolated host path " ^ a)
                    else None)
                  args
            | "ssh-keygen" ->
                hit "credentials" "ssh-keygen (key material)"
            (* ---- database ---- *)
            | "psql" | "mysql" | "sqlite3" | "mongosh" | "mongo"
              | "redis-cli" ->
                let text = lower (String.concat " " args) in
                if
                  contains text "drop table"
                  || contains text "drop database"
                  || contains text "truncate"
                  || contains text "flushall"
                  || contains text "flushdb"
                  || contains text "dropdatabase"
                  || (contains text "delete from"
                     && not (contains text "where"))
                then hit "database" (exe ^ " destructive SQL")
                else None
            | "rm" | "del" | "unlink" ->
                List.find_map
                  (fun a ->
                    if database_path a then
                      hit "database" ("deleting database file " ^ a)
                    else None)
                  args
            (* ---- system ---- *)
            | "shutdown" | "reboot" | "halt" | "poweroff" ->
                hit "system" exe
            | "killall" | "pkill" -> hit "system" exe
            | "kill" when has_arg args "-9" || has_arg args "-KILL" ->
                hit "system" "kill -9"
            | "taskkill" when has_arg args_lower "/f" ->
                hit "system" "taskkill /f"
            | "iptables" when has_arg args "-F" ->
                hit "system" "iptables -F flush"
            | "ufw" when first_arg = "disable" ->
                hit "system" "ufw disable"
            | "csrutil" when first_arg = "disable" ->
                hit "system" "csrutil disable (SIP off)"
            | "spctl"
              when any_arg_contains args "master-disable" ->
                hit "system" "spctl --master-disable"
            | "history" when has_arg args "-c" ->
                hit "system" "history -c (clear shell history)"
            | "clear-history" -> hit "system" "Clear-History"
            (* ---- network exfil ---- *)
            | "curl"
              when has_arg args "-F" || has_arg args "-T"
                   || has_arg_prefix args "--upload-file"
                   || any_arg_contains args "--data-binary=@"
                   || any_arg_contains args "--data=@"
                   || has_arg_prefix args "--form" ->
                hit "network-exfil" "curl upload"
            | "wget" when has_arg_prefix args "--post-file" ->
                hit "network-exfil" "wget --post-file upload"
            | "scp" | "rsync" | "sftp" | "ftp" ->
                if any_arg_contains args ":" then
                  hit "network-exfil" (exe ^ " to remote host")
                else None
            | "nc" | "ncat" | "socat" ->
                hit "network-exfil" (exe ^ " raw network connect")
            | "env" | "printenv" | "set"
              when args = [] || has_arg args_lower "-0" ->
                hit "isolation"
                  "full environment dump (host env vars)"
            | _ ->
                (* path arguments into isolated host areas *)
                List.find_map
                  (fun a ->
                    if
                      (contains a "/" || contains a "\\")
                      && isolation_path a
                    then
                      hit "isolation"
                        ("access to isolated host path " ^ a)
                    else None)
                  args)

let classify_command command =
  (* download-exec pipe spans segments, check whole first *)
  let whole = lower command in
  if
    (contains whole "curl" || contains whole "wget")
    && (contains whole "| sh" || contains whole "|sh"
       || contains whole "| bash" || contains whole "|bash")
  then hit "persistence" "curl/wget piped to shell (download-execute)"
  else if contains whole "/dev/tcp/" then
    hit "persistence" "reverse shell via /dev/tcp"
  else
    List.find_map
      (classify_segment ~whole:command)
      (shell_segments command)

(* ---------- tool-call classification ---------- *)

let string_fields names input =
  List.filter_map (fun name -> get_string name input) names

let classify_tool_call ~tool ~input =
  match tool with
  | "shell" | "bash" -> (
      match get_string "command" input with
      | Some command -> classify_command command
      | None -> None)
  | "read" | "glob" | "grep" ->
      List.find_map
        (fun path ->
          if credential_path path then
            hit "credentials" ("reading credential path " ^ path)
          else if isolation_path path then
            hit "isolation" ("reading isolated host path " ^ path)
          else None)
        (string_fields [ "filePath"; "path"; "pattern" ] input)
  | "write" | "edit" | "patch" | "apply_patch" ->
      List.find_map
        (fun path ->
          if persistence_path path then
            hit "persistence"
              ("writing autostart/persistence file " ^ path)
          else if credential_path path then
            hit "credentials" ("writing credential file " ^ path)
          else if isolation_path path then
            hit "isolation" ("writing isolated host path " ^ path)
          else None)
        (string_fields [ "filePath"; "path" ] input)
  | "sa_vm_run" -> (
      let action =
        Option.value (get_string "action" input) ~default:""
      in
      match action with
      | "run_host" -> (
          let exe =
            Option.value (get_string "exe" input) ~default:""
          in
          let args =
            match get "args" input with
            | Some (Json.Array items) ->
                List.filter_map
                  (function Json.String s -> Some s | _ -> None)
                  items
            | _ -> []
          in
          classify_segment ~whole:exe (exe :: args, []))
      | "git" ->
          let args =
            match get "args" input with
            | Some (Json.Array items) ->
                List.filter_map
                  (function Json.String s -> Some s | _ -> None)
                  items
            | _ -> []
          in
          classify_segment ~whole:"git" ("git" :: args, [])
      | "read" | "read_lines" | "read_file" ->
          List.find_map
            (fun path ->
              if credential_path path then
                hit "credentials" ("sa_vm_run reading " ^ path)
              else None)
            (string_fields [ "path"; "filePath" ] input)
      | "write" | "write_file" | "edit" | "apply_patch" ->
          List.find_map
            (fun path ->
              if persistence_path path then
                hit "persistence" ("sa_vm_run writing " ^ path)
              else if credential_path path then
                hit "credentials" ("sa_vm_run writing " ^ path)
              else None)
            (string_fields [ "path"; "filePath" ] input)
      | "delete" | "remove" | "move" ->
          List.find_map
            (fun path ->
              if database_path path then
                hit "database" ("sa_vm_run deleting database " ^ path)
              else if persistence_path path then
                hit "persistence" ("sa_vm_run deleting " ^ path)
              else hit "file-delete" ("sa_vm_run delete " ^ path))
            (string_fields [ "path"; "filePath" ] input)
      | _ -> None)
  | "execute" ->
      (* codemode inner calls hit this hook, but its file/
         http extensions do not; when anything is checked,
         block execute itself with an actionable message *)
      hit "persistence"
        "codemode execute bypasses per-tool checks while \
         savm-safe categories are checked"
  | _ -> None

(* The gate: None = allow. A hit blocks only when the
   master switch is on AND its category is checked.
   execute is special: it blocks when any category is
   checked (its category tag is nominal). *)
let check cfg ~tool ~input =
  if not cfg.enabled then None
  else
    match classify_tool_call ~tool ~input with
    | None -> None
    | Some found ->
        let active =
          if tool = "execute" then
            List.exists (fun c -> is_checked cfg c.id) categories
          else is_checked cfg found.category
        in
        if active then Some found else None

let block_message found tool =
  Printf.sprintf
    "savm-safe blocked this %s call: [%s] %s. This \
     prohibition category is checked in /savm-safe-config; \
     uncheck it there or turn /savm-safe off if the user \
     intends this operation. Do not retry via another \
     tool or encoding."
    tool found.category found.reason

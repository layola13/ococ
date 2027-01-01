(* cxu-web SSH workspace back-end (section 8).

   Real implementations behind the copied cxu front-end
   SSH contracts (sshUtils.ts / useWorkspaceFiles /
   useWorkspaceGitFiles / useTerminalSessions /
   SystemMetricsTopBarBadge):
   - HTTP: POST /api/ssh/{list-directory,read-file,
     write-file,create-file,create-directory,delete-path,
     rename-path,copy-path,preflight,ensure-agents,
     system-metrics,install-codex,config-hosts/probe},
     GET /api/ssh/config-hosts. Shapes mirror the local
     /api/workspace/* routes and the front-end parsers
     ({entries:[{fileName,isDirectory,isFile}]},
     {data:{...}} envelopes, {error} failures).
   - Git: ui/git/* with workspace {type:"ssh",command,
     cwd} metadata runs the same git argv on the remote
     host (Web_panel runner abstraction).
   - Terminal: command/exec with SSH workspace metadata
     runs the transcript command remotely; terminal/create
     with SSH metadata spawns ssh -tt in the local PTY.
   - fs/readFile|writeFile RPCs honour SSH metadata too.

   Security posture:
   - Gating is the caller's job and unchanged: these
     routes ride the same gated /api/ prefix (loopback or
     cxu credential) and the plugin registration secret
     as every other cxu-web route.
   - The user-supplied ssh command is tokenized and
     validated, then exec'd as argv directly -- never
     through a local shell. Options that execute local
     commands (ProxyCommand, LocalCommand,
     PermitLocalCommand, KnownHostsCommand,
     PKCS11Provider, SecurityKeyProvider) or open
     forwards/agent/X11 (-A/-X/-Y/-L/-R/-D/-W) are
     rejected; extra positional arguments (a remote
     command smuggled into the connection string) are
     rejected.
   - BatchMode=yes is forced: key/agent authentication
     only. No password is accepted by the API, nothing
     credential-shaped is persisted by this module, and
     the command string is never logged. Identity files
     are referenced by path only (-i / ssh_config), their
     contents are never read; ~/.ssh/config parsing
     returns alias/hostname/user/port only, never
     IdentityFile.
   - Remote scripts are fixed strings built here; every
     user path/cwd/argv word is POSIX single-quote
     escaped before it reaches the remote shell.
   - StrictHostKeyChecking defaults to accept-new (TOFU;
     a changed host key still fails) unless the user set
     it explicitly in the command.

   The ssh binary can be overridden with CXU_WEB_SSH_BIN
   (tests point it at a mock ssh); the config file with
   CXU_WEB_SSH_CONFIG. Remote hosts are assumed POSIX
   sh (Linux/macOS/BSD); a Windows remote shell is not
   supported and surfaces as remote script errors. *)

let obj fields = Json.Object fields
let s text = Json.String text
let bool value = Json.Bool value
let int_num value = Json.Number (string_of_int value)

let str_field name json =
  match Json.find name json with
  | Some (Json.String text) -> Some text
  | _ -> None

let str_field_default name default json =
  Option.value (str_field name json) ~default

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let contains_sub text needle =
  let text_len = String.length text in
  let needle_len = String.length needle in
  if needle_len = 0 then true
  else
    let rec go index =
      if index + needle_len > text_len then false
      else if String.sub text index needle_len = needle then true
      else go (index + 1)
    in
    go 0

let trim text =
  let length = String.length text in
  let first = ref 0 in
  while
    !first < length
    && (text.[!first] = ' ' || text.[!first] = '\n'
       || text.[!first] = '\r' || text.[!first] = '\t')
  do
    incr first
  done;
  let last = ref (length - 1) in
  while
    !last >= !first
    && (text.[!last] = ' ' || text.[!last] = '\n'
       || text.[!last] = '\r' || text.[!last] = '\t')
  do
    decr last
  done;
  if !last < !first then ""
  else String.sub text !first (!last - !first + 1)

(* --- base64 (same alphabet handling as Web_panel) --- *)

let base64_encode text =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let buf = Buffer.create ((String.length text + 2) / 3 * 4) in
  let rec go i =
    if i < String.length text then begin
      let a = Char.code text.[i] in
      let b =
        if i + 1 < String.length text then Char.code text.[i + 1]
        else 0
      in
      let c =
        if i + 2 < String.length text then Char.code text.[i + 2]
        else 0
      in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf
        (if i + 1 < String.length text then
           alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buf
        (if i + 2 < String.length text then alphabet.[c land 63]
         else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let base64_decode text =
  let value = function
    | 'A' .. 'Z' as c -> Char.code c - Char.code 'A'
    | 'a' .. 'z' as c -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' as c -> Char.code c - Char.code '0' + 52
    | '+' -> 62
    | '/' -> 63
    | _ -> -1
  in
  let clean =
    String.to_seq text
    |> Seq.filter (fun c -> value c >= 0 || c = '=')
    |> String.of_seq
  in
  let length = String.length clean in
  if length = 0 then Some ""
  else if length mod 4 <> 0 then None
  else
    let buffer = Buffer.create (length / 4 * 3) in
    let ok = ref true in
    for index = 0 to length / 4 - 1 do
      let chunk = String.sub clean (index * 4) 4 in
      let values =
        Array.init 4 (fun i ->
            if chunk.[i] = '=' then 0 else value chunk.[i])
      in
      if Array.exists (fun v -> v < 0) values then ok := false;
      Buffer.add_char buffer
        (Char.chr ((values.(0) lsl 2) lor (values.(1) lsr 4)));
      if chunk.[2] <> '=' then
        Buffer.add_char buffer
          (Char.chr
             (((values.(1) land 15) lsl 4) lor (values.(2) lsr 2)));
      if chunk.[3] <> '=' then
        Buffer.add_char buffer
          (Char.chr (((values.(2) land 3) lsl 6) lor values.(3)))
    done;
    if !ok then Some (Buffer.contents buffer) else None

(* --- ssh command parsing / validation --- *)

(* Shell-word tokenization for the connection string the
   user typed ("ssh -p 2222 -i ~/.ssh/id user@host").
   Single/double quotes and backslash escapes follow
   POSIX shell rules closely enough for paths with
   spaces; unterminated quotes are an error, never a
   guess. *)
let tokenize command =
  let length = String.length command in
  let tokens = ref [] in
  let current = Buffer.create 32 in
  let has_current = ref false in
  let flush () =
    if !has_current then begin
      tokens := Buffer.contents current :: !tokens;
      Buffer.clear current;
      has_current := false
    end
  in
  let rec go i quote =
    if i >= length then
      match quote with
      | Some _ -> Error "unterminated quote in SSH command"
      | None ->
          flush ();
          Ok (List.rev !tokens)
    else
      let c = command.[i] in
      match quote with
      | Some '\'' ->
          if c = '\'' then go (i + 1) None
          else begin
            Buffer.add_char current c;
            go (i + 1) quote
          end
      | Some '"' ->
          if c = '"' then go (i + 1) None
          else if
            c = '\\' && i + 1 < length
            && List.mem command.[i + 1] [ '"'; '\\'; '$'; '`' ]
          then begin
            Buffer.add_char current command.[i + 1];
            go (i + 2) quote
          end
          else begin
            Buffer.add_char current c;
            go (i + 1) quote
          end
      | _ ->
          if c = ' ' || c = '\t' || c = '\n' || c = '\r' then begin
            flush ();
            go (i + 1) None
          end
          else if c = '\'' || c = '"' then begin
            has_current := true;
            go (i + 1) (Some c)
          end
          else if c = '\\' && i + 1 < length then begin
            has_current := true;
            Buffer.add_char current command.[i + 1];
            go (i + 2) None
          end
          else begin
            has_current := true;
            Buffer.add_char current c;
            go (i + 1) None
          end
  in
  go 0 None

type target = {
  options : string list; (* validated user options, argv form *)
  destination : string;
  o_keys : string list; (* lowercased -o keys the user set *)
}

let ssh_binary () =
  match Sys.getenv_opt "CXU_WEB_SSH_BIN" with
  | Some bin when trim bin <> "" -> trim bin
  | _ -> "ssh"

let is_ssh_program token =
  let base =
    match String.rindex_opt token '/' with
    | Some i -> String.sub token (i + 1) (String.length token - i - 1)
    | None -> (
        match String.rindex_opt token '\\' with
        | Some i ->
            String.sub token (i + 1) (String.length token - i - 1)
        | None -> token)
  in
  let base = String.lowercase_ascii base in
  base = "ssh" || base = "ssh.exe"

(* -o keys that run local commands or load local code;
   rejected outright (see header). *)
let denied_o_keys =
  [ "proxycommand"; "localcommand"; "permitlocalcommand";
    "knownhostscommand"; "pkcs11provider";
    "securitykeyprovider"; "xauthlocation" ]

let o_key_of value =
  let value = trim value in
  let stop =
    let rec find i =
      if i >= String.length value then i
      else if value.[i] = '=' || value.[i] = ' ' || value.[i] = '\t'
      then i
      else find (i + 1)
    in
    find 0
  in
  String.lowercase_ascii (String.sub value 0 stop)

let valid_destination destination =
  let length = String.length destination in
  if length = 0 || length > 255 || destination.[0] = '-' then false
  else
    let ok_char c =
      (c >= 'a' && c <= 'z')
      || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9')
      || List.mem c [ '.'; '-'; '_'; '@'; '%'; '+'; ':'; '['; ']' ]
    in
    let rec go i = i >= length || (ok_char destination.[i] && go (i + 1)) in
    go 0
    && not (contains_sub destination "..@")
    && destination.[length - 1] <> '@'

(* ssh://[user@]host[:port] URI form -> options+destination *)
let parse_uri uri =
  let rest = String.sub uri 6 (String.length uri - 6) in
  let rest =
    match String.index_opt rest '/' with
    | Some i -> String.sub rest 0 i
    | None -> rest
  in
  if rest = "" then Error "SSH command is missing a host"
  else
    let user_host, port =
      if starts_with "[" rest then
        match String.index_opt rest ']' with
        | Some close ->
            let host = String.sub rest 0 (close + 1) in
            let tail =
              String.sub rest (close + 1)
                (String.length rest - close - 1)
            in
            if starts_with ":" tail then
              ( host,
                Some
                  (String.sub tail 1 (String.length tail - 1)) )
            else (host, None)
        | None -> (rest, None)
      else
        match String.rindex_opt rest ':' with
        | Some i
          when i + 1 < String.length rest
               && (let p =
                     String.sub rest (i + 1)
                       (String.length rest - i - 1)
                   in
                   p <> ""
                   && String.for_all
                        (fun c -> c >= '0' && c <= '9')
                        p) ->
            ( String.sub rest 0 i,
              Some
                (String.sub rest (i + 1)
                   (String.length rest - i - 1)) )
        | _ -> (rest, None)
    in
    if not (valid_destination user_host) then
      Error ("invalid SSH destination: " ^ user_host)
    else
      match port with
      | None -> Ok ([], user_host)
      | Some port -> (
          match int_of_string_opt port with
          | Some n when n >= 1 && n <= 65535 ->
              Ok ([ "-p"; port ], user_host)
          | _ -> Error ("invalid SSH port: " ^ port))

let parse_command command =
  let command = trim command in
  if command = "" then Error "SSH command is required"
  else if String.length command > 4096 then
    Error "SSH command is too long"
  else
    match tokenize command with
    | Error _ as error -> error
    | Ok [] -> Error "SSH command is required"
    | Ok (program :: rest) ->
        if not (is_ssh_program program) then
          Error "SSH workspace command must start with ssh"
        else
          (* value options we accept; everything else that
             takes a value or changes the session shape is
             rejected by name so the user sees why *)
          let value_options =
            [ 'p'; 'i'; 'l'; 'o'; 'F'; 'J'; 'c'; 'm'; 'b' ]
          in
          let flag_options = [ 'v'; 'q'; 'C'; '4'; '6'; 'a'; 'x'; 'k' ] in
          let rec walk options o_keys = function
            | [] -> Error "SSH command is missing a host"
            | token :: tail ->
                if starts_with "ssh://" token then
                  match parse_uri token with
                  | Error _ as error -> error
                  | Ok (uri_options, destination) ->
                      if tail <> [] then
                        Error
                          "SSH workspace command must not carry a \
                           remote command"
                      else
                        Ok
                          { options =
                              List.rev options @ uri_options;
                            destination; o_keys }
                else if
                  String.length token >= 2 && token.[0] = '-'
                  && token.[1] <> '-'
                then
                  (* one token may bundle flags and end in a
                     value option, attached or separate *)
                  let chars =
                    String.sub token 1 (String.length token - 1)
                  in
                  let rec bundle i options o_keys =
                    if i >= String.length chars then
                      walk options o_keys tail
                    else
                      let c = chars.[i] in
                      if List.mem c flag_options then
                        bundle (i + 1)
                          (("-" ^ String.make 1 c) :: options)
                          o_keys
                      else if List.mem c value_options then
                        let attached =
                          String.sub chars (i + 1)
                            (String.length chars - i - 1)
                        in
                        let value, tail =
                          if attached <> "" then (attached, tail)
                          else
                            match tail with
                            | value :: rest -> (value, rest)
                            | [] -> ("", [])
                        in
                        if value = "" then
                          Error
                            (Printf.sprintf
                               "SSH option -%c requires a value" c)
                        else if c = 'o' then
                          let key = o_key_of value in
                          if List.mem key denied_o_keys then
                            Error
                              ("SSH option " ^ key
                             ^ " is not allowed in a workspace \
                                command (it runs local commands)")
                          else
                            walk
                              (value :: "-o" :: options)
                              (key :: o_keys) tail
                        else if c = 'p' then
                          match int_of_string_opt value with
                          | Some n when n >= 1 && n <= 65535 ->
                              walk (value :: "-p" :: options) o_keys
                                tail
                          | _ -> Error ("invalid SSH port: " ^ value)
                        else
                          walk
                            (value :: ("-" ^ String.make 1 c)
                             :: options)
                            o_keys tail
                      else
                        Error
                          (Printf.sprintf
                             "SSH option -%c is not allowed in a \
                              workspace command"
                             c)
                  in
                  bundle 0 options o_keys
                else if starts_with "-" token then
                  Error
                    ("SSH option " ^ token
                   ^ " is not allowed in a workspace command")
                else if tail <> [] then
                  Error
                    "SSH workspace command must not carry a remote \
                     command"
                else if not (valid_destination token) then
                  Error ("invalid SSH destination: " ^ token)
                else
                  Ok
                    { options = List.rev options;
                      destination = token; o_keys }
          in
          walk [] [] rest

(* Defaults we add only when the user did not set the key
   (ssh uses the first obtained value, so user -o placed
   after ours would lose; absence is the only safe case
   to inject). BatchMode is the exception: it is always
   forced first, password prompts must never hang a web
   request. *)
let forced_options target =
  let defaults =
    [ ("connecttimeout", "ConnectTimeout=10");
      ("serveraliveinterval", "ServerAliveInterval=15");
      ("serveralivecountmax", "ServerAliveCountMax=3");
      ("stricthostkeychecking", "StrictHostKeyChecking=accept-new") ]
  in
  "-o" :: "BatchMode=yes"
  :: List.concat_map
       (fun (key, value) ->
         if List.mem key target.o_keys then [] else [ "-o"; value ])
       defaults

let argv_of target ~tty script =
  ssh_binary () :: forced_options target
  @ [ (if tty then "-tt" else "-T") ]
  @ target.options @ [ target.destination; script ]

(* PTY form: no script means the remote login shell;
   with a script it runs under the allocated tty. *)
let pty_argv target script_opt =
  ssh_binary () :: forced_options target @ [ "-tt" ]
  @ target.options @ [ target.destination ]
  @ (match script_opt with Some script -> [ script ] | None -> [])

(* --- subprocess capture (bounded, no tty) --- *)

type capture = {
  exit_code : int;
  stdout : string;
  stderr : string;
  truncated : bool;
  timed_out : bool;
}

let run_capture ?(timeout = 60.) ?stdin_data
    ?(stdout_cap = 8 * 1024 * 1024) argv =
  match argv with
  | [] ->
      { exit_code = 127; stdout = ""; stderr = "empty command";
        truncated = false; timed_out = false }
  | program :: _ ->
      let stdin_r, stdin_w = Unix.pipe () in
      let stdout_r, stdout_w = Unix.pipe () in
      let stderr_r, stderr_w = Unix.pipe () in
      List.iter Unix.set_close_on_exec
        [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r; stderr_w ];
      match Unix.fork () with
      | 0 ->
          (try
             Unix.dup2 stdin_r Unix.stdin;
             Unix.dup2 stdout_w Unix.stdout;
             Unix.dup2 stderr_w Unix.stderr;
             List.iter
               (fun fd -> try Unix.close fd with _ -> ())
               [ stdin_r; stdin_w; stdout_r; stdout_w; stderr_r;
                 stderr_w ];
             (* askpass must never pop a local prompt for a
                web request; BatchMode already forbids it,
                this is belt and braces *)
             let env =
               Unix.environment () |> Array.to_list
               |> List.filter (fun entry ->
                      not
                        (starts_with "SSH_ASKPASS=" entry
                        || starts_with "SSH_ASKPASS_REQUIRE=" entry))
               |> fun kept ->
               Array.of_list (kept @ [ "SSH_ASKPASS_REQUIRE=never" ])
             in
             Unix.execvpe program (Array.of_list argv) env
           with _ -> ());
          Unix._exit 127
      | pid ->
          List.iter
            (fun fd -> try Unix.close fd with _ -> ())
            [ stdin_r; stdout_w; stderr_w ];
          let write_thread =
            Thread.create
              (fun () ->
                (match stdin_data with
                 | Some data ->
                     (try
                        let bytes = Bytes.of_string data in
                        let rec write_all offset =
                          if offset < Bytes.length bytes then
                            let written =
                              Unix.write stdin_w bytes offset
                                (Bytes.length bytes - offset)
                            in
                            write_all (offset + written)
                        in
                        write_all 0
                      with Unix.Unix_error _ -> ())
                 | None -> ());
                try Unix.close stdin_w with _ -> ())
              ()
          in
          let read_capped fd cap =
            let buffer = Buffer.create 4096 in
            let truncated = ref false in
            let chunk = Bytes.create 8192 in
            (try
               let rec loop () =
                 let read = Unix.read fd chunk 0 (Bytes.length chunk) in
                 if read > 0 then begin
                   let room = cap - Buffer.length buffer in
                   if room >= read then
                     Buffer.add_subbytes buffer chunk 0 read
                   else begin
                     if room > 0 then
                       Buffer.add_subbytes buffer chunk 0 room;
                     truncated := true
                   end;
                   loop ()
                 end
               in
               loop ()
             with Unix.Unix_error _ -> ());
            (Buffer.contents buffer, !truncated)
          in
          let stdout_ref = ref ("", false) in
          let stderr_ref = ref ("", false) in
          let out_thread =
            Thread.create
              (fun () -> stdout_ref := read_capped stdout_r stdout_cap)
              ()
          in
          let err_thread =
            Thread.create
              (fun () ->
                stderr_ref := read_capped stderr_r (64 * 1024))
              ()
          in
          let deadline = Unix.gettimeofday () +. timeout in
          let timed_out = ref false in
          let rec wait () =
            match Unix.waitpid [ Unix.WNOHANG ] pid with
            | 0, _ ->
                if Unix.gettimeofday () > deadline then begin
                  timed_out := true;
                  (try Unix.kill pid Sys.sigkill with _ -> ());
                  let _, status = Unix.waitpid [] pid in
                  status
                end
                else begin
                  Thread.delay 0.02;
                  wait ()
                end
            | _, status -> status
          in
          let status = wait () in
          Thread.join write_thread;
          Thread.join out_thread;
          Thread.join err_thread;
          List.iter
            (fun fd -> try Unix.close fd with _ -> ())
            [ stdout_r; stderr_r ];
          let exit_code =
            match status with
            | Unix.WEXITED code -> code
            | Unix.WSIGNALED signal -> 128 + signal
            | Unix.WSTOPPED signal -> 128 + signal
          in
          let stdout, truncated = !stdout_ref in
          let stderr, _ = !stderr_ref in
          { exit_code; stdout; stderr; truncated;
            timed_out = !timed_out }

(* --- remote script construction --- *)

let sh_quote text =
  let buffer = Buffer.create (String.length text + 2) in
  Buffer.add_char buffer '\'';
  String.iter
    (fun c ->
      if c = '\'' then Buffer.add_string buffer "'\\''"
      else Buffer.add_char buffer c)
    text;
  Buffer.add_char buffer '\'';
  Buffer.contents buffer

(* A remote path as a shell expression; ~ and ~/ expand
   against the remote $HOME, everything else is quoted
   verbatim (relative paths stay relative to the remote
   login directory, like the original). *)
let path_expr path =
  let path = trim path in
  if path = "~" then "\"$HOME\""
  else if starts_with "~/" path then
    "\"$HOME\"/"
    ^ sh_quote (String.sub path 2 (String.length path - 2))
  else sh_quote path

let argv_expr argv = String.concat " " (List.map sh_quote argv)

let cd_prefix cwd =
  if trim cwd = "" then ""
  else "cd -- " ^ path_expr cwd ^ " || exit 126; "

let run_remote ~command ?(timeout = 60.) ?stdin_data ?stdout_cap
    script =
  match parse_command command with
  | Error message -> Error message
  | Ok target ->
      Ok
        (run_capture ~timeout ?stdin_data ?stdout_cap
           (argv_of target ~tty:false script))

let remote_error capture fallback =
  let message = trim capture.stderr in
  let message =
    if String.length message > 2000 then
      String.sub message 0 2000 ^ "..."
    else message
  in
  if capture.timed_out then
    fallback ^ ": timed out"
    ^ if message = "" then "" else " (" ^ message ^ ")"
  else if message <> "" then message
  else
    Printf.sprintf "%s (exit %d)" fallback capture.exit_code

(* key=value lines from a probe script; values may
   contain '=' (split on the first one only) *)
let parse_kv stdout =
  String.split_on_char '\n' stdout
  |> List.filter_map (fun line ->
         match String.index_opt line '=' with
         | Some i ->
             Some
               ( String.sub line 0 i,
                 String.sub line (i + 1)
                   (String.length line - i - 1) )
         | None -> None)

let kv fields name =
  Option.value (List.assoc_opt name fields) ~default:""

(* --- workspace metadata (front-end addWorkspaceRpcMetadata) --- *)

let workspace_of_params params =
  let of_workspace workspace =
    if str_field "type" workspace = Some "ssh" then
      (* an SSH workspace with a missing command must fail
         explicitly downstream (parse error), never fall
         back to running locally in the remote cwd *)
      Some
        ( str_field_default "command" "" workspace,
          str_field_default "cwd"
            (str_field_default "cwd" "" params)
            workspace )
    else None
  in
  match Json.find "workspace" params with
  | Some workspace -> (
      match of_workspace workspace with
      | Some _ as found -> found
      | None -> (
          match Json.find "remoteWorkspace" params with
          | Some workspace -> of_workspace workspace
          | None -> None))
  | None -> (
      match Json.find "remoteWorkspace" params with
      | Some workspace -> of_workspace workspace
      | None ->
          if str_field "workspaceMode" params = Some "ssh" then
            Some
              ( str_field_default "sshCommand" "" params,
                str_field_default "cwd" "" params )
          else None)

let is_ssh_params params = workspace_of_params params <> None

(* --- file operations --- *)

let max_file_bytes = 16 * 1024 * 1024

let list_directory ~command ~path =
  if trim path = "" then Error "path is required"
  else
    let script =
      "dir=" ^ path_expr path
      ^ "; if [ ! -d \"$dir\" ]; then echo \"not a directory: $dir\" \
         >&2; exit 1; fi; cd -- \"$dir\" || exit 1; \
         for name in * .[!.]* ..?*; do \
         [ -e \"$name\" ] || [ -L \"$name\" ] || continue; \
         if [ -d \"$name\" ]; then t=d; \
         elif [ -f \"$name\" ]; then t=f; else t=o; fi; \
         printf '%s\\t%s\\0' \"$t\" \"$name\"; done"
    in
    match
      run_remote ~command ~timeout:60.
        ~stdout_cap:(32 * 1024 * 1024) script
    with
    | Error message -> Error message
    | Ok capture ->
        if capture.exit_code <> 0 then
          Error (remote_error capture "SSH directory read failed")
        else if capture.truncated then
          Error "SSH directory listing is too large"
        else
          let entries =
            String.split_on_char '\x00' capture.stdout
            |> List.filter (fun field -> field <> "")
            |> List.filter_map (fun field ->
                   if
                     String.length field >= 3 && field.[1] = '\t'
                   then
                     let name =
                       String.sub field 2 (String.length field - 2)
                     in
                     Some
                       (obj
                          [ ("fileName", s name);
                            ( "isDirectory",
                              bool (field.[0] = 'd') );
                            ("isFile", bool (field.[0] = 'f')) ])
                   else None)
          in
          if List.length entries > 50000 then
            Error "SSH directory listing is too large"
          else Ok (obj [ ("entries", Json.Array entries) ])

let read_file ~command ~path =
  if trim path = "" then Error "path is required"
  else
    let script =
      "path=" ^ path_expr path
      ^ "; if [ -d \"$path\" ]; then echo \"path is a directory\" \
         >&2; exit 1; fi; \
         if [ ! -f \"$path\" ]; then echo \"no such file: $path\" \
         >&2; exit 1; fi; exec head -c "
      ^ string_of_int (max_file_bytes + 1)
      ^ " -- \"$path\""
    in
    match
      run_remote ~command ~timeout:120.
        ~stdout_cap:(max_file_bytes + 1) script
    with
    | Error message -> Error message
    | Ok capture ->
        if capture.exit_code <> 0 then
          Error (remote_error capture "SSH file read failed")
        else if
          capture.truncated
          || String.length capture.stdout > max_file_bytes
        then Error "file is larger than 16 MiB"
        else Ok capture.stdout

let write_file ~command ~path ~content =
  if trim path = "" then Error "path is required"
  else if String.length content > max_file_bytes then
    Error "file is larger than 16 MiB"
  else
    let script = "path=" ^ path_expr path ^ "; cat > \"$path\"" in
    match
      run_remote ~command ~timeout:120. ~stdin_data:content script
    with
    | Error message -> Error message
    | Ok capture ->
        if capture.exit_code <> 0 then
          Error (remote_error capture "SSH file write failed")
        else Ok ()

let mutation ~command ~script ~fallback =
  match run_remote ~command ~timeout:120. script with
  | Error message -> Error message
  | Ok capture ->
      if capture.exit_code <> 0 then
        Error (remote_error capture fallback)
      else Ok ()

let create_file ~command ~path =
  if trim path = "" then Error "path is required"
  else
    mutation ~command ~fallback:"SSH file creation failed"
      ~script:
        ("path=" ^ path_expr path
       ^ "; if [ -e \"$path\" ] || [ -L \"$path\" ]; then \
          echo \"path already exists\" >&2; exit 1; fi; \
          ( set -C; : > \"$path\" )")

let create_directory ~command ~path =
  if trim path = "" then Error "path is required"
  else
    mutation ~command ~fallback:"SSH directory creation failed"
      ~script:("mkdir -p -- " ^ path_expr path)

let delete_path ~command ~path =
  let trimmed = trim path in
  if
    trimmed = "" || trimmed = "/" || trimmed = "~" || trimmed = "~/"
    || trimmed = "." || trimmed = ".."
  then Error "refusing to delete this path"
  else
    mutation ~command ~fallback:"SSH delete failed"
      ~script:
        ("path=" ^ path_expr path
       ^ "; if [ \"$path\" = \"$HOME\" ]; then \
          echo \"refusing to delete this path\" >&2; exit 1; fi; \
          if [ ! -e \"$path\" ] && [ ! -L \"$path\" ]; then \
          echo \"no such path: $path\" >&2; exit 1; fi; \
          rm -rf -- \"$path\"")

let rename_path ~command ~source ~destination =
  if trim source = "" || trim destination = "" then
    Error "source and destination are required"
  else
    mutation ~command ~fallback:"SSH rename failed"
      ~script:
        ("src=" ^ path_expr source ^ "; dst=" ^ path_expr destination
       ^ "; if [ -e \"$dst\" ] || [ -L \"$dst\" ]; then \
          echo \"destination already exists\" >&2; exit 1; fi; \
          if [ ! -e \"$src\" ] && [ ! -L \"$src\" ]; then \
          echo \"no such path: $src\" >&2; exit 1; fi; \
          mv -- \"$src\" \"$dst\"")

let copy_path ~command ~source ~destination =
  if trim source = "" || trim destination = "" then
    Error "source and destination are required"
  else
    mutation ~command ~fallback:"SSH copy failed"
      ~script:
        ("src=" ^ path_expr source ^ "; dst=" ^ path_expr destination
       ^ "; if [ -e \"$dst\" ] || [ -L \"$dst\" ]; then \
          echo \"destination already exists\" >&2; exit 1; fi; \
          if [ ! -e \"$src\" ] && [ ! -L \"$src\" ]; then \
          echo \"no such path: $src\" >&2; exit 1; fi; \
          cp -a -- \"$src\" \"$dst\"")

(* --- preflight / install --- *)

(* AGENTS.md rule merged by ensure-agents; single source
   for the local route too (Web_api.ws_agents_rule). *)
let agents_rule =
  String.concat "\n"
    [ "在 Windows PowerShell 环境中处理包含中文的文件时，必须显式使用 UTF-8 编码。";
      "";
      "代码与文本文件读取、统计行数、文本搜索优先使用封装增强工具（read_file, read_lines, count_lines, grep_search 等），避免在终端中使用慢速命令阅读文件或搜索代码";
      "写入文本文件优先使用 apply_patch；如必须用 PowerShell 写文件，使用 Set-Content -Encoding UTF8 或 Add-Content -Encoding UTF8";
      "不要用未指定编码的 Set-Content 或 Out-File 处理中文、Markdown、TOML、JSON 等文本文件";
      "终端输出出现乱码时，先用 UTF-8 重新读取确认，不要直接认定文件内容损坏" ]

type preflight = {
  ready : bool;
  connected : bool;
  os : string;
  arch : string;
  codex_path : string;
  codex_version : string;
  app_server_available : bool;
  cwd_exists : bool;
  cwd_readable : bool;
  cwd_writable : bool;
  reasons : string list;
}

let preflight_json p =
  obj
    [ ("ready", bool p.ready);
      ("connected", bool p.connected);
      ("os", s p.os);
      ("arch", s p.arch);
      ("codexPath", s p.codex_path);
      ("codexVersion", s p.codex_version);
      ("appServerAvailable", bool p.app_server_available);
      ("cwdExists", bool p.cwd_exists);
      ("cwdReadable", bool p.cwd_readable);
      ("cwdWritable", bool p.cwd_writable);
      ("reasons", Json.Array (List.map s p.reasons)) ]

let empty_preflight reasons =
  { ready = false; connected = false; os = ""; arch = "";
    codex_path = ""; codex_version = "";
    app_server_available = false; cwd_exists = false;
    cwd_readable = false; cwd_writable = false; reasons }

(* ready in ococ means the workspace itself is usable
   (connected + cwd exists/readable/writable): files,
   git and terminal run over ssh directly and do not
   need a remote codex. codexPath/codexVersion/
   appServerAvailable are probed honestly for the
   front-end install dialog and the remote-thread
   section; their absence does not block the workspace. *)
let preflight ~command ~path =
  if trim path = "" then
    empty_preflight [ "SSH workspace path is required" ]
  else
    let script =
      "cwd=" ^ path_expr path
      ^ "; printf 'os=%s\\n' \"$(uname -s 2>/dev/null)\"; \
         printf 'arch=%s\\n' \"$(uname -m 2>/dev/null)\"; \
         printf 'home=%s\\n' \"$HOME\"; \
         printf 'user=%s\\n' \"$(id -un 2>/dev/null)\"; \
         printf 'codex=%s\\n' \"$(command -v codex 2>/dev/null)\"; \
         printf 'ococ=%s\\n' \"$(command -v ococ 2>/dev/null || \
         command -v opencode 2>/dev/null)\"; \
         if [ -d \"$cwd\" ]; then echo cwdExists=1; else echo cwdExists=0; fi; \
         if [ -r \"$cwd\" ]; then echo cwdReadable=1; else echo cwdReadable=0; fi; \
         if [ -w \"$cwd\" ]; then echo cwdWritable=1; else echo cwdWritable=0; fi; \
         if command -v codex >/dev/null 2>&1; then \
           if command -v timeout >/dev/null 2>&1; then \
             help=$(timeout 5 codex --help 2>&1); \
           else help=$(codex --help 2>&1); fi; \
           case \"$help\" in *app-server*) echo appServer=1;; \
             *) echo appServer=0;; esac; \
         else echo appServer=0; fi"
    in
    match run_remote ~command ~timeout:25. script with
    | Error message -> empty_preflight [ message ]
    | Ok capture ->
        let fields = parse_kv capture.stdout in
        if capture.exit_code <> 0 || fields = [] then
          empty_preflight
            [ remote_error capture "SSH connection failed" ]
        else
          let codex_path = kv fields "codex" in
          let codex_version =
            if codex_path = "" then ""
            else
              match
                run_remote ~command ~timeout:10.
                  "codex --version 2>/dev/null | head -n 1"
              with
              | Ok version_capture
                when version_capture.exit_code = 0 ->
                  trim version_capture.stdout
              | _ -> ""
          in
          let cwd_exists = kv fields "cwdExists" = "1" in
          let cwd_readable = kv fields "cwdReadable" = "1" in
          let cwd_writable = kv fields "cwdWritable" = "1" in
          let reasons =
            (if cwd_exists then []
             else
               [ "SSH workspace directory does not exist: "
                 ^ trim path ])
            @ (if cwd_exists && not cwd_readable then
                 [ "SSH workspace directory is not readable: "
                   ^ trim path ]
               else [])
            @ if cwd_exists && not cwd_writable then
                [ "SSH workspace directory is not writable: "
                  ^ trim path ]
              else []
          in
          { ready = reasons = []; connected = true;
            os = kv fields "os"; arch = kv fields "arch";
            codex_path; codex_version;
            app_server_available = kv fields "appServer" = "1";
            cwd_exists; cwd_readable; cwd_writable; reasons }

(* Fixed install commands, verbatim from the front-end's
   sshCodexInstallCommand; only ever run when the user
   confirmed in the install dialog (this endpoint is
   that confirmation). No user input is interpolated. *)
let install_codex ~command ~path =
  let before = preflight ~command ~path in
  if not before.connected then
    Error
      ( String.concat "; " before.reasons,
        before )
  else if before.codex_path <> "" then Ok before
  else
    let os = String.lowercase_ascii before.os in
    if os <> "linux" && os <> "darwin" then
      Error
        ( "SSH Codex install is only supported on Linux/macOS \
           remotes (remote os: "
          ^ (if before.os = "" then "unknown" else before.os)
          ^ ")",
          before )
    else
      match
        run_remote ~command ~timeout:600.
          ~stdout_cap:(1024 * 1024)
          "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
      with
      | Error message -> Error (message, before)
      | Ok capture ->
          let after = preflight ~command ~path in
          if capture.exit_code <> 0 && after.codex_path = "" then
            Error
              ( remote_error capture "SSH Codex install failed",
                after )
          else Ok after

(* --- ensure-agents (remote twin of ws_ensure_agents) --- *)

let ensure_agents ~command ~path =
  if trim path = "" then Error "path is required"
  else
    let agents_path =
      let base = trim path in
      let base =
        if
          String.length base > 1
          && base.[String.length base - 1] = '/'
        then String.sub base 0 (String.length base - 1)
        else base
      in
      base ^ "/AGENTS.md"
    in
    let probe_script =
      "dir=" ^ path_expr path ^ "; file=" ^ path_expr agents_path
      ^ "; if [ ! -d \"$dir\" ]; then echo notdir; \
         elif [ -f \"$file\" ]; then echo exists; else echo missing; fi"
    in
    match run_remote ~command ~timeout:30. probe_script with
    | Error message -> Error message
    | Ok capture ->
        if capture.exit_code <> 0 then
          Error (remote_error capture "SSH AGENTS.md update failed")
        else
          let state = trim capture.stdout in
          if state = "notdir" then
            Error "Workspace path is not a directory"
          else
            let existing =
              if state = "exists" then
                match read_file ~command ~path:agents_path with
                | Ok content -> Ok (Some content)
                | Error message -> Error message
              else Ok None
            in
            (match existing with
             | Error message -> Error message
             | Ok existing ->
                 let first_line =
                   "在 Windows PowerShell 环境中处理包含中文的文件时，必须显式使用 UTF-8 编码。"
                 in
                 let content, created, updated =
                   match existing with
                   | None -> (agents_rule ^ "\n", true, false)
                   | Some "" -> (agents_rule ^ "\n", false, true)
                   | Some text when contains_sub text first_line ->
                       (text, false, false)
                   | Some text ->
                       let trimmed =
                         let rec cut i =
                           if
                             i > 0
                             && List.mem text.[i - 1]
                                  [ ' '; '\t'; '\n'; '\r' ]
                           then cut (i - 1)
                           else i
                         in
                         String.sub text 0 (cut (String.length text))
                       in
                       ( trimmed ^ "\n\n" ^ agents_rule ^ "\n",
                         false, true )
                 in
                 let write_result =
                   if created || updated then
                     write_file ~command ~path:agents_path ~content
                   else Ok ()
                 in
                 (match write_result with
                  | Error message -> Error message
                  | Ok () ->
                      Ok
                        (obj
                           [ ("path", s agents_path);
                             ("created", bool created);
                             ("updated", bool updated) ])))

(* --- ~/.ssh/config host discovery --- *)

type config_host = {
  alias : string;
  hostname : string;
  user : string;
  port : int;
  config_file : string;
}

let config_path () =
  match Sys.getenv_opt "CXU_WEB_SSH_CONFIG" with
  | Some path when trim path <> "" -> trim path
  | _ -> (
      match Sys.getenv_opt "HOME" with
      | Some home -> Filename.concat home ".ssh/config"
      | None -> ".ssh/config")

let read_local_file path =
  try
    let channel = open_in_bin path in
    let length = in_channel_length channel in
    if length > 1024 * 1024 then begin
      close_in channel;
      None
    end
    else
      let bytes = Bytes.create length in
      really_input channel bytes 0 length;
      close_in channel;
      Some (Bytes.to_string bytes)
  with _ -> None

(* fnmatch-lite for Host patterns: * and ? only *)
let pattern_matches pattern value =
  let lp = String.length pattern and lv = String.length value in
  let rec go pi vi =
    if pi >= lp then vi >= lv
    else if pattern.[pi] = '*' then
      go (pi + 1) vi || (vi < lv && go pi (vi + 1))
    else if vi < lv && (pattern.[pi] = '?' || pattern.[pi] = value.[vi])
    then go (pi + 1) (vi + 1)
    else false
  in
  go 0 0

type config_block = {
  patterns : string list;
  fields : (string * string) list; (* lowercased keyword *)
  file : string;
}

let split_config_line line =
  let line = trim line in
  if line = "" || line.[0] = '#' then None
  else
    let length = String.length line in
    let rec keyword_end i =
      if i >= length then i
      else if
        List.mem line.[i] [ ' '; '\t'; '=' ]
      then i
      else keyword_end (i + 1)
    in
    let kend = keyword_end 0 in
    let keyword =
      String.lowercase_ascii (String.sub line 0 kend)
    in
    let rec value_start i =
      if i >= length then i
      else if List.mem line.[i] [ ' '; '\t'; '=' ] then
        value_start (i + 1)
      else i
    in
    let vstart = value_start kend in
    let value =
      if vstart >= length then ""
      else trim (String.sub line vstart (length - vstart))
    in
    (* strip a trailing comment outside quotes (config
       values we read never legitimately contain #) *)
    let value =
      match String.index_opt value '#' with
      | Some i when i > 0 && (value.[i - 1] = ' ' || value.[i - 1] = '\t') ->
          trim (String.sub value 0 i)
      | _ -> value
    in
    Some (keyword, value)

let glob_expand pattern =
  (* only a trailing /* or /pattern* style Include is
     common; use Filename + readdir with pattern_matches *)
  let dir = Filename.dirname pattern in
  let base = Filename.basename pattern in
  if not (contains_sub base "*" || contains_sub base "?") then
    [ pattern ]
  else
    try
      Sys.readdir dir |> Array.to_list
      |> List.filter (fun name -> pattern_matches base name)
      |> List.sort compare
      |> List.map (Filename.concat dir)
    with _ -> []

let parse_config_hosts () =
  let blocks = ref [] in
  let visited = Hashtbl.create 8 in
  let rec load depth path =
    if depth > 5 || Hashtbl.mem visited path then ()
    else begin
      Hashtbl.add visited path ();
      match read_local_file path with
      | None -> ()
      | Some contents ->
          let current = ref None in
          let flush () =
            match !current with
            | Some block ->
                blocks := block :: !blocks;
                current := None
            | None -> ()
          in
          String.split_on_char '\n' contents
          |> List.iter (fun line ->
                 match split_config_line line with
                 | None -> ()
                 | Some ("include", value) ->
                     flush ();
                     (* Include paths are relative to ~/.ssh
                        (or the including file's directory
                        for absolute-ish forms); expand ~ *)
                     String.split_on_char ' ' value
                     |> List.map trim
                     |> List.filter (fun p -> p <> "")
                     |> List.iter (fun include_path ->
                            let expanded =
                              if starts_with "~/" include_path then
                                match Sys.getenv_opt "HOME" with
                                | Some home ->
                                    Filename.concat home
                                      (String.sub include_path 2
                                         (String.length include_path
                                        - 2))
                                | None -> include_path
                              else if starts_with "/" include_path
                              then include_path
                              else
                                Filename.concat
                                  (Filename.dirname path)
                                  include_path
                            in
                            List.iter (load (depth + 1))
                              (glob_expand expanded))
                 | Some ("host", value) ->
                     flush ();
                     let patterns =
                       String.split_on_char ' ' value
                       |> List.concat_map
                            (String.split_on_char '\t')
                       |> List.map trim
                       |> List.filter (fun p -> p <> "")
                     in
                     current :=
                       Some { patterns; fields = []; file = path }
                 | Some ("match", _) ->
                     (* Match blocks are conditional; their
                        fields must not leak into Host
                        resolution *)
                     flush ();
                     current :=
                       Some
                         { patterns = [ "\x00match" ]; fields = [];
                           file = path }
                 | Some (keyword, value) -> (
                     match !current with
                     | Some block ->
                         current :=
                           Some
                             { block with
                               fields =
                                 block.fields @ [ (keyword, value) ]
                             }
                     | None ->
                         (* global options before any Host act
                            like Host * *)
                         current :=
                           Some
                             { patterns = [ "*" ];
                               fields = [ (keyword, value) ];
                               file = path }))
          ;
          flush ()
    end
  in
  load 0 (config_path ());
  let blocks = List.rev !blocks in
  let concrete_alias pattern =
    pattern <> ""
    && not (contains_sub pattern "*")
    && not (contains_sub pattern "?")
    && not (starts_with "!" pattern)
    && valid_destination pattern
  in
  let aliases =
    blocks
    |> List.concat_map (fun block ->
           block.patterns
           |> List.filter concrete_alias
           |> List.map (fun alias -> (alias, block.file)))
    |> List.fold_left
         (fun acc (alias, file) ->
           if List.mem_assoc alias acc then acc
           else acc @ [ (alias, file) ])
         []
  in
  let block_matches block alias =
    let negated =
      List.exists
        (fun pattern ->
          starts_with "!" pattern
          && pattern_matches
               (String.sub pattern 1 (String.length pattern - 1))
               alias)
        block.patterns
    in
    (not negated)
    && List.exists
         (fun pattern ->
           (not (starts_with "!" pattern))
           && pattern_matches pattern alias)
         block.patterns
  in
  List.filter_map
    (fun (alias, file) ->
      (* ssh semantics: first obtained value per keyword
         wins, scanning blocks in file order *)
      let resolve keyword =
        blocks
        |> List.filter (fun block -> block_matches block alias)
        |> List.find_map (fun block ->
               List.assoc_opt keyword block.fields)
      in
      let hostname =
        Option.value (resolve "hostname") ~default:alias
      in
      let user = Option.value (resolve "user") ~default:"" in
      let port =
        match resolve "port" with
        | Some text -> (
            match int_of_string_opt (trim text) with
            | Some n when n >= 1 && n <= 65535 -> n
            | _ -> 22)
        | None -> 22
      in
      Some { alias; hostname; user; port; config_file = file })
    aliases

let config_hosts_json () =
  Json.Array
    (List.map
       (fun host ->
         obj
           [ ("alias", s host.alias);
             ("hostname", s host.hostname);
             ("user", s host.user);
             ("port", int_num host.port);
             ("configFile", s host.config_file) ])
       (parse_config_hosts ()))

let probe_config_host ~alias =
  let alias = trim alias in
  if alias = "" then Error "alias is required"
  else if
    not
      (List.exists
         (fun host -> host.alias = alias)
         (parse_config_hosts ()))
  then Error ("unknown SSH config host: " ^ alias)
  else
    let script =
      "printf 'home=%s\\n' \"$HOME\"; \
       printf 'user=%s\\n' \"$(id -un 2>/dev/null)\"; \
       printf 'os=%s\\n' \"$(uname -s 2>/dev/null)\"; \
       printf 'arch=%s\\n' \"$(uname -m 2>/dev/null)\""
    in
    match run_remote ~command:("ssh " ^ alias) ~timeout:25. script with
    | Error message -> Error message
    | Ok capture ->
        let fields = parse_kv capture.stdout in
        if capture.exit_code <> 0 || kv fields "home" = "" then
          Error (remote_error capture "SSH host probe failed")
        else
          Ok
            (obj
               [ ("command", s ("ssh " ^ alias));
                 ("home", s (kv fields "home"));
                 ("user", s (kv fields "user"));
                 ( "os",
                   s
                     (let os = kv fields "os" in
                      if os = "" then "unknown" else os) );
                 ( "arch",
                   s
                     (let arch = kv fields "arch" in
                      if arch = "" then "unknown" else arch) ) ])

(* --- remote system metrics (badge shape) --- *)

let metrics_cache : (string, float * Json.t) Hashtbl.t =
  Hashtbl.create 8

let metrics_cache_lock = Mutex.create ()

let float_field fields name =
  match List.assoc_opt name fields with
  | Some text -> float_of_string_opt (trim text)
  | None -> None

let system_metrics ~command ~cwd =
  let cache_key =
    Digest.to_hex (Digest.string (command ^ "\x00" ^ cwd))
  in
  let now = Unix.gettimeofday () in
  Mutex.lock metrics_cache_lock;
  let cached =
    match Hashtbl.find_opt metrics_cache cache_key with
    | Some (at, json) when now -. at < 10. -> Some json
    | _ -> None
  in
  Mutex.unlock metrics_cache_lock;
  match cached with
  | Some json -> Ok json
  | None ->
      let script =
        "cwd=" ^ path_expr (if trim cwd = "" then "~" else cwd)
        ^ "; printf 'hostname=%s\\n' \"$(hostname 2>/dev/null)\"; \
           printf 'platform=%s\\n' \"$(uname -s 2>/dev/null)\"; \
           printf 'arch=%s\\n' \"$(uname -m 2>/dev/null)\"; \
           if [ -r /proc/uptime ]; then \
             printf 'uptime=%s\\n' \"$(cut -d' ' -f1 /proc/uptime)\"; fi; \
           if [ -r /proc/loadavg ]; then \
             printf 'load=%s\\n' \"$(cut -d' ' -f1-3 /proc/loadavg)\"; fi; \
           printf 'cores=%s\\n' \"$(nproc 2>/dev/null || \
             getconf _NPROCESSORS_ONLN 2>/dev/null || \
             sysctl -n hw.ncpu 2>/dev/null)\"; \
           printf 'model=%s\\n' \"$(grep -m1 'model name' \
             /proc/cpuinfo 2>/dev/null | cut -d: -f2- | \
             sed 's/^ *//' || sysctl -n machdep.cpu.brand_string \
             2>/dev/null)\"; \
           if [ -r /proc/meminfo ]; then \
             grep -E '^(MemTotal|MemAvailable|MemFree|Buffers|Cached|SwapTotal|SwapFree):' \
               /proc/meminfo | while read -r k v u; do \
               printf 'mem.%s=%s\\n' \"${k%:}\" \"$v\"; done; fi; \
           printf 'df=%s\\n' \"$(df -Pk \"$cwd\" 2>/dev/null | \
             tail -n 1 || df -Pk / 2>/dev/null | tail -n 1)\"; \
           if [ -r /proc/stat ]; then \
             printf 'cpu1=%s\\n' \"$(head -n 1 /proc/stat)\"; \
             sleep 0.25 2>/dev/null || sleep 1; \
             printf 'cpu2=%s\\n' \"$(head -n 1 /proc/stat)\"; fi"
      in
      (match run_remote ~command ~timeout:20. script with
       | Error message -> Error message
       | Ok capture ->
           if capture.exit_code <> 0 && trim capture.stdout = "" then
             Error (remote_error capture "SSH system metrics failed")
           else
             let fields = parse_kv capture.stdout in
             let num1 = function
               | Some value ->
                   Json.Number
                     (Printf.sprintf "%.1f"
                        (Float.round (value *. 10.) /. 10.))
               | None -> Json.Null
             in
             let bytes = function
               | Some value ->
                   Json.Number (Printf.sprintf "%.0f" value)
               | None -> Json.Null
             in
             let cpu_percent =
               let parse_stat text =
                 match
                   String.split_on_char ' ' text
                   |> List.filter (fun p -> p <> "")
                 with
                 | "cpu" :: numbers ->
                     let values =
                       List.filter_map float_of_string_opt numbers
                     in
                     if List.length values >= 5 then
                       let total =
                         List.fold_left ( +. ) 0. values
                       in
                       let idle =
                         List.nth values 3 +. List.nth values 4
                       in
                       Some (total, idle)
                     else None
                 | _ -> None
               in
               match
                 ( parse_stat (kv fields "cpu1"),
                   parse_stat (kv fields "cpu2") )
               with
               | Some (total1, idle1), Some (total2, idle2)
                 when total2 > total1 ->
                   let busy =
                     (total2 -. total1) -. (idle2 -. idle1)
                   in
                   Some
                     (max 0.
                        (min 100.
                           (busy /. (total2 -. total1) *. 100.)))
               | _ -> None
             in
             let kb name =
               Option.map
                 (fun value -> value *. 1024.)
                 (float_field fields ("mem." ^ name))
             in
             let mem_total = kb "MemTotal" in
             let mem_free =
               match kb "MemAvailable" with
               | Some _ as available -> available
               | None -> (
                   match
                     (kb "MemFree", kb "Buffers", kb "Cached")
                   with
                   | Some free, Some buffers, Some cached ->
                       Some (free +. buffers +. cached)
                   | Some free, _, _ -> Some free
                   | _ -> None)
             in
             let mem_used =
               match (mem_total, mem_free) with
               | Some total, Some free -> Some (total -. free)
               | _ -> None
             in
             let percent used total =
               match (used, total) with
               | Some used, Some total when total > 0. ->
                   Some (used /. total *. 100.)
               | _ -> None
             in
             let swap_total = kb "SwapTotal" in
             let swap_used =
               match (swap_total, kb "SwapFree") with
               | Some total, Some free -> Some (total -. free)
               | _ -> None
             in
             let disk_total, disk_used, disk_free, disk_mount =
               let parts =
                 String.split_on_char ' ' (kv fields "df")
                 |> List.filter (fun p -> p <> "")
               in
               match parts with
               | _fs :: total :: used :: avail :: _cap :: mount ->
                   let kib text =
                     Option.map
                       (fun value -> value *. 1024.)
                       (float_of_string_opt text)
                   in
                   ( kib total, kib used, kib avail,
                     String.concat " " mount )
               | _ -> (None, None, None, "")
             in
             let load =
               match
                 String.split_on_char ' ' (kv fields "load")
                 |> List.filter (fun p -> p <> "")
                 |> List.filter_map float_of_string_opt
               with
               | [ a; b; c ] ->
                   Json.Array
                     [ Json.Number (Printf.sprintf "%.2f" a);
                       Json.Number (Printf.sprintf "%.2f" b);
                       Json.Number (Printf.sprintf "%.2f" c) ]
               | _ -> Json.Null
             in
             let json =
               obj
                 [ ( "timestamp",
                     Json.Number
                       (Printf.sprintf "%.0f" (now *. 1000.)) );
                   ( "cpu",
                     obj
                       [ ("usagePercent", num1 cpu_percent);
                         ( "cores",
                           match float_field fields "cores" with
                           | Some cores ->
                               int_num (int_of_float cores)
                           | None -> Json.Null );
                         ( "model",
                           let model = trim (kv fields "model") in
                           if model = "" then Json.Null
                           else s model );
                         ("loadAvg", load) ] );
                   ( "memory",
                     obj
                       [ ("totalBytes", bytes mem_total);
                         ("freeBytes", bytes mem_free);
                         ("usedBytes", bytes mem_used);
                         ( "usagePercent",
                           num1 (percent mem_used mem_total) );
                         ("swapTotalBytes", bytes swap_total);
                         ("swapUsedBytes", bytes swap_used);
                         ( "swapUsagePercent",
                           num1 (percent swap_used swap_total) ) ] );
                   ( "disk",
                     obj
                       [ ("totalBytes", bytes disk_total);
                         ("freeBytes", bytes disk_free);
                         ("usedBytes", bytes disk_used);
                         ( "usagePercent",
                           num1 (percent disk_used disk_total) );
                         ("mountPoint", s disk_mount) ] );
                   ( "host",
                     obj
                       [ ( "hostname",
                           let hostname = kv fields "hostname" in
                           if hostname = "" then Json.Null
                           else s hostname );
                         ("platform", s (kv fields "platform"));
                         ("arch", s (kv fields "arch"));
                         ( "uptimeSec",
                           num1 (float_field fields "uptime") ) ] );
                   ( "application",
                     obj
                       [ ("cpuUsagePercent", Json.Null);
                         ("memoryBytes", Json.Null);
                         ("processCount", int_num 0);
                         ("includesCodexCli", bool false) ] ) ]
             in
             Mutex.lock metrics_cache_lock;
             Hashtbl.replace metrics_cache cache_key (now, json);
             Mutex.unlock metrics_cache_lock;
             Ok json)

(* --- HTTP routes --- *)

let is_ssh_http_path ~method_ ~path =
  match (method_, path) with
  | "GET", "/api/ssh/config-hosts" -> true
  | "POST",
      ( "/api/ssh/list-directory" | "/api/ssh/read-file"
      | "/api/ssh/write-file" | "/api/ssh/create-file"
      | "/api/ssh/create-directory" | "/api/ssh/delete-path"
      | "/api/ssh/rename-path" | "/api/ssh/copy-path"
      | "/api/ssh/preflight" | "/api/ssh/ensure-agents"
      | "/api/ssh/system-metrics" | "/api/ssh/install-codex"
      | "/api/ssh/config-hosts/probe" ) ->
      true
  | _ -> false

let handle_http ~method_ ~path ~body : (int * Json.t) option =
  let json =
    match Json.parse body with
    | Ok (Json.Object _ as value) -> value
    | _ -> obj []
  in
  let command = str_field_default "command" "" json in
  let path_field = str_field_default "path" "" json in
  let error message = (400, obj [ ("error", s message) ]) in
  let data value = (200, obj [ ("data", value) ]) in
  (* mutation replies mirror Web_panel.fs_route: fields at
     top level and under data *)
  let ok_path path =
    (200, obj [ ("data", obj [ ("path", s path) ]); ("path", s path) ])
  in
  let of_result result ok =
    match result with
    | Ok value -> Some (ok value)
    | Error message -> Some (error message)
  in
  match (method_, path) with
  | "GET", "/api/ssh/config-hosts" ->
      Some (data (config_hosts_json ()))
  | "POST", "/api/ssh/config-hosts/probe" ->
      of_result
        (probe_config_host ~alias:(str_field_default "alias" "" json))
        (fun value -> data value)
  | "POST", "/api/ssh/list-directory" ->
      of_result (list_directory ~command ~path:path_field)
        (fun value -> (200, value))
  | "POST", "/api/ssh/read-file" ->
      of_result (read_file ~command ~path:path_field) (fun content ->
          let fields =
            [ ("dataBase64", s (base64_encode content));
              ("path", s path_field) ]
          in
          (200, obj (("data", obj fields) :: fields)))
  | "POST", "/api/ssh/write-file" -> (
      match str_field "dataBase64" json with
      | Some encoded -> (
          match base64_decode encoded with
          | None -> Some (error "dataBase64 is invalid")
          | Some content ->
              of_result
                (write_file ~command ~path:path_field ~content)
                (fun () -> ok_path path_field))
      | None ->
          let content = str_field_default "content" "" json in
          of_result
            (write_file ~command ~path:path_field ~content)
            (fun () -> ok_path path_field))
  | "POST", "/api/ssh/create-file" ->
      of_result (create_file ~command ~path:path_field) (fun () ->
          ok_path path_field)
  | "POST", "/api/ssh/create-directory" ->
      of_result (create_directory ~command ~path:path_field)
        (fun () -> ok_path path_field)
  | "POST", "/api/ssh/delete-path" ->
      of_result (delete_path ~command ~path:path_field) (fun () ->
          ok_path path_field)
  | "POST", "/api/ssh/rename-path" ->
      let destination = str_field_default "destination" "" json in
      of_result
        (rename_path ~command
           ~source:(str_field_default "source" "" json)
           ~destination)
        (fun () -> ok_path destination)
  | "POST", "/api/ssh/copy-path" ->
      let destination = str_field_default "destination" "" json in
      of_result
        (copy_path ~command
           ~source:(str_field_default "source" "" json)
           ~destination)
        (fun () -> ok_path destination)
  | "POST", "/api/ssh/preflight" ->
      (* transport failure is a 200 with ready=false +
         reasons: the front-end install dialog renders
         from data, and only throws when data is absent *)
      Some (data (preflight_json (preflight ~command ~path:path_field)))
  | "POST", "/api/ssh/install-codex" -> (
      match install_codex ~command ~path:path_field with
      | Ok result ->
          Some
            (data (obj [ ("preflight", preflight_json result) ]))
      | Error (message, result) ->
          Some
            ( 400,
              obj
                [ ("error", s message);
                  ( "data",
                    obj [ ("preflight", preflight_json result) ] )
                ] ))
  | "POST", "/api/ssh/ensure-agents" ->
      of_result (ensure_agents ~command ~path:path_field)
        (fun value -> data value)
  | "POST", "/api/ssh/system-metrics" ->
      of_result
        (system_metrics ~command
           ~cwd:(str_field_default "cwd" path_field json))
        (fun value -> (200, value))
  | _ -> None

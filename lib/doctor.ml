(* --doctor (opencode-fast addition, user-ordered 2027-01-01):
   environment check modeled on the cxu (codex-ultra) original
   Doctor screen, minus the Bun row. Default startup never runs
   this; only an explicit --doctor flag does. Detection is
   PATH + common install dirs, version from --version. Missing
   tools show an install command; the a/s/m prompt auto-installs
   only when the user picks [a]. *)

type tool = {
  name : string;
  bins : string list;
  builtin : bool;
  builtin_version : string option;
  install : string option; (* display + auto-install command *)
  auto : bool; (* supports auto-install *)
}

let is_windows =
  match Sys.os_type with "Win32" | "Cygwin" -> true | _ -> false

let muse_install =
  if is_windows then
    "powershell -ExecutionPolicy ByPass -c \"irm \
     https://dev.meta.ai/install.ps1 | iex\""
  else "curl -fsSL https://dev.meta.ai/install.sh | sh"

let tools =
  [
    { name = "Codex CLI"; bins = [ "codex" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @openai/codex"; auto = true };
    { name = "Claude CLI"; bins = [ "claude" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @anthropic-ai/claude-code";
      auto = true };
    { name = "Antigravity CLI"; bins = [ "agy" ]; builtin = false;
      builtin_version = None; install = None; auto = false };
    { name = "CodeBuddy CLI"; bins = [ "codebuddy" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @tencent-ai/codebuddy-code";
      auto = true };
    { name = "Auggie CLI"; bins = [ "auggie" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @augmentcode/auggie"; auto = true };
    { name = "Cline CLI"; bins = [ "cline" ]; builtin = false;
      builtin_version = None; install = Some "npm install -g cline";
      auto = true };
    { name = "Command Code CLI"; bins = [ "command-code"; "commandcode" ];
      builtin = false; builtin_version = None;
      install = Some "npm install -g command-code"; auto = true };
    { name = "Grok CLI"; bins = [ "grok" ]; builtin = false;
      builtin_version = None; install = None; auto = false };
    { name = "Pi coding agent"; bins = [ "pi" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @mariozechner/pi-coding-agent";
      auto = true };
    { name = "OpenCode"; bins = [ "opencode" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g opencode-ai"; auto = true };
    { name = "Muse CLI"; bins = [ "muse" ]; builtin = false;
      builtin_version = None; install = Some muse_install; auto = true };
    { name = "Kilo CLI"; bins = [ "kilo"; "kilocode" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @kilocode/cli"; auto = true };
    { name = "Kiro CLI"; bins = [ "kiro-cli"; "kiro" ]; builtin = false;
      builtin_version = None; install = None; auto = false };
    { name = "GitHub Copilot CLI"; bins = [ "copilot" ]; builtin = false;
      builtin_version = None;
      install = Some "npm install -g @github/copilot"; auto = true };
    { name = "MiniAgent (Built-in)"; bins = []; builtin = true;
      builtin_version = None; install = None; auto = false };
    { name = "FreeHand (Built-in)"; bins = []; builtin = true;
      builtin_version = Some "v0.1.0"; install = None; auto = false };
  ]

let home = try Sys.getenv "HOME" with Not_found -> ""

let common_dirs =
  if Sys.getenv_opt "OCOC_DOCTOR_ONLY_PATH" = Some "1" then []
  else
    let h sub = if home = "" then [] else [ Filename.concat home sub ] in
    h ".codex-ultra/bin" @ h ".grok/bin" @ h ".bun/bin"
    @ h ".local/bin" @ h "AppData/Roaming/npm"
    @ h "AppData/Local/agy/bin" @ h "AppData/Local/Kiro-Cli"
    @ [ "/usr/local/bin"; "/opt/homebrew/bin" ]

let path_dirs =
  match Sys.getenv_opt "PATH" with
  | None -> []
  | Some p ->
      String.split_on_char (if is_windows then ';' else ':') p
      |> List.filter (fun d -> d <> "")

let extensions = [ ""; ".exe"; ".cmd"; ".bat" ]

let find_bin bins =
  let dirs = path_dirs @ common_dirs in
  let rec search = function
    | [] -> None
    | bin :: rest -> (
        let found =
          List.find_map
            (fun dir ->
              List.find_map
                (fun ext ->
                  let candidate = Filename.concat dir (bin ^ ext) in
                  if Sys.file_exists candidate
                     && not (Sys.is_directory candidate)
                  then Some candidate
                  else None)
                extensions)
            dirs
        in
        match found with Some _ as hit -> hit | None -> search rest)
  in
  search bins

(* Run [path --version], first line, 3s deadline; None on any
   failure. .cmd/.bat shims go through cmd on Windows. *)
let version_of path =
  try
    let argv =
      if is_windows
         && (Filename.check_suffix path ".cmd"
            || Filename.check_suffix path ".bat")
      then [| "cmd"; "/c"; path; "--version" |]
      else [| path; "--version" |]
    in
    let ic = Unix.open_process_args_in argv.(0) argv in
    let fd = Unix.descr_of_in_channel ic in
    Unix.set_nonblock fd;
    let buf = Buffer.create 128 in
    let deadline = Unix.gettimeofday () +. 3.0 in
    let chunk = Bytes.create 256 in
    let rec loop () =
      if Unix.gettimeofday () > deadline then ()
      else
        match Unix.select [ fd ] [] [] 0.2 with
        | [], _, _ -> loop ()
        | _ -> (
            match Unix.read fd chunk 0 256 with
            | 0 -> ()
            | n ->
                Buffer.add_subbytes buf chunk 0 n;
                if Buffer.length buf < 512 then loop ())
    in
    (try loop () with Unix.Unix_error _ -> ());
    (try ignore (Unix.close_process_in ic) with _ -> ());
    let text = Buffer.contents buf in
    let line =
      match String.split_on_char '\n' text with
      | first :: _ -> String.trim first
      | [] -> ""
    in
    if line = "" then None
    else
      (* keep the version-looking token when present *)
      let tokens =
        String.split_on_char ' ' line
        |> List.map String.trim
        |> List.filter (fun t -> t <> "")
      in
      let looks_version t =
        let t =
          if String.length t > 0 && t.[0] = 'v' then
            String.sub t 1 (String.length t - 1)
          else t
        in
        String.length t > 0
        && t.[0] >= '0' && t.[0] <= '9'
        && String.contains t '.'
      in
      match List.find_opt looks_version tokens with
      | Some v ->
          Some
            (if String.length v > 0 && v.[0] = 'v' then v else "v" ^ v)
      | None -> Some line
  with _ -> None

type result = {
  tool : tool;
  path : string option;
  version : string option;
}

let check tool =
  if tool.builtin then
    { tool; path = None; version = tool.builtin_version }
  else
    match find_bin tool.bins with
    | None -> { tool; path = None; version = None }
    | Some path -> { tool; path = Some path; version = version_of path }

let tty = try Unix.isatty Unix.stdout with _ -> false

let color code s = if tty then "\027[" ^ code ^ "m" ^ s ^ "\027[0m" else s

let render results =
  let lines = Buffer.create 2048 in
  let add s = Buffer.add_string lines (s ^ "\n") in
  add "";
  add "=== cxu Environment Doctor ===";
  add "";
  List.iter
    (fun r ->
      let found = r.tool.builtin || r.path <> None in
      let mark =
        if found then color "35" "\226\156\148" (* purple check *)
        else color "31" "\226\156\152" (* red X *)
      in
      let tag =
        if r.tool.builtin then color "32" "[BUILTIN]"
        else color "90" "[optional]"
      in
      let detail =
        if r.tool.builtin then
          (match r.version with Some v -> v ^ " " | None -> "")
          ^ color "90" "(builtin)"
        else
          match r.path with
          | Some path ->
              (match r.version with Some v -> v ^ " " | None -> "")
              ^ color "90" ("(" ^ path ^ ")")
          | None -> ""
      in
      add
        (Printf.sprintf " %s%-24s %-18s %s" mark r.tool.name tag detail);
      if not found then
        match r.tool.install with
        | Some cmd -> add ("   Install: " ^ color "34" cmd)
        | None -> ())
    results;
  Buffer.contents lines

let missing results =
  List.filter (fun r -> (not r.tool.builtin) && r.path = None) results

let run_install cmd =
  Printf.printf "\nRunning: %s\n%!" cmd;
  let shell =
    if is_windows then [| "cmd"; "/c"; cmd |] else [| "/bin/sh"; "-c"; cmd |]
  in
  match Unix.fork () with
  | 0 ->
      (try Unix.execvp shell.(0) shell with _ -> exit 127)
  | pid -> (
      match Unix.waitpid [] pid with
      | _, Unix.WEXITED 0 -> true
      | _ -> false
      | exception _ -> false)

let interact results =
  let miss = missing results in
  if miss = [] then 0
  else (
    Printf.printf "\nTools needing attention: %s\n"
      (String.concat ", " (List.map (fun r -> r.tool.name) miss));
    List.iter
      (fun r ->
        Printf.printf " %s%s [optional]\n" (color "31" "\226\156\152")
          r.tool.name;
        match r.tool.install with
        | Some cmd -> Printf.printf "   Install: %s\n" (color "34" cmd)
        | None -> ())
      miss;
    let auto_count =
      List.length (List.filter (fun r -> r.tool.auto) miss)
    in
    Printf.printf
      " [%s] Auto-install tools needing attention (%d of %d support \
       auto-install)\n"
      (color "34" "a") auto_count (List.length miss);
    Printf.printf " [%s] Skip and continue (Default)\n" (color "34" "s");
    Printf.printf " [%s] View manual installation commands\n"
      (color "34" "m");
    let interactive =
      (try Unix.isatty Unix.stdin with _ -> false)
      || Sys.getenv_opt "OCOC_DOCTOR_INTERACT" = Some "1"
    in
    if not interactive then 0
    else (
      Printf.printf "\nSelect an action [a/s/m] (default: s): %!";
      let answer =
        try String.trim (String.lowercase_ascii (read_line ()))
        with End_of_file -> "s"
      in
      match answer with
      | "a" ->
          List.iter
            (fun r ->
              match (r.tool.auto, r.tool.install) with
              | true, Some cmd ->
                  let ok = run_install cmd in
                  let after = check r.tool in
                  Printf.printf "%s: %s\n" r.tool.name
                    (if after.path <> None then
                       "installed"
                       ^ (match after.version with
                          | Some v -> " " ^ v
                          | None -> "")
                     else if ok then "install ran, still not detected"
                     else "install failed")
              | _ ->
                  Printf.printf "%s: manual install only%s\n" r.tool.name
                    (match r.tool.install with
                     | Some cmd -> " - " ^ cmd
                     | None -> ""))
            miss;
          0
      | "m" ->
          List.iter
            (fun r ->
              Printf.printf "%s: %s\n" r.tool.name
                (match r.tool.install with
                 | Some cmd -> cmd
                 | None -> "see vendor documentation"))
            miss;
          0
      | _ -> 0))

let run () =
  let results = List.map check tools in
  print_string (render results);
  flush stdout;
  interact results

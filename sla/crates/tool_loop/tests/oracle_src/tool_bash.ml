(* Narrow face of lib/tool_bash.ml: registry constants,
   descriptions, timeout constants, no_output/notice/
   to_model_content verbatim in shape; execute runs scripted
   commands (printf/exit/signal/background/timeout/interrupt/
   raise/env/shell/persistent/bigout) with the real
   authorize-then-cancel-then-workdir order. *)

let name = "shell"

let id = "opencode.tool.shell"

let default_timeout_ms = 2 * 60 * 1_000

let max_timeout_ms = 10 * 60 * 1_000

let codemode_timeout_ms = 10 * 60 * 1_000

let codemode_max_timeout_ms = 2 * 60 * 60 * 1_000

let persistent_cleanup =
  "Before your final message, stop any background process you started that nobody needs after you finish."

let persistent_automation_error =
  "Persistent shells cannot be started inside automations."

let os_name = "Linux"

let description ?shell ?(persistent = false) () =
  String.concat " "
    ([
       "Execute a shell command and return its output.";
     ]
    @ (match shell with
       | Some shell ->
           [ Printf.sprintf "Commands run on %s using %s." os_name shell ]
       | None -> [])
    @ [
        "Quote file paths containing spaces or special characters.";
        "Prefer dedicated tools over shell commands when possible.";
        "When output is large, the full result is saved to a file and a truncated preview is returned.";
        "Rely on automatic truncation unless filtering the output is more useful.";
        "Commands still running after their timeout move to the background.";
        "Background commands return immediately, and you will be notified when they complete.";
      ]
    @ (if persistent then [ persistent_cleanup ] else [])
    @ [
        "The current session ID is available in the OPENCODE_SESSION_ID environment variable.";
      ])

let codemode_description ?shell ?(timeout = false) ?(persistent = false) () =
  String.concat " "
    ([
       "Execute a shell command and return its output.";
     ]
    @ (match shell with
       | Some shell ->
           [ Printf.sprintf "Commands run on %s using %s." os_name shell ]
       | None -> [])
    @ [
        "Quote file paths containing spaces or special characters.";
        "Prefer dedicated tools over shell commands when possible.";
        "When output is large, the full result is saved to a file and a truncated preview is returned.";
        "Rely on automatic truncation unless filtering the output is more useful.";
        (if timeout then
           "A command still running after its timeout is stopped and the call throws."
         else "Commands run until they exit.");
      ]
    @ (if persistent then [ persistent_cleanup ] else [])
    @ [
        "The current session ID is available in the OPENCODE_SESSION_ID environment variable.";
      ])

let background_instruction_text =
  "You will be notified automatically when the command finishes. The notification will include the command's output. Unless the user explicitly asks otherwise, DO NOT poll for completion, even if you need the final result to continue. Repeatedly sleeping and reading or searching the output file is polling, not useful work. You may read the current output if it lets you do useful work now, but do not repeatedly check it while waiting for the command to finish. Keep working on anything that does not depend on the result. If you have nothing else to do, end your response; you will be resumed automatically when the command finishes."

let background_instruction ?(wait = false) () =
  if wait then
    "You will be notified when the command finishes, with its output. Keep working on anything that doesn't depend on it, and call `wait` when you have nothing else to do. Don't poll, sleep, or re-read its output while waiting."
  else background_instruction_text

type input = {
  command : string;
  workdir : string option;
  timeout : int option;
  background : bool option;
}

type status = Completed | Running

type output = {
  status : status;
  exit_code : int option;
  signal : string option;
  truncated : bool;
  full_output_path : string option;
  shell_id : string option;
  pid : int option;
  wall_time_seconds : float;
  output : string;
  timeout : bool;
}

type permission_request = {
  action : string;
  resources : string list;
  save : string list option;
  metadata : (string * string) list;
}

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let resolve ~cwd path =
  if starts_with path "/" then path else cwd ^ "/" ^ path

let signal_number = function
  | "SIGHUP" -> Some 1
  | "SIGINT" -> Some 2
  | "SIGQUIT" -> Some 3
  | "SIGILL" -> Some 4
  | "SIGTRAP" -> Some 5
  | "SIGABRT" | "SIGIOT" -> Some 6
  | "SIGBUS" -> Some 7
  | "SIGFPE" -> Some 8
  | "SIGKILL" -> Some 9
  | "SIGUSR1" -> Some 10
  | "SIGSEGV" -> Some 11
  | "SIGUSR2" -> Some 12
  | "SIGPIPE" -> Some 13
  | "SIGALRM" -> Some 14
  | "SIGTERM" -> Some 15
  | "SIGSTKFLT" -> Some 16
  | "SIGCHLD" -> Some 17
  | "SIGCONT" -> Some 18
  | "SIGSTOP" -> Some 19
  | "SIGTSTP" -> Some 20
  | "SIGTTIN" -> Some 21
  | "SIGTTOU" -> Some 22
  | "SIGURG" -> Some 23
  | "SIGXCPU" -> Some 24
  | "SIGXFSZ" -> Some 25
  | "SIGVTALRM" -> Some 26
  | "SIGPROF" -> Some 27
  | "SIGWINCH" -> Some 28
  | "SIGIO" -> Some 29
  | "SIGPWR" -> Some 30
  | "SIGSYS" -> Some 31
  | _ -> None

let exit_code_text (output : output) =
  match output.exit_code with
  | Some exit -> string_of_int exit
  | None -> (
      match output.signal with
      | None -> "unknown"
      | Some signal -> (
          match signal_number signal with
          | None -> "unknown"
          | Some number -> Printf.sprintf "%d (%s)" (128 + number) signal))

let no_output exit_code =
  if exit_code = Some 0 then "(no output, exit code 0)" else "(no output)"

let notice ?killed (output : output) timeout_ms =
  match killed with
  | Some killed -> Some killed
  | None ->
      if output.timeout then
        let after =
          if timeout_ms <> 0 then
            let seconds = float_of_int timeout_ms /. 1000. in
            let rendered =
              if Float.is_integer seconds then
                string_of_int (int_of_float seconds)
              else Printf.sprintf "%g" seconds
            in
            Printf.sprintf " after %s seconds" rendered
          else ""
        in
        Some
          (Printf.sprintf
             "Command timed out%s. If it needs longer and isn't waiting for input, \
              rerun with a larger timeout.\nExit code: %s"
             after (exit_code_text output))
      else if
        output.signal <> None
        || (output.exit_code <> None && output.exit_code <> Some 0)
      then Some (Printf.sprintf "Exit code: %s" (exit_code_text output))
      else None

let to_model_content ?(wait = false) ?killed (output : output) timeout_ms =
  match output.status with
  | Running -> [ output.output; background_instruction ~wait () ]
  | Completed ->
      let text =
        if output.output = "" then no_output output.exit_code else output.output
      in
      text
      :: (match notice ?killed output timeout_ms with
          | Some n -> [ n ]
          | None -> [])

let permission_requests_result ?(has_shell_deny = false) ~cwd (input : input) =
  let workdir = resolve ~cwd (Option.value input.workdir ~default:cwd) in
  let external_req =
    if starts_with workdir "/ext" then
      [
        {
          action = "external_directory";
          resources = [ "/ext" ];
          save = Some [ "/ext" ];
          metadata = [];
        };
      ]
    else []
  in
  if has_shell_deny && input.command = "opaque cmd" then
    Error "Unverifiable shell command: opaque cmd"
  else
    let shell_req =
      if input.command = "opaque cmd" then
        {
          action = "shell";
          resources = [ input.command ];
          save = None;
          metadata = [ ("reason", "unanalyzable") ];
        }
      else
        {
          action = "shell";
          resources = [ input.command ];
          save = Some [ "*" ];
          metadata = [];
        }
    in
    Ok (external_req @ [ shell_req ])

let base_output =
  {
    status = Completed;
    exit_code = Some 0;
    signal = None;
    truncated = false;
    full_output_path = None;
    shell_id = None;
    pid = None;
    wall_time_seconds = 0.25;
    output = "";
    timeout = false;
  }

let execute ~authorize ~cwd ?session_id ?(extra_env = []) ?shell
    ?(has_shell_deny = false) ?(persistent = false)
    ?(subagent_join = false) ?(automation = false) ?(codemode = false)
    ?(codemode_timeout = false) ?(wait = false)
    ?max_lines ?max_bytes
    ?(on_interrupted = fun _ -> ())
    ?(cancelled = fun () -> false) (input : input) =
  ignore session_id;
  ignore codemode_timeout;
  ignore wait;
  if subagent_join && automation && persistent then
    Error persistent_automation_error
  else
    let persistent = subagent_join && persistent in
    let workdir = resolve ~cwd (Option.value input.workdir ~default:cwd) in
    let rec authorize_all = function
      | [] -> Ok ()
      | request :: rest -> (
          match authorize request with
          | Ok () -> authorize_all rest
          | Error _ as error -> error)
    in
    match
      match permission_requests_result ~has_shell_deny ~cwd input with
      | Error _ as error -> error
      | Ok requests -> authorize_all requests
    with
    | Error _ as error -> error
    | Ok () ->
        if cancelled () then
          Error "Command interrupted by the user before it started."
        else if workdir = resolve ~cwd "missingdir" then
          Error (Printf.sprintf "Working directory does not exist: %s" workdir)
        else if workdir = resolve ~cwd "a.txt" then
          Error
            (Printf.sprintf "Working directory is not a directory: %s" workdir)
        else
          let background =
            persistent
            || ((not codemode)
                && Option.value input.background ~default:false)
          in
          let run () =
            match input.command with
            | "printf hi" -> Ok { base_output with output = "hi" }
            | "printf out; exit 3" ->
                Ok
                  {
                    base_output with
                    output = "out";
                    exit_code = Some 3;
                    wall_time_seconds = 1.5;
                  }
            | "true" -> Ok base_output
            | "false" -> Ok { base_output with exit_code = Some 1 }
            | "sigterm" ->
                Ok
                  {
                    base_output with
                    output = "killed out";
                    exit_code = None;
                    signal = Some "SIGTERM";
                  }
            | "sigunknown" ->
                Ok
                  {
                    base_output with
                    output = "mystery";
                    exit_code = None;
                    signal = Some "SIGWAT";
                  }
            | "timeoutcmd" ->
                Ok
                  {
                    base_output with
                    output = "partial";
                    exit_code = Some 124;
                    timeout = true;
                  }
            | "sleepbg" ->
                Ok
                  {
                    base_output with
                    status = Running;
                    exit_code = None;
                    shell_id = Some "sh_000000000001";
                    pid = Some 4242;
                    output = "started\n";
                  }
            | "persistcmd" ->
                Ok
                  {
                    base_output with
                    status = Running;
                    exit_code = None;
                    shell_id = Some "sh_persist";
                    pid = Some 777;
                    output = "persist started";
                  }
            | "bigout" ->
                let lines =
                  List.init 10 (fun i -> Printf.sprintf "L%d\n" (i + 1))
                in
                let full = String.concat "" lines in
                let shown, truncated =
                  match max_lines with
                  | Some n when n < 10 ->
                      ( String.concat ""
                          (List.filteri (fun i _ -> i < n) lines),
                        true )
                  | _ -> (
                      match max_bytes with
                      | Some b when b < String.length full ->
                          (String.sub full 0 b, true)
                      | _ -> (full, false))
                in
                Ok
                  {
                    base_output with
                    output = shown;
                    truncated;
                    full_output_path =
                      (if truncated then Some "/cwd/tool-output/sh.out"
                       else None);
                  }
            | "interruptme" ->
                on_interrupted
                  [
                    ("interrupted", Message.Bool true);
                    ("command", Message.String "interruptme");
                  ];
                Error "Command interrupted"
            | "sysraise" -> raise (Sys_error "sys boom")
            | "unixraise" ->
                raise (Unix.Unix_error (Unix.EACCES, "open", "x"))
            | "envcmd" ->
                Ok
                  {
                    base_output with
                    output =
                      String.concat ";"
                        (List.map (fun (k, v) -> k ^ "=" ^ v) extra_env);
                  }
            | "shellcmd" ->
                Ok
                  {
                    base_output with
                    output =
                      "shell:" ^ Option.value shell ~default:"bash";
                  }
            | other -> Ok { base_output with output = "ran: " ^ other }
          in
          (match run () with
           | Ok output when background && output.status = Completed
                            && input.command = "sleepbg" ->
               Ok output
           | other -> other)

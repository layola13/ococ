(* oracle_src tool_bash.ml  *)
let name = "shell"

let id = "opencode.tool.shell"

let max_timeout_ms = 10 * 60 * 1_000

(* Code Mode: timeout stops the command, never backgrounds it. *)

let codemode_timeout_ms = 10 * 60 * 1_000

let codemode_max_timeout_ms = 2 * 60 * 60 * 1_000

(* schema/shell-persistent.ts wording. *)

let persistent_marker =
  "Set persistent: true only when someone will use the process after you finish your task; a process started only to help you complete the task is not persistent."

let persistent_cleanup =
  "Before your final message, stop any background process you started that nobody needs after you finish."

let os_name =
  match Sys.os_type with
  | "Win32" | "Cygwin" -> "Windows"
  | _ -> (
      match Shell_select.platform with
      | Shell_select.Darwin -> "macOS"
      | Shell_select.Win32 -> "Windows"
      | Shell_select.Unix -> "Linux")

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

(* shell.ts description(shell, codeMode=true): no background
   wording; commands run until they exit (codemode_shell_timeout
   variant says a timed-out command is stopped and throws). *)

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

let background_parameter ?(wait = false) () =
  if wait then
    "Run the command in the background and return immediately (useful for dev servers and long-running builds). You do not need to use '&' at the end of the command when using this parameter. You will be notified when it completes; call `wait` if you need the result before continuing. Don't poll for completion."
  else
    "Run the command in the background and return immediately (useful for dev servers and long-running builds). You do not need to use '&' at the end of the command when using this parameter. You will be notified when it completes. DO NOT poll for completion."

let select_shell () =
  let shell = Shell_select.environment ~compatible_only:true () in
  try Unix.realpath shell with _ -> shell

open Ocaml_opencode_lib

(* Lite line home classification: the first submitted line is
   handed to the root TUI as its startup prompt; only the
   line-home-local commands are intercepted, every other slash
   command passes through to the transcript composer. *)

let () =
  let open Lite_line_home in
  assert (classify "" = Reprompt);
  assert (classify "   " = Reprompt);
  assert (classify "/quit" = Quit);
  assert (classify " /exit " = Quit);
  assert (classify "/q" = Quit);
  assert (classify "/help" = Help);
  assert (classify "hi" = Submit "hi");
  assert (classify "  hi there  " = Submit "hi there");
  (* slash commands belong to the transcript, not the line home *)
  assert (classify "/model" = Submit "/model");
  assert (classify "/connect" = Submit "/connect");
  assert (classify "/sessions" = Submit "/sessions");
  assert (classify "!ls" = Submit "!ls");
  (* opt-out env *)
  Unix.putenv "OPENCODE_LITE_LINE_HOME" "0";
  assert (not (enabled ()));
  Unix.putenv "OPENCODE_LITE_LINE_HOME" "off";
  assert (not (enabled ()));
  Unix.putenv "OPENCODE_LITE_LINE_HOME" "1";
  assert (enabled ());
  Printf.printf "lite_line_home ok\n"

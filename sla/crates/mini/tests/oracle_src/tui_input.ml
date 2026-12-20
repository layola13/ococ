(* Face of lib/tui_input.ml for the mini differential: only the
   file_chip record lib/mini.ml and Prompt_attach use, verbatim
   from lib/tui_input.ml lines 39-46. *)
type file_chip = {
  uri : string;
  name : string option;
  path : string option;
  label : string;
  start : int;
  stop : int;
}

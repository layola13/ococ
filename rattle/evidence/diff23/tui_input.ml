(* Oracle stub: Tui_input subset verbatim lib/tui_input.ml lines 61-91. *)
type option_kind = OFile | OAgent | OSkill | OReference | OCommand

type completion_option = {
  display : string;
  value : string; (* inserted name/path, without @ or / *)
  description : string option;
  kind : option_kind;
  is_directory : bool;
  aliases : string list;
  queueable : bool; (* server commands *)
  takes_arguments : bool; (* slash commands with arguments *)
  command_id : string option; (* keymap command id (plugin slash) *)
}

let completion_option ?description ?(is_directory = false) ?(aliases = [])
    ?(queueable = false) ?(takes_arguments = false) ?command_id ~kind
    ~display value =
  {
    display;
    value;
    description;
    kind;
    is_directory;
    aliases;
    queueable;
    takes_arguments;
    command_id;
  }

type autocomplete_mode = Reference | Command


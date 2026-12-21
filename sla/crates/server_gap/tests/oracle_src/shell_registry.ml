(* Face for Shell_registry (Stage B): directory_name verbatim;
   registry records creation parameters and poll counts, poll
   flushes scripted events through on_event. *)

let directory_name = "shell"

type registry = {
  mutable polls : int;
  output_dir : string;
  directory : string;
  on_event : string -> Json.t -> unit;
  scripted : (string * Json.t) list ref;
}

let make ?(on_event = fun _ _ -> ()) ~output_dir ~directory () =
  { polls = 0; output_dir; directory; on_event; scripted = ref [] }

let poll registry =
  registry.polls <- registry.polls + 1;
  List.iter (fun (type_, data) -> registry.on_event type_ data) !(registry.scripted);
  registry.scripted := []

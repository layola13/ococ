(* Lite: plugin slots are not included (plugins are not in this
   build); host children render unchanged. *)
type claim = { placement : string; path : string; text : string }
type slotted = {
  before : claim list;
  prepend : claim list;
  append : claim list;
  after : claim list;
  replace : claim option;
}
type suppressed = { claim : claim; by : claim option }
type degraded = { claim : claim; to_path : string }
type resolved = {
  slotted : (string * slotted) list;
  suppressed : suppressed list;
  degraded : degraded list;
}
let resolve ~paths:_ _claims = { slotted = []; suppressed = []; degraded = [] }
let compose_lines _resolved _path children = children
let compose_inline _resolved _path children =
  children |> List.filter (fun line -> line <> "") |> String.concat "  "
let mounted_paths ~home ~sidebar =
  [ "app"; "prompt.footer"; "prompt.footer.status"; "prompt.footer.file" ]
  @ (if home then [ "home.footer"; "home.footer.status" ] else [])
  @ (if home then [] else [ "session.composer.top"; "session.panel" ])
  @ if (not home) && sidebar then [ "sidebar.content"; "sidebar.footer" ] else []

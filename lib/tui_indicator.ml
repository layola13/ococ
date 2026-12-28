(* Info-bar indicator registry (user 2026-12-28 /icon-mean):
   every icon on the composer info bar must declare what it
   means. Core indicators register here; plugins inherit the
   same interface through Plugin_sdk.set_indicator_meta_provider,
   which publishes entries on the meta slot below. The
   /icon-mean panel aggregates core + plugin entries from
   this single source, so the legend can never drift from
   the icons actually shown. A footer claim with no declared
   entry is listed as undeclared instead of being silently
   unexplained. *)

type entry = {
  icon : string;
  name : string;
  meaning : string;
  command : string;
  state : string; (* "on" / "off" / free-form live state *)
}

let meta_path = "prompt.footer.indicator.meta"
let footer_path = "prompt.footer.indicator"

let core_entries ~memory =
  [
    {
      icon = "🧠";
      name = "memory";
      meaning = "Global memory is on; answers can use saved memory";
      command = "/memory on|off|status";
      state = (if memory then "on" else "off");
    };
    {
      icon = "│";
      name = "separator";
      meaning = "Separates plugin status icons from the main hints";
      command = "-";
      state = "-";
    };
    {
      icon = "ctrl+p";
      name = "commands";
      meaning = "Open the command palette";
      command = "ctrl+p";
      state = "-";
    };
    {
      icon = "shift+tab";
      name = "agents";
      meaning = "Cycle the active agent";
      command = "shift+tab";
      state = "-";
    };
  ]

let entry_of_json json =
  let field key =
    match Json.find key json with
    | Some (Json.String value) -> value
    | _ -> ""
  in
  let icon = field "icon" and name = field "name" in
  if icon = "" && name = "" then None
  else
    Some
      {
        icon;
        name;
        meaning = field "meaning";
        command = field "command";
        state = field "state";
      }

(* Plugin entries arrive as JSON on the meta slot. *)
let plugin_entries slot_texts =
  slot_texts
  |> List.filter_map (fun (_placement, path, text) ->
         if path <> meta_path then None
         else
           match Json.parse text with
           | Ok (Json.Array items) ->
               Some (List.filter_map entry_of_json items)
           | _ -> None)
  |> List.concat

let strip_ansi text =
  let buf = Buffer.create (String.length text) in
  let rec go i =
    if i < String.length text then
      if text.[i] = '\027' then
        (* skip CSI sequence *)
        let rec skip j =
          if j < String.length text then
            let c = text.[j] in
            if (c >= '@' && c <= '~') && j > i + 1 then go (j + 1)
            else skip (j + 1)
        in
        skip (i + 1)
      else begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

(* Footer claims whose tokens no entry declares: surfaced in
   the legend as undeclared (plugin did not inherit the
   indicator interface), never silently dropped. *)
let undeclared_entries ~declared slot_texts =
  let declared_icons = List.map (fun e -> e.icon) declared in
  slot_texts
  |> List.filter_map (fun (_placement, path, text) ->
         if path <> footer_path then None
         else Some (strip_ansi text))
  |> List.concat_map (String.split_on_char ' ')
  |> List.filter (fun token -> String.trim token <> "")
  |> List.filter (fun token -> not (List.mem token declared_icons))
  |> List.sort_uniq String.compare
  |> List.map (fun token ->
         {
           icon = token;
           name = "(undeclared)";
           meaning =
             "Plugin indicator without declared meaning; the \
              plugin must register indicator metadata";
           command = "-";
           state = "on";
         })

let all_entries ~memory slot_texts =
  let plugin = plugin_entries slot_texts in
  let core = core_entries ~memory in
  core @ plugin
  @ undeclared_entries ~declared:(core @ plugin) slot_texts

let lines entries =
  List.map
    (fun e ->
      Printf.sprintf "%s  %s [%s] — %s  (%s)" e.icon e.name e.state
        e.meaning e.command)
    entries

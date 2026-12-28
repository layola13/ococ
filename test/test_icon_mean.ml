(* /icon-mean legend (user 2026-12-28): core + plugin
   indicator entries aggregate from one registry; undeclared
   footer icons are marked, never silently unexplained. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("icon_mean: " ^ name)

let () =
  check "slash registered"
    (match Tui_slash.resolve "icon-mean" with
     | Some c -> c.Tui_slash.id = "icon.mean"
     | None -> false);
  let meta =
    Json.to_string
      (Json.Array
         [
           Json.Object
             [
               ("icon", Json.String "🛠");
               ("name", Json.String "savmtool");
               ("meaning", Json.String "SA-VM tool replacement is on");
               ("command", Json.String "/cxu-savmtool on|off|status");
               ("state", Json.String "on");
             ];
         ])
  in
  let entries =
    Tui_indicator.all_entries ~memory:true
      [
        ("append", "prompt.footer.indicator", "🛠 🛡");
        ("append", Tui_indicator.meta_path, meta);
      ]
  in
  let names = List.map (fun e -> e.Tui_indicator.name) entries in
  check "core memory present" (List.mem "memory" names);
  check "plugin entry present" (List.mem "savmtool" names);
  check "undeclared marked" (List.mem "(undeclared)" names);
  let lines = Tui_indicator.lines entries in
  check "lines cover entries" (List.length lines = List.length entries);
  print_endline "test_icon_mean ok"

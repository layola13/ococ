(* cxu theme vs host /theme conflict (user bug 2026-12-25):
   last theme selection wins. A confirmed /theme pick persists
   theme.name in cli.json over a cxu-written entry (preserving
   mode and unrelated fields), and the cxu terminal palette
   only applies while a cxu theme is the active host theme. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let buf = Buffer.create 1024 in
  (try
     while true do
       Buffer.add_channel buf ic 1024
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buf

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let () =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("cxu-theme-conflict-" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ());
  Unix.putenv "OPENCODE_CONFIG_DIR" dir;
  let cli_path = Filename.concat dir "cli.json" in
  (* cxu applied Official Light: cli.json + plugin store *)
  write_file cli_path
    {|{"theme":{"name":"cxu-official-light","mode":"light"},"keybinds":{"leader":"ctrl+x"}}|};
  write_file
    (Filename.concat dir "cxu-theme.json")
    {|{"current":"official-light","terminalMode":"cli"}|};
  (* while cxu theme active, terminal palette is cxu cli fixed *)
  let _ansi, fg, bg = Tui_theme.terminal_palette Tui_theme.default in
  check "cxu active cli palette bg" (Tui_theme.to_hex bg = "#101418");
  check "cxu active cli palette fg" (Tui_theme.to_hex fg = "#e7edf2");
  (* host /theme pick persists over the cxu entry *)
  let setting =
    List.find
      (fun (s : Tui_dialogs.setting) -> s.path = [ "theme"; "name" ])
      Tui_dialogs.settings
  in
  let config = Tui_effects.load_config cli_path in
  let _next, error =
    Tui_effects.save_setting_result ~path:cli_path config setting
      (Tui_dialogs.SString "dracula")
  in
  check "save theme no error" (error = None);
  let text = read_file cli_path in
  check "theme.name overwritten" (contains text "\"dracula\"");
  check "cxu name gone" (not (contains text "cxu-official-light"));
  check "mode preserved" (contains text "\"light\"");
  check "unrelated preserved" (contains text "keybinds");
  (* host theme active: cxu terminal palette no longer applies *)
  Unix.sleepf 1.1;
  let _ansi, _fg, bg = Tui_theme.terminal_palette Tui_theme.default in
  check "host theme palette not cxu cli"
    (Tui_theme.to_hex bg <> "#101418");
  print_endline "test_cxu_theme_conflict ok"

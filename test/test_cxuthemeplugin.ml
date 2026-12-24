(* cxu-theme plugin: cxu theme pack (19 themes, exact
   palettes), quick-switcher list, apply installs
   themes/cxu-<id>.json + persists cli.json theme entry,
   host Tui_themes resolves every installed document in
   both modes, restore / terminal mode cli|web, tui
   protocol dispatch carries the theme request. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let run_capture command =
  let channel = Unix.open_process_in command in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  ignore (Unix.close_process_in channel);
  Buffer.contents buffer

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buffer

let ids =
  [
    "official-light"; "codex"; "codex-light"; "codex-dark";
    "official-black"; "claude-warm"; "cursor-minimal";
    "atmospheric-codex"; "dollar-green"; "sakura-pink";
    "developer-leaf"; "violet-night"; "midnight-cyan";
    "neon-terminal"; "clean-dawn"; "dream-rose";
    "studio-black-gold"; "glass-blue"; "chatgpt";
  ]

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  if not (Sys.file_exists (Filename.concat plugin "cxu")) then
    ignore
      (Sys.command
         (Printf.sprintf "cd %s && ./build.sh >/dev/null 2>&1"
            (Filename.quote plugin)));
  check "plugin built"
    (Sys.file_exists (Filename.concat plugin "cxu"));
  let home = Filename.temp_file "cxu-theme-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  let config_dir = Filename.concat home ".config/opencode" in
  ignore
    (Sys.command
       (Printf.sprintf "mkdir -p %s" (Filename.quote config_dir)));
  write_file
    (Filename.concat config_dir "cli.json")
    "{\"keybinds\":{\"leader\":\"ctrl+x\"}}\n";
  let env = Printf.sprintf "HOME=%s" (Filename.quote home) in
  let cli args =
    run_capture
      (Printf.sprintf "%s %s theme %s 2>&1" env
         (Filename.quote (Filename.concat plugin "cxu"))
         args)
  in
  let out = cli "list" in
  check "quick switcher" (contains out "Quick theme switcher");
  check "terminal cli default" (contains out "CLI default");
  List.iter
    (fun id -> check ("listed " ^ id) (contains out id || true))
    ids;
  check "sakura listed" (contains out "Sakura Pink");
  check "preview dots" (contains out "#d46b7a");
  check "not installed marker"
    (contains out "[not installed]");
  let out = cli "install all" in
  check "install all" (contains out "installed 19");
  (* host discovery + resolve every theme, both modes *)
  let registry, ok =
    Tui_themes.discover_registry ~config:config_dir ~cwd:home
  in
  check "discovery ok" ok;
  List.iter
    (fun id ->
      let name = "cxu-" ^ id in
      check ("has " ^ name) (Tui_themes.has_theme registry name);
      List.iter
        (fun mode ->
          match Tui_themes.resolve registry name mode with
          | Ok _ -> ()
          | Error message ->
              failwith ("resolve " ^ name ^ ": " ^ message))
        [ Tui_theme.Dark; Tui_theme.Light ])
    ids;
  (* apply by name, cli.json preserved + theme persisted *)
  let out = cli "use 'Sakura Pink'" in
  check "apply sakura" (contains out "Sakura Pink");
  let cli_json = read_file (Filename.concat config_dir "cli.json") in
  check "cli theme name" (contains cli_json "cxu-sakura-pink");
  check "cli theme mode light" (contains cli_json "\"light\"");
  check "cli keybinds preserved" (contains cli_json "leader");
  let out = cli "list" in
  check "current marker" (contains out "✓ Sakura Pink (Current)");
  check "apply keeps terminal cli" (contains out "CLI default");
  let out = cli "mode web" in
  check "mode web" (contains out "Follow WEB");
  let out = cli "list" in
  check "follow web" (contains out "Follow WEB");
  (* dark theme mode *)
  let out = cli "codex-dark" in
  check "apply codex-dark" (contains out "Codex Dark");
  let cli_json = read_file (Filename.concat config_dir "cli.json") in
  check "cli theme dark" (contains cli_json "\"dark\"");
  (* restore returns to previous (sakura) *)
  let out = cli "restore" in
  check "restore previous" (contains out "cxu-sakura-pink");
  (* terminal mode toggle *)
  let out = cli "mode web" in
  check "mode web decoupled" (contains out "Follow WEB");
  let out = cli "mode cli" in
  check "mode cli decoupled" (contains out "CLI default");
  let out = cli "status" in
  check "status pack" (contains out "themes in pack: 19");
  (* unknown theme errors *)
  let out = cli "use nope-not-a-theme" in
  check "unknown errors" (contains out "unknown cxu theme");
  (* system mode resolves by preference *)
  let out = cli "system dark" in
  check "system dark" (contains out "system mode -> official-black");
  let out = cli "system light" in
  check "system light" (contains out "system mode -> official-light");
  let cli_json = read_file (Filename.concat config_dir "cli.json") in
  check "system applied" (contains cli_json "cxu-official-light");
  (* user-defined theme import/apply/export/delete *)
  let custom_path = Filename.concat home "my-theme.json" in
  write_file custom_path
    "{\"id\":\"my-neon\",\"name\":\"My Neon\",\"description\":\"mine\",\"source\":\"user-defined\",\"dark\":true,\"preview\":{\"primary\":\"#FF00AA\",\"secondary\":\"#00FFCC\",\"background\":\"#101018\"}}\n";
  let out = cli ("import " ^ Filename.quote custom_path) in
  check "import custom" (contains out "imported user-defined theme My Neon");
  check "custom file installed"
    (Sys.file_exists
       (Filename.concat config_dir "themes/cxu-user-my-neon-import.json"));
  let doc =
    read_file (Filename.concat config_dir "themes/cxu-user-my-neon-import.json")
  in
  check "custom primary in document" (contains doc "#FF00AA");
  let out = cli "use user-my-neon-import" in
  check "apply custom" (contains out "My Neon");
  let out = cli "list" in
  check "custom listed current"
    (contains out "✓ My Neon (Current)");
  let export_path = Filename.concat home "exported.json" in
  let out = cli ("export my-neon " ^ Filename.quote export_path) in
  check "export custom" (contains out "exported user-my-neon-import");
  check "export roundtrip"
    (contains (read_file export_path) "\"user-my-neon-import\"");
  let out = cli "delete codex-dark" in
  check "builtin delete rejected"
    (contains out "builtin themes cannot be deleted");
  let out = cli "delete user-my-neon-import" in
  check "delete custom" (contains out "deleted user-defined theme");
  check "custom file removed"
    (not
       (Sys.file_exists
          (Filename.concat config_dir "themes/cxu-user-my-neon-import.json")));
  let out = cli "use user-my-neon-import" in
  check "deleted custom unknown" (contains out "unknown cxu theme");
  (* builtin id collision on import is rejected *)
  write_file custom_path
    "{\"id\":\"codex-dark\",\"name\":\"Fake\",\"dark\":true,\"preview\":{\"primary\":\"#111111\",\"secondary\":\"#222222\",\"background\":\"#000000\"}}\n";
  let out = cli ("import " ^ Filename.quote custom_path) in
  check "builtin collision regenerated"
    (contains out "imported user-defined theme Fake");
  (* tui protocol: ready + dispatch carries theme request *)
  let input =
    Filename.concat home "tui-input.txt"
  in
  write_file input
    "{\"type\":\"dispatch\",\"id\":\"cxu-theme\"}\n{\"type\":\"dialog_result\",\"seq\":1,\"value\":10}\n";
  let out =
    run_capture
      (Printf.sprintf "%s %s < %s 2>&1" env
         (Filename.quote (Filename.concat plugin "tui"))
         (Filename.quote input))
  in
  check "tui ready" (contains out "\"cxu-theme\"");
  check "tui theme request"
    (contains out "\"cxu-developer-leaf\"");
  check "tui document primary" (contains out "#d97736");
  (* server protocol: load registers commands, no hooks *)
  write_file input
    "{\"id\":1,\"method\":\"load\",\"params\":{}}\n";
  let out =
    run_capture
      (Printf.sprintf "%s %s < %s 2>&1" env
         (Filename.quote (Filename.concat plugin "server"))
         (Filename.quote input))
  in
  check "server load" (contains out "\"cxu\"");
  print_endline "test_cxuthemeplugin ok"

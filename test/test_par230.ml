(* par230: TUI composer/input/keybinds vs upstream
   (packages/tui/src/config/keybind.ts, config/index.tsx resolve,
   context/keymap.tsx TextareaBindings, component/prompt/index.tsx
   shell/history/autocomplete layers).

   Gaps fixed:
   - input dispatch hardcoded the keybind.ts defaults: a user
     keybinds override rebinding or disabling ("none") an input.*
     / prompt.history.* / prompt.autocomplete.* / prompt.clear /
     prompt.submit key had no effect in the composer.
   - config/index.tsx resolve on Windows (no terminal suspend):
     terminal.suspend forced "none", default input.undo gains
     ctrl+z; ococ resolved both as on POSIX. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par230: " ^ name)

let bindings_of json =
  match Json.parse json with
  | Ok config -> Tui_keybind.resolve config
  | Error _ -> failwith "par230: bad config json"

let key bindings input event =
  Tui_app.input_key_of_event_with bindings input event

let empty = Tui_input.create ()

let () =
  let defaults = Tui_keybind.resolve (Json.Object []) in
  (* defaults unchanged *)
  check "default ctrl+a line home"
    (key defaults empty (`Key (`ASCII 'a', [ `Ctrl ]))
    = Tui_input.Line_home);
  check "default up history"
    (key defaults empty (`Key (`Arrow `Up, [])) = Tui_input.Up);
  check "default return submit"
    (key defaults empty (`Key (`ASCII 'm', [ `Ctrl ])) = Tui_input.Enter);
  check "ctrl+shift+m is not return"
    (key defaults empty (`Key (`ASCII 'M', [ `Ctrl; `Shift ]))
    = Tui_input.Other);
  check "default shift+home select buffer"
    (key defaults empty (`Key (`Home, [ `Shift ]))
    = Tui_input.Select_buffer_home);
  check "plain home unbound in input"
    (key defaults empty (`Key (`Home, [])) = Tui_input.Other);
  check "typing still types"
    (key defaults empty (`Key (`ASCII 'x', [])) = Tui_input.Char "x");

  (* override rebinds: old key stops, new key works *)
  let rebound =
    bindings_of
      {|{"keybinds":{"input.line.home":"ctrl+shift+h","input.backspace":"none","prompt.clear":"ctrl+shift+c"}}|}
  in
  check "rebound line home new key"
    (key rebound empty (`Key (`ASCII 'H', [ `Ctrl; `Shift ]))
    = Tui_input.Line_home);
  check "rebound line home old key dead"
    (key rebound empty (`Key (`ASCII 'a', [ `Ctrl ])) = Tui_input.Other);
  check "backspace disabled"
    (key rebound empty (`Key (`Backspace, [])) = Tui_input.Other);
  check "clear rebound"
    (key rebound empty (`Key (`ASCII 'C', [ `Ctrl; `Shift ]))
    = Tui_input.Ctrl_c);
  check "clear old key dead in normal mode"
    (key rebound empty (`Key (`ASCII 'c', [ `Ctrl ])) = Tui_input.Other);

  (* hardcoded shell layers survive a clear/backspace rebind *)
  let shell_empty = { empty with Tui_input.mode = Tui_input.Shell } in
  check "shell empty ctrl+c exits shell despite clear rebind"
    (key rebound shell_empty (`Key (`ASCII 'c', [ `Ctrl ]))
    = Tui_input.Ctrl_c);
  check "shell backspace at 0 exits shell despite backspace none"
    (key rebound shell_empty (`Key (`Backspace, []))
    = Tui_input.Backspace);
  check "shell escape exits shell"
    (key rebound shell_empty (`Key (`Escape, [])) = Tui_input.Escape);

  (* history unbound: up becomes pure cursor movement, no recall *)
  let no_history =
    bindings_of
      {|{"keybinds":{"prompt.history.previous":"none","prompt.history.next":"none"}}|}
  in
  check "up is move_up without history binding"
    (key no_history empty (`Key (`Arrow `Up, [])) = Tui_input.Move_up);
  let with_history =
    {
      (Tui_input.of_text "draft") with
      Tui_input.history =
        [
          {
            Tui_input.text = "old";
            mode = Tui_input.Normal;
            pasted = [];
            mentions = [];
            files = [];
            raw = None;
          };
        ];
      cursor = 0;
    }
  in
  let moved, _ = Tui_input.step with_history Tui_input.Move_up in
  check "move_up at 0 does not recall history" (moved.text = "draft");
  let recalled, _ = Tui_input.step with_history Tui_input.Up in
  check "history up still recalls" (recalled.text = "old");

  (* autocomplete layer: rebound prev, disabled select blocks submit *)
  let ac_input =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/mo")
      {
        Tui_input.no_candidates with
        commands =
          [
            Tui_input.completion_option ~kind:Tui_input.OCommand
              ~display:"/model" "model";
          ];
      }
  in
  check "autocomplete visible in fixture" (ac_input.autocomplete <> None);
  let ac_rebound =
    bindings_of
      {|{"keybinds":{"prompt.autocomplete.prev":"ctrl+o","prompt.autocomplete.select":"none"}}|}
  in
  check "autocomplete prev rebound"
    (key ac_rebound ac_input (`Key (`ASCII 'o', [ `Ctrl ]))
    = Tui_input.Ctrl_p);
  check "autocomplete up dead when prev rebound"
    (key ac_rebound ac_input (`Key (`Arrow `Up, [])) = Tui_input.Other);
  check "return blocked when autocomplete select disabled"
    (key ac_rebound ac_input (`Key (`ASCII 'm', [ `Ctrl ]))
    = Tui_input.Other);
  check "default autocomplete return selects"
    (key defaults ac_input (`Key (`ASCII 'm', [ `Ctrl ]))
    = Tui_input.Enter);

  (* prompt.submit binding submits; input.submit none disables return *)
  let submit_rebound =
    bindings_of
      {|{"keybinds":{"prompt.submit":"ctrl+s","input.submit":"none"}}|}
  in
  check "prompt.submit key submits"
    (key submit_rebound empty (`Key (`ASCII 's', [ `Ctrl ]))
    = Tui_input.Enter);
  check "return dead when input.submit none"
    (key submit_rebound empty (`Key (`ASCII 'm', [ `Ctrl ]))
    = Tui_input.Other);

  (* Windows resolve: no terminal suspend *)
  let win =
    Tui_keybind.resolve ~terminal_suspend:false (Json.Object [])
  in
  check "windows terminal.suspend none"
    (Tui_keybind.keys_for win "terminal.suspend" = []);
  check "windows input.undo gains ctrl+z first"
    (Tui_keybind.keys_for win "input.undo"
    = [ "ctrl+z"; "ctrl+-"; "super+z" ]);
  check "windows ctrl+z undoes in composer"
    (key win empty (`Key (`ASCII 'z', [ `Ctrl ])) = Tui_input.Undo);
  let win_override =
    match
      Json.parse
        {|{"keybinds":{"input.undo":"ctrl+y","terminal.suspend":"ctrl+z"}}|}
    with
    | Ok config -> Tui_keybind.resolve ~terminal_suspend:false config
    | Error _ -> failwith "par230: bad config json"
  in
  check "windows user input.undo override kept"
    (Tui_keybind.keys_for win_override "input.undo" = [ "ctrl+y" ]);
  check "windows terminal.suspend forced none over user value"
    (Tui_keybind.keys_for win_override "terminal.suspend" = []);
  check "posix terminal.suspend default kept"
    (Tui_keybind.keys_for defaults "terminal.suspend" = [ "ctrl+z" ]);

  print_endline "test_par230 ok"

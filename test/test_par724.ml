(* par724: theme.mode=system follows the terminal vs opencode
   v2.6.6 (tui/src/config/index.tsx theme.mode literals
   system/dark/light, context/theme.tsx lock/handleMode/free,
   app.tsx waitForThemeMode(1000) ?? "dark",
   component/dialog-config.tsx default "system").

   Gap fixed: ococ recorded CSI ?997 reports but never read them,
   never subscribed DEC 2031 or queried ?997n, startup treated
   system/absent as dark forever, and returning to system
   (dialog or unlock) applied nothing. No COLORFGBG in the
   original; OSC 10/11 palette probing is only for the "system"
   theme name / mini, not mode detection. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par724: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let make_state ?theme_mode () =
  let session = Session.create_new ~title:"Fix the parser" () in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"big-pickle" ~provider:"opencode"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  Tui_app.create ~width:120 ~height:40 ?theme_mode tui

let stored_of pairs (setting : Tui_dialogs.setting) =
  List.assoc_opt (Tui_dialogs.setting_id setting) pairs

let () =
  (* startup batch subscribes 2031 and queries the scheme *)
  check "caps query subscribes 2031"
    (contains Tui_notty.caps_query "\027[?2031h");
  check "caps query asks ?997n"
    (contains Tui_notty.caps_query "\027[?997n");
  check "restore unsubscribes 2031"
    (contains Tui_notty.restore_sequence "\027[?2031l");

  (* decoder: ?997;2n is a light ColorScheme event, recorded *)
  let decoder = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed decoder "\027[?997;2n";
  check "997;2n -> Light event"
    (Tui_notty.decoder_next decoder = Some (`ColorScheme `Light));
  check "color_scheme_mode light"
    (Tui_notty.color_scheme_mode () = Some `Light);
  Tui_notty.decoder_feed decoder "\027[?997;1n";
  check "997;1n -> Dark event"
    (Tui_notty.decoder_next decoder = Some (`ColorScheme `Dark));
  check "color_scheme_mode dark"
    (Tui_notty.color_scheme_mode () = Some `Dark);
  (* unknown ps records but emits nothing *)
  Tui_notty.decoder_feed decoder "\027[?997;9n";
  check "997;9n no event" (Tui_notty.decoder_next decoder = None);
  check "997;9n unknown mode" (Tui_notty.color_scheme_mode () = None);
  Tui_notty.decoder_feed decoder "\027[?997;2n";
  ignore (Tui_notty.decoder_next decoder);

  (* system/absent: terminal report applies live *)
  let state = make_state () in
  check "starts dark" (state.Tui_app.theme_mode = Tui_theme.Dark);
  let state, _ = Tui_app.step_term_event state (`ColorScheme `Light) in
  check "system follows light" (state.Tui_app.theme_mode = Tui_theme.Light);
  let state, _ = Tui_app.step_term_event state (`ColorScheme `Dark) in
  check "system follows dark" (state.Tui_app.theme_mode = Tui_theme.Dark);
  let state =
    Tui_app.set_settings_stored state
      (stored_of [ ("theme.mode", Tui_dialogs.SString "system") ])
  in
  let state, _ = Tui_app.step_term_event state (`ColorScheme `Light) in
  check "explicit system follows light"
    (state.Tui_app.theme_mode = Tui_theme.Light);

  (* locked dark/light: report ignored (handleMode lock guard) *)
  let state = make_state () in
  let state =
    Tui_app.set_settings_stored state
      (stored_of [ ("theme.mode", Tui_dialogs.SString "dark") ])
  in
  let state, _ = Tui_app.step_term_event state (`ColorScheme `Light) in
  check "locked dark ignores light report"
    (state.Tui_app.theme_mode = Tui_theme.Dark);
  let state = make_state ~theme_mode:Tui_theme.Light () in
  let state =
    Tui_app.set_settings_stored state
      (stored_of [ ("theme.mode", Tui_dialogs.SString "light") ])
  in
  let state, _ = Tui_app.step_term_event state (`ColorScheme `Dark) in
  check "locked light ignores dark report"
    (state.Tui_app.theme_mode = Tui_theme.Light);

  (* unlock (free) applies the terminal's current scheme: last
     report above was light *)
  let state = make_state () in
  let state =
    Tui_app.set_settings_stored state
      (stored_of [ ("theme.mode", Tui_dialogs.SString "dark") ])
  in
  let state, action = Tui_app.dispatch_command state "theme.mode.lock" in
  check "unlock persists system"
    (action
    = Tui_app.Setting_changed ("theme.mode", Tui_dialogs.SString "system"));
  check "unlock applies terminal light"
    (state.Tui_app.theme_mode = Tui_theme.Light);
  (* and live reports follow again after unlock *)
  let state, _ = Tui_app.step_term_event state (`ColorScheme `Dark) in
  check "post-unlock follows dark"
    (state.Tui_app.theme_mode = Tui_theme.Dark);

  (* config shape: literals system/dark/light, default system *)
  (match
     List.find_opt
       (fun (s : Tui_dialogs.setting) -> s.path = [ "theme"; "mode" ])
       Tui_dialogs.settings
   with
  | Some setting ->
      check "dialog default system"
        (setting.default = Tui_dialogs.SString "system")
  | None -> check "theme.mode setting present" false);
  print_endline "par724 ok"

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("test_cxu_tips: " ^ name)

let entry text : Tui_input.history_entry =
  {
    text;
    mode = Tui_input.Normal;
    pasted = [];
    mentions = [];
    files = [];
    raw = None;
  }

let () =
  let history = [ entry "Fix the login bug"; entry "Fix the tests please" ] in
  let state =
    {
      (Tui_input.create ~history ()) with
      Tui_input.tips = true;
      text = "Fix the t";
      cursor = 9;
    }
  in
  check "history ghost"
    (Tui_input.tips_suggestion state = Some "ests please");
  let state, _ = Tui_input.step state Tui_input.Tab in
  check "tab accepts" (state.Tui_input.text = "Fix the tests please");
  let common =
    {
      (Tui_input.create ()) with
      Tui_input.tips = true;
      text = "修复失";
      cursor = String.length "修复失";
    }
  in
  check "common ghost"
    (Tui_input.tips_suggestion common = Some "败的测试");
  let off = { common with Tui_input.tips = false } in
  check "off no ghost" (Tui_input.tips_suggestion off = None);
  let slash =
    {
      (Tui_input.create ()) with
      Tui_input.tips = true;
      text = "/cx";
      cursor = 3;
    }
  in
  check "slash no ghost" (Tui_input.tips_suggestion slash = None);
  print_endline "test_cxu_tips ok"

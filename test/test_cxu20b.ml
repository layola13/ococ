open Ocaml_opencode_lib
(* cxu20-b panel mechanism: prompt cursor editing, alert
   body scroll window, fixed-length secret stars, confirm
   danger default, select filter round-trip fields. *)
let check name cond =
  if not cond then begin
    Printf.eprintf "FAIL %s\n" name;
    exit 1
  end

let prompt_state text cursor =
  let dialog =
    Tui_dialog.create ~kind:Tui_dialog.Commands ~title:"Prompt"
      ~title_placeholder:"Enter text" ~hide_list:true
      ~buttons:[ "Submit" ] []
  in
  { dialog with filter = text; filter_cursor = cursor }

let step state key = fst (Tui_dialog.step state key)

let () =
  (* cursor editing: insert mid-text, word/line deletes *)
  let s = prompt_state "hello world" 5 in
  let s = step s (Tui_dialog.Char ",") in
  check "insert at cursor" (s.filter = "hello, world");
  check "cursor after insert" (s.filter_cursor = 6);
  let s = step s Tui_dialog.Left in
  let s = step s Tui_dialog.Delete in
  check "delete at cursor" (s.filter = "hello world");
  let s = step s Tui_dialog.Ctrl_a in
  check "ctrl-a home" (s.filter_cursor = 0);
  let s = step s Tui_dialog.Ctrl_e in
  check "ctrl-e end" (s.filter_cursor = String.length s.filter);
  let s = step s Tui_dialog.Ctrl_w in
  check "ctrl-w word" (s.filter = "hello ");
  let s = step s Tui_dialog.Ctrl_u in
  check "ctrl-u line" (s.filter = "");
  let s = prompt_state "abcdef" 3 in
  let s = step s Tui_dialog.Ctrl_k in
  check "ctrl-k tail" (s.filter = "abc");
  let s = step s Tui_dialog.Home in
  let s = step s Tui_dialog.Backspace in
  check "backspace at home noop" (s.filter = "abc");
  (* secret stars fixed length *)
  let secret =
    {
      (prompt_state "sk-a-very-long-secret-key-value" 31) with
      mask_filter = true;
    }
  in
  check "secret fixed stars"
    (Tui_dialog.prompt_display secret = "********");
  (* no in-text cursor glyph: hardware cursor only, a drawn
     block beside it read as a double cursor *)
  let plain = prompt_state "https://api.example.ai/v1" 25 in
  check "prompt display no cursor glyph"
    (Tui_dialog.prompt_display plain = "https://api.example.ai/v1");
  check "prompt cursor col at edit position"
    (Tui_dialog.prompt_cursor_col plain = 25);
  check "secret cursor col after stars"
    (Tui_dialog.prompt_cursor_col secret = 8);
  let secret2 =
    { (prompt_state "x" 1) with mask_filter = true }
  in
  check "secret fixed stars short"
    (Tui_dialog.prompt_display secret2
     = Tui_dialog.prompt_display secret);
  (* alert body window + scroll *)
  let body =
    String.concat "\n"
      (List.init 60 (fun i -> Printf.sprintf "line %d" i))
  in
  let alert =
    Tui_dialog.create ~kind:Tui_dialog.Commands ~title:"Alert"
      ~title_placeholder:"" ~description:body
      ~render_filter:false ~hide_list:true ~buttons:[ "ok" ] []
  in
  let window = Tui_dialog.body_window ~width:100 ~height:40 alert in
  check "body window capped" (List.length window <= 22);
  check "body indicator"
    (String.length (List.nth window (List.length window - 1)) > 0
     && String.sub
          (List.nth window (List.length window - 1))
          0 3
        = "\xe2\x86\x91");
  let alert = step alert Tui_dialog.Page_down in
  let window2 =
    Tui_dialog.body_window ~width:100 ~height:40 alert
  in
  check "body page scroll" (List.hd window2 = "line 10");
  let alert = step alert Tui_dialog.End in
  let window3 =
    Tui_dialog.body_window ~width:100 ~height:40 alert
  in
  check "body end scroll"
    (List.mem "line 59" window3);
  let alert = step alert Tui_dialog.Home in
  check "body home scroll"
    (List.hd (Tui_dialog.body_window ~width:100 ~height:40 alert)
     = "line 0");
  (* confirm danger defaults to cancel; explicit false opts out *)
  let request =
    Tui_plugin_js.dialog_request_of_fields
      [ ("kind", Json.String "confirm"); ("title", Json.String "x") ]
  in
  check "danger default true" request.danger;
  let request =
    Tui_plugin_js.dialog_request_of_fields
      [
        ("kind", Json.String "confirm");
        ("title", Json.String "x");
        ("danger", Json.Bool false);
      ]
  in
  check "danger explicit false" (not request.danger);
  (* select filter round-trip fields *)
  let request =
    Tui_plugin_js.dialog_request_of_fields
      [
        ("kind", Json.String "select");
        ("title", Json.String "x");
        ("filter", Json.String "gpt");
        ("returnFilter", Json.Bool true);
      ]
  in
  check "filter preset" (request.filter = Some "gpt");
  check "return filter" request.return_filter;
  print_endline "cxu20b ok"

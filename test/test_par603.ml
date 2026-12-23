(* par603: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,agent,session_list,theme_list,skill,mcp,rename,
   go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/select.rs, local.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   agent,integration,go-upsell}.tsx).

   Gap fixed: an OAuth attempt with empty instructions rendered
   a blank paragraph (plus its gap row) in the auto OAuth view
   and in the Go connect view.  The original omits the row:
   dialogs/integration/mod.rs oauth_view adds instructions only
   when non-empty (dialog-integration.tsx Show when), and
   dialogs/go_upsell.rs render does the same
   (dialog-go-upsell.tsx Show when).  A present-but-empty
   notice still shows in oauth_view (notice is an Option), and
   the code/paste prompts always add the instructions text,
   empty or not -- both pinned below as contrasts. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par603: " ^ name)

let theme = Tui_theme.default

let render img = Tui_notty.render_to_string ~width:80 ~height:40 img

let oauth ?instructions ?notice () =
  render
    (Tui_pixel.connect_oauth_view_image ~theme ~width:80 ~height:40
       ~title:"Sign in" ~url:"https://example.test/auth" ?instructions
       ?notice ~message:Connect.waiting_authorization
       ~copy_title:"copy link" ~can_copy:true ~can_open:true ())

let go instructions =
  render
    (Tui_pixel.go_upsell_connect_image ~theme ~width:80 ~height:40
       ~attempt:
         {
           Tui_screens.go_url = "https://example.test/auth";
           go_instructions = instructions;
         }
       ())

let () =
  (* empty instructions: no row, exactly as no instructions *)
  check "oauth empty instructions omitted" (oauth ~instructions:"" () = oauth ());
  check "go empty instructions omitted" (go (Some "") = go None);
  (* non-empty instructions still show *)
  check "oauth instructions shown"
    (oauth ~instructions:"Enter the code" () <> oauth ());
  check "go instructions shown" (go (Some "Enter the code") <> go None);
  (* a present-but-empty notice still takes its row *)
  check "oauth empty notice kept" (oauth ~notice:"" () <> oauth ());
  (* code prompt: instructions are always added, even empty, so
     an empty-instructions attempt differs from one whose
     instructions carry text only by that text, and the row
     stands (rendering differs from the auto view's omission) *)
  let attempt instructions : Connect.attempt =
    {
      attempt_id = "att-1";
      url = "https://example.test/auth";
      instructions;
      notice = None;
      mode = `Code;
      paste = false;
      expires_ms = 0;
    }
  in
  let code instructions =
    render
      (Tui_pixel.connect_oauth_code_image ~theme ~width:80 ~height:40
         ~title:"Sign in" ~attempt:(attempt instructions) ~value:""
         ~cursor:0 ())
  in
  check "code instructions shown" (code "Enter the code" <> code "");
  print_endline "par603 ok"

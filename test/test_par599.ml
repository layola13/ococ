(* par599: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/local/src/model_pref.rs, tui/src/local.rs,
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx, component/model-options.tsx,
   model-preference.ts, util/connected-provider.ts).

   Gap fixed: the Go connect view's copy/open actions toast.
   dialogs/go_upsell.rs:664 copy() goes through
   dialogs/integration/mod.rs:977 copy_oauth -- info
   "Copied to clipboard" on success, error "Could not copy to
   the clipboard" on failure (its own wording; the integration
   dialog's copy at mod.rs:1224 says "Failed to copy to
   clipboard"). go_upsell.rs:654 open() toasts error "Could not
   open the browser. Copy the URL and continue manually." when
   the browser open fails (dialog-go-upsell.tsx:373/384 same).
   The replica's wiring ignored both results: pressing c or
   enter/o in the Go connect view copied/opened silently, with
   no confirmation and no failure signal. The subscribe link's
   open stays ignored, as in the original (go_upsell.rs:177,
   dialog-go-upsell.tsx:72 catch-empty). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par599: " ^ name)

let () =
  (* toast wording: success shared with the integration copy,
     failure is the Go view's own *)
  check "copied" (Connect.copied_to_clipboard = "Copied to clipboard");
  check "go copy failed"
    (Connect.go_copy_failed = "Could not copy to the clipboard");
  check "go copy failed differs from integration copy failure"
    (Connect.go_copy_failed <> "Failed to copy to clipboard");
  check "open failed"
    (Connect.could_not_open_browser
    = "Could not open the browser. Copy the URL and continue manually.");
  (* what c copies: the OAUTH_CODE match in the instructions,
     else the URL (go_upsell.rs copy_oauth / dialog-go-upsell
     copy()) *)
  let attempt instructions =
    {
      Tui_screens.go_url = "https://example.test/auth";
      go_instructions = instructions;
    }
  in
  check "copy code"
    (Tui_app.go_connect_copy_value
       (attempt (Some "Enter code R283-GOUEO to continue"))
    = "R283-GOUEO");
  check "copy url without code"
    (Tui_app.go_connect_copy_value (attempt (Some "Open the link"))
    = "https://example.test/auth");
  check "copy url without instructions"
    (Tui_app.go_connect_copy_value (attempt None)
    = "https://example.test/auth");
  print_endline "par599 ok"

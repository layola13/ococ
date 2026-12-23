(* par655: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   Gap fixed: editing a connect form text/number/integer field
   cleared its validation error as soon as the typed value
   became valid. The original text field only ever sets the
   error on a failed confirm and never clears it while typing
   (dialogs/integration/form.rs text(): set_error runs only in
   on_confirm; dialog-integration.tsx textAnswer likewise has
   no onContentChange). The clear-on-valid edit belongs only
   to the string-with-custom choice's own-answer editor
   (dialog-integration.tsx StringChoiceField onContentChange),
   which keeps it below. So a corrected text answer still
   shows the stale error until the next confirm replaces or
   leaves it. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par655: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let state = Tui_app.create ~width:80 ~height:40 tui

let form_of ?(editing = false) ?(text = "") ?error fields :
    Tui_app.connect_form =
  {
    cf_integration = "anthropic";
    cf_method = "browser";
    cf_title = "Sign in";
    cf_fields = fields;
    cf_answers = [];
    cf_done = [];
    cf_selected = 0;
    cf_editing = editing;
    cf_text = text;
    cf_cursor = String.length text;
    cf_error = error;
    cf_opened = false;
    cf_opening = false;
    cf_multi = [];
    cf_filter = "";
    cf_scroll = None;
  }

let form_after form key =
  let state =
    { state with Tui_app.connect_view = Some (Tui_app.Connect_form form) }
  in
  let state, _ = Tui_app.step_connect_form state form key in
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_form form) -> form
  | _ -> failwith "par655: expected connect form"

(* --- text field: a failed confirm's error stands while typing --- *)

let text_field =
  Auth_login.form_field ~title:"Workspace" ~min_length:3 ~key:"workspace"
    "string"

let () =
  let form = form_after (form_of ~text:"ab" [ text_field ]) Tui_dialog.Enter in
  check "invalid text confirm sets error" (form.cf_error <> None);
  let error = form.cf_error in
  let form = form_after form (Tui_dialog.Char "c") in
  check "typing to a valid text keeps the error"
    (form.cf_text = "abc" && form.cf_error = error);
  let form = form_after form Tui_dialog.Backspace in
  check "deleting back keeps the error"
    (form.cf_text = "ab" && form.cf_error = error);
  (* ctrl+c clears the editor text, not the error slot *)
  let form = form_after form Tui_dialog.Ctrl_c in
  check "ctrl+c clears text, error stands"
    (form.cf_text = "" && form.cf_error = error);
  (* the next confirm is what settles it: valid text answers *)
  let form = form_of ~text:"abc" ?error [ text_field ] in
  let state =
    { state with Tui_app.connect_view = Some (Tui_app.Connect_form form) }
  in
  let state, _action =
    Tui_app.step_connect_form state form Tui_dialog.Enter
  in
  check "valid confirm after stale error leaves the field"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_form _) -> false
     | _ -> true)

(* --- number field: same, the error is confirm-only --- *)

let () =
  let field =
    Auth_login.form_field ~title:"Port" ~minimum:10. ~key:"port" "number"
  in
  let form = form_after (form_of ~text:"1" [ field ]) Tui_dialog.Enter in
  check "invalid number confirm sets error" (form.cf_error <> None);
  let error = form.cf_error in
  let form = form_after form (Tui_dialog.Char "0") in
  check "typing to a valid number keeps the error"
    (form.cf_text = "10" && form.cf_error = error)

(* --- string-with-custom choice: its own-answer editor does
   clear the error once the typed answer validates
   (dialog-integration.tsx onContentChange) --- *)

let () =
  let field =
    Auth_login.form_field ~title:"Deployment" ~custom:true ~min_length:3
      ~options:[ ("abcd", "Long enough") ] ~key:"deployment" "string"
  in
  let form =
    form_after
      (form_of ~editing:true ~text:"ab" ~error:"too short" [ field ])
      (Tui_dialog.Char "c")
  in
  check "choice editor clears error when valid"
    (form.cf_text = "abc" && form.cf_error = None);
  let form =
    form_after
      (form_of ~editing:true ~text:"a" ~error:"too short" [ field ])
      (Tui_dialog.Char "b")
  in
  check "choice editor keeps error while still invalid"
    (form.cf_text = "ab" && form.cf_error = Some "too short")

let () = print_endline "test_par655 ok"

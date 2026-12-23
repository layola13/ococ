(* par591: dialogs/connect/model picker/auth TUI rescan vs
   opencode v2.6.6 (cli-rs dialogs/model.rs,
   dialogs/integration/mod.rs, dialogs/integration/form.rs,
   ui/select.rs and the TS dialog-model/dialog-integration,
   read as text only).

   Gap fixed: build_manage subscribes to the catalog, so an
   external account rename/add/remove refreshes the open
   manage-accounts dialog in place, and an active-account
   change reopens it (filter re-applied, delete confirm
   disarmed). ococ only refreshed the model/connect list;
   with the accounts view replacing that list, external
   catalog changes left it stale. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par591: " ^ name)

let credential id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status = None; identity = None }

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let enter = `Key (`ASCII 'M', [ `Ctrl ])

let step state event = fst (Tui_app.step_term_event state event)

let integration connections =
  Connect.integration ~id:"anthropic" ~name:"Anthropic"
    ~methods:
      [
        Auth_login.OAuth_method
          { id = "browser"; label = "Sign in"; form = None };
        Auth_login.Key_method { label = None; form = None };
      ]
    ~connections ()

let alice = credential "cred-alice" "alice@example.com"
let bob = credential "cred-bob" "bob@example.com"
let carol = credential "cred-carol" "carol@example.com"

let open_accounts connections =
  let state =
    Tui_app.create ~width:80 ~height:40
      ~integrations:[ integration connections ] tui
  in
  let state, _ = Tui_app.dispatch_command state "provider.connect" in
  step state enter

let accounts_of state =
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_accounts { dialog; deleting; _ }) ->
      (dialog, deleting)
  | _ -> failwith "par591: expected accounts view"

let with_accounts state dialog deleting =
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_accounts { integration_id; _ }) ->
      {
        state with
        Tui_app.connect_view =
          Some (Tui_app.Connect_accounts { integration_id; dialog; deleting });
      }
  | _ -> failwith "par591: expected accounts view"

let values dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.value)
    dialog.Tui_dialog.options

let selected_value dialog =
  match Tui_dialog.selected_option dialog with
  | Some item -> item.Tui_dialog.value
  | None -> ""

let select_value dialog value =
  let rec find index = function
    | [] -> failwith ("par591: no visible row " ^ value)
    | (item : Tui_dialog.item) :: rest ->
        if item.value = value then index else find (index + 1) rest
  in
  {
    dialog with
    Tui_dialog.selected = find 0 (Tui_dialog.visible_options dialog);
  }

let current_values dialog =
  dialog.Tui_dialog.options
  |> List.filter_map (fun (item : Tui_dialog.item) ->
         if item.current then Some item.value else None)

let contains needle text =
  let rec go index =
    index + String.length needle <= String.length text
    && (String.sub text index (String.length needle) = needle
       || go (index + 1))
  in
  go 0

(* External rename/add with the same active account refreshes in
   place: filter, selection by value and scroll all stand
   (build_manage refresh / preserveSelection). *)
let () =
  let state = open_accounts [ alice; bob; carol ] in
  let dialog, _ = accounts_of state in
  let dialog =
    select_value
      {
        dialog with
        Tui_dialog.filter = "example";
        scroll_offset = 2;
        scroll_reveal = false;
        scroll_center = false;
      }
      "cred-bob"
  in
  let state = with_accounts state dialog None in
  check "setup selects bob" (selected_value dialog = "cred-bob");
  let renamed_carol = credential "cred-carol" "caroline@example.com" in
  let dave = credential "cred-dave" "dave@example.com" in
  let state =
    Tui_app.set_integrations state
      [ integration [ alice; bob; renamed_carol; dave ] ]
  in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "external add appears" (List.mem "cred-dave" (values dialog));
  check "external rename appears"
    (List.exists
       (fun (item : Tui_dialog.item) -> item.title = "caroline@example.com")
       dialog.Tui_dialog.options);
  check "refresh keeps filter" (dialog.Tui_dialog.filter = "example");
  check "refresh keeps selection by value"
    (selected_value dialog = "cred-bob");
  check "refresh keeps scroll"
    (dialog.Tui_dialog.scroll_offset = 2
    && not dialog.Tui_dialog.scroll_reveal
    && not dialog.Tui_dialog.scroll_center);
  check "refresh keeps no delete confirm" (deleting = None);
  check "refresh keeps active account"
    (current_values dialog = [ "cred-alice" ])

(* Same-active refresh also keeps an armed delete confirm and its
   confirm title (no filter standing over the renamed row). *)
let () =
  let state = open_accounts [ alice; bob; carol ] in
  let dialog, _ = accounts_of state in
  let dialog = { dialog with Tui_dialog.selected = 2 } in
  let state = with_accounts state dialog (Some "cred-bob") in
  let renamed_carol = credential "cred-carol" "caroline@example.com" in
  let dave = credential "cred-dave" "dave@example.com" in
  let state =
    Tui_app.set_integrations state
      [ integration [ alice; bob; renamed_carol; dave ] ]
  in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "confirm refresh keeps selection"
    (selected_value dialog = "cred-bob");
  check "confirm refresh keeps delete confirm"
    (deleting = Some "cred-bob");
  check "confirm refresh keeps confirm title"
    (match Tui_dialog.selected_option dialog with
     | Some item -> contains "again to confirm" item.title
     | None -> false)

(* An external active-account change reopens manage-accounts on
   the selected row, centered, with the delete confirm disarmed
   (dialog replace keeps nothing). *)
let () =
  let state = open_accounts [ alice; bob; carol ] in
  let dialog, _ = accounts_of state in
  let dialog =
    {
      dialog with
      Tui_dialog.selected = 2;
      scroll_offset = 2;
      scroll_center = false;
    }
  in
  let state = with_accounts state dialog (Some "cred-bob") in
  check "setup selects bob without filter"
    (selected_value dialog = "cred-bob");
  let state =
    Tui_app.set_integrations state [ integration [ bob; alice; carol ] ]
  in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "active change moves current marker"
    (current_values dialog = [ "cred-bob" ]);
  check "active change keeps selected row"
    (selected_value dialog = "cred-bob");
  check "active change disarms delete confirm" (deleting = None);
  check "active change recenters"
    (dialog.Tui_dialog.scroll_offset = 0 && dialog.Tui_dialog.scroll_center)

(* With a filter standing, the active-change reopen re-applies it
   and selects its first match, footer following that row. *)
let () =
  let state = open_accounts [ alice; bob; carol ] in
  let dialog, _ = accounts_of state in
  let dialog =
    select_value
      { dialog with Tui_dialog.filter = "example" }
      "cred-carol"
  in
  let state = with_accounts state dialog (Some "cred-carol") in
  check "setup selects carol under filter"
    (selected_value dialog = "cred-carol");
  let state =
    Tui_app.set_integrations state [ integration [ bob; alice; carol ] ]
  in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "active reopen keeps filter" (dialog.Tui_dialog.filter = "example");
  check "active reopen selects first filter match"
    (selected_value dialog = "cred-bob");
  check "active reopen footer follows first match"
    (List.map fst dialog.Tui_dialog.footer_actions
    = [ "rename"; "remove account" ]);
  check "active reopen disarms delete confirm" (deleting = None)

(* A member the catalog no longer lists falls back to its captured
   row: the dialog stands instead of vanishing. *)
let () =
  let state = open_accounts [ alice; bob ] in
  let dialog, _ = accounts_of state in
  let state = with_accounts state dialog (Some "cred-alice") in
  let before = values dialog in
  let state = Tui_app.set_integrations state [] in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "vanished integration keeps captured accounts"
    (values dialog = before);
  check "vanished integration keeps delete confirm"
    (deleting = Some "cred-alice")

let () = print_endline "par591 ok"

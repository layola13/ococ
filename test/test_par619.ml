(* par619: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,fuzzy}.rs, crates/tui/src/local.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   Gap fixed: manage-accounts active marking is by credential id,
   not by row position. dialogs/integration/mod.rs
   active_accounts lists each member's first credential id
   (member order, duplicates kept); options() marks a row
   current when active.contains(connection.id) and choose()
   returns early on the same membership test (dialog-integration
   .tsx active().includes(connection.id) likewise), after the
   status check. The replica marked only each member's first
   row, so a duplicate row carrying the active id -- a second
   copy within one member, or a later row of another member --
   showed no current marker and choosing it re-activated the
   credential instead of doing nothing.

   The refresh comparison also reads the built active_accounts
   list itself (build_manage built.1), not the marked rows: a
   duplicate active row appearing refreshes in place with the
   delete confirm standing, while one of two members sharing a
   first credential id dropping it reopens and disarms. The
   built list now rides the dialog state, since the markers no
   longer encode it. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par619: " ^ name)

let credential ?status ?identity id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status; identity }

let integration ?(methods = [ Auth_login.Key_method { label = None; form = None } ])
    id name connections =
  Connect.integration ~id ~name ~methods ~connections ()

let active_flags members =
  List.map
    (fun (account : Connect.account) ->
      (account.credential_id, account.active))
    (Connect.accounts members)

(* --- duplicate id within one member: both rows current/inert --- *)

let () =
  let item =
    integration "anthropic" "Anthropic"
      [
        credential "dup" "Alice";
        credential "dup" "Alice twin";
        credential "bob" "Bob";
      ]
  in
  let members = [ item ] in
  check "active_accounts is the first credential id"
    (Connect.active_accounts members = [ "dup" ]);
  check "duplicate active row is marked too"
    (active_flags members
     = [ ("dup", true); ("dup", true); ("bob", false) ]);
  let dialog =
    Connect.accounts_dialog ~new_designs:true members
      (Connect.choices members)
  in
  check "dialog marks both duplicate rows current"
    (dialog.Tui_dialog.options
     |> List.filter_map (fun (item : Tui_dialog.item) ->
            if item.current then Some item.value else None)
     = [ "dup"; "dup" ]);
  check "dialog carries the built active list"
    (dialog.Tui_dialog.connect_active_accounts = [ "dup" ]);
  let twin =
    List.find
      (fun (account : Connect.account) -> account.label = "Alice twin")
      (Connect.accounts members)
  in
  check "choosing the duplicate active row does nothing"
    (Connect.account_select twin = Connect.Already_active)

(* --- a status on the duplicate row still wins over active --- *)

let () =
  let status : Auth_models.status =
    { message = "needs_auth"; url = Some "https://example.test/auth" }
  in
  let item =
    integration "anthropic" "Anthropic"
      [
        credential "dup" "Alice";
        credential ~status "dup" "Alice twin";
      ]
  in
  let twin =
    List.find
      (fun (account : Connect.account) -> account.label = "Alice twin")
      (Connect.accounts [ item ])
  in
  check "status url opens before the active check"
    (Connect.account_select twin
     = Connect.Open_status_url "https://example.test/auth")

(* --- cross-member: a later row carrying another member's
       first id is current; env rows do not count as first --- *)

let () =
  let anthropic =
    integration "anthropic" "Anthropic"
      [
        Auth_models.Env_connection { name = "ANTHROPIC_API_KEY"; status = None };
        credential "alice" "Alice";
        credential "shared" "Shared (anthropic)";
      ]
  in
  let claude =
    integration "claude-agent" "Claude Agent"
      [ credential "shared" "Shared (claude)"; credential "carol" "Carol" ]
  in
  let empty = integration "empty" "Empty" [] in
  let members = [ anthropic; claude; empty ] in
  check "active_accounts per member, env skipped, empty omitted"
    (Connect.active_accounts members = [ "alice"; "shared" ]);
  check "later row with an active id is marked"
    (active_flags members
     = [
         ("alice", true);
         ("shared", true);
         ("shared", true);
         ("carol", false);
       ]);
  let later =
    List.find
      (fun (account : Connect.account) ->
        account.label = "Shared (anthropic)")
      (Connect.accounts members)
  in
  check "choosing the cross-member duplicate does nothing"
    (Connect.account_select later = Connect.Already_active);
  (* two members sharing a first id list it twice *)
  let both =
    [
      integration "anthropic" "Anthropic" [ credential "shared" "A" ];
      integration "claude-agent" "Claude Agent" [ credential "shared" "C" ];
    ]
  in
  check "shared first id is listed per member"
    (Connect.active_accounts both = [ "shared"; "shared" ])

(* --- refresh: duplicate active row appearing stays in place;
       a shared first id dropping from one member reopens --- *)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let enter = `Key (`ASCII 'M', [ `Ctrl ])

let step state event = fst (Tui_app.step_term_event state event)

let open_accounts integrations =
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations tui
  in
  let state, _ = Tui_app.dispatch_command state "provider.connect" in
  step state enter

let accounts_of state =
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_accounts { dialog; deleting; _ }) ->
      (dialog, deleting)
  | _ -> failwith "par619: expected accounts view"

let with_deleting state deleting =
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_accounts { integration_id; dialog; _ }) ->
      {
        state with
        Tui_app.connect_view =
          Some (Tui_app.Connect_accounts { integration_id; dialog; deleting });
      }
  | _ -> failwith "par619: expected accounts view"

let current_values dialog =
  dialog.Tui_dialog.options
  |> List.filter_map (fun (item : Tui_dialog.item) ->
         if item.current then Some item.value else None)

let () =
  let alice = credential "alice" "alice@example.com" in
  let bob = credential "bob" "bob@example.com" in
  let state =
    open_accounts [ integration "anthropic" "Anthropic" [ alice; bob ] ]
  in
  let state = with_deleting state (Some "bob") in
  let twin = credential "alice" "alice-twin@example.com" in
  let state =
    Tui_app.set_integrations state
      [ integration "anthropic" "Anthropic" [ alice; twin; bob ] ]
  in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "duplicate active row appears marked current"
    (current_values dialog = [ "alice"; "alice" ]);
  check "duplicate appearing refreshes in place, confirm stands"
    (deleting = Some "bob")

let () =
  let shared_a = credential "shared" "shared-a@example.com" in
  let shared_c = credential "shared" "shared-c@example.com" in
  let state =
    open_accounts
      [
        integration "anthropic" "Anthropic" [ shared_a ];
        integration "claude-agent" "Claude Agent" [ shared_c ];
      ]
  in
  let dialog, _ = accounts_of state in
  check "both shared rows current at open"
    (current_values dialog = [ "shared"; "shared" ]);
  let state = with_deleting state (Some "shared") in
  let state =
    Tui_app.set_integrations state
      [
        integration "anthropic" "Anthropic" [ shared_a ];
        integration "claude-agent" "Claude Agent" [];
      ]
  in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog, deleting = accounts_of state in
  check "shared first id dropping reopens, confirm disarmed"
    (deleting = None);
  check "reopen recenters" (dialog.Tui_dialog.scroll_center);
  check "one shared row remains current"
    (current_values dialog = [ "shared" ])

let () = print_endline "test_par619 ok"

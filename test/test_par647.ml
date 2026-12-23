(* par647: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/integration/mod.rs
   build_manage, crates/ui/src/select.rs register_layer,
   packages/tui/src/component/dialog-integration.tsx
   manageConnections).

   Gap fixed: the rename action's hidden_when (shared) reads
   every credential carrying the selected id --
   all_credentials(&current).iter().any(|item| item.id == *id
   && identity(item).is_some()) -- and the keymap command is
   enabled only while not hidden. The replica read the first
   row with that id, so when a duplicate credential id's later
   row (within one member, or under another member) carried
   the shared identity and the first row did not, rename still
   showed in the footer and ctrl+r still opened it. An empty
   identity counts (is_some). The rename label and the delete
   toast still read the first row, as remove()/rename() do. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par647: " ^ name)

let credential ?identity id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status = None; identity }

let integration ?(methods = [ Auth_login.Key_method { label = None; form = None } ])
    id name connections =
  Connect.integration ~id ~name ~methods ~connections ()

let footer_titles members selected =
  let dialog =
    Connect.accounts_dialog ~new_designs:true ~selected members
      (Connect.choices members)
  in
  List.map fst dialog.Tui_dialog.footer_actions

(* --- duplicate id, identity on the later row: rename hidden --- *)

let () =
  let members =
    [
      integration "anthropic" "Anthropic"
        [
          credential "dup" "alice";
          credential ~identity:"alice@example.com" "dup" "alice twin";
        ];
    ]
  in
  check "shared identity reads past the first duplicate row"
    (Connect.shared_identity members "dup" = Some "alice@example.com");
  check "rename hidden, remove account stays"
    (footer_titles members "dup" = [ "remove account" ]);
  (* an empty identity is still an identity *)
  let members =
    [
      integration "anthropic" "Anthropic"
        [ credential "dup" "alice"; credential ~identity:"" "dup" "alice twin" ];
    ]
  in
  check "empty identity on the later duplicate hides rename"
    (Connect.shared_identity members "dup" = Some ""
    && footer_titles members "dup" = [ "remove account" ]);
  (* identity first, plain duplicate after: already hidden *)
  let members =
    [
      integration "anthropic" "Anthropic"
        [
          credential ~identity:"alice@example.com" "dup" "alice";
          credential "dup" "alice twin";
        ];
    ]
  in
  check "identity on the first duplicate hides rename"
    (footer_titles members "dup" = [ "remove account" ])

(* --- identity under another member, same id --- *)

let () =
  let members =
    [
      integration "anthropic" "Anthropic" [ credential "dup" "alice" ];
      integration "claude-agent" "Claude Agent"
        [ credential ~identity:"alice@example.com" "dup" "alice (claude)" ];
    ]
  in
  check "cross-member duplicate identity hides rename"
    (footer_titles members "dup" = [ "remove account" ])

(* --- no identity on the selected id: rename stands --- *)

let () =
  let members =
    [
      integration "anthropic" "Anthropic"
        [
          credential "dup" "alice";
          credential "dup" "alice twin";
          credential ~identity:"bob@example.com" "bob" "bob";
        ];
    ]
  in
  check "another id's identity does not hide rename"
    (Connect.shared_identity members "dup" = None
    && footer_titles members "dup" = [ "rename"; "remove account" ]);
  check "the identity row itself hides rename"
    (footer_titles members "bob" = [ "remove account" ])

(* --- ctrl+r follows the same gate in the live dialog --- *)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let step state event = fst (Tui_app.step_term_event state event)

let enter = `Key (`ASCII 'M', [ `Ctrl ])
let ctrl_r = `Key (`ASCII 'r', [ `Ctrl ])
let down = `Key (`Arrow `Down, [])

let open_accounts integrations =
  let state = Tui_app.create ~width:80 ~height:40 ~integrations tui in
  let state, _ = Tui_app.dispatch_command state "provider.connect" in
  step state enter

let () =
  (* identity on the later duplicate: no Add row, first sorted
     row is the dup id, ctrl+r must not open rename *)
  let state =
    open_accounts
      [
        integration "anthropic" "Anthropic"
          [
            credential "dup" "alice";
            credential ~identity:"alice@example.com" "dup" "alice twin";
          ];
      ]
  in
  let state = step state ctrl_r in
  check "ctrl+r stays in accounts when a duplicate carries identity"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_accounts _) -> true
     | _ -> false);
  (* no identity anywhere: Add account leads, down to the dup
     row, ctrl+r opens rename prefilled with the first row *)
  let state =
    open_accounts
      [
        integration "anthropic" "Anthropic"
          [ credential "dup" "alice"; credential "dup" "alice twin" ];
      ]
  in
  let state = step state down in
  let state = step state ctrl_r in
  check "ctrl+r opens rename without identity, first row label"
    (match state.Tui_app.connect_view with
     | Some
         (Tui_app.Connect_rename_account
            { credential_id = "dup"; text = "alice"; _ }) ->
         true
     | _ -> false)

let () = print_endline "test_par647 ok"

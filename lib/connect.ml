(* /connect (provider.connect) 1:1 logic, mirroring opencode:
   - packages/tui/src/component/dialog-integration.tsx (integration
     list, manage accounts, select method, key/oauth/command/external
     flows, form answers, connected toast)
   - packages/tui/src/app.tsx provider.connect command (slash
     connect, aliases login/auth, suggested when not connected,
     onConnected -> openAfterSignIn model picker)
   - packages/tui/src/util/connected-provider.ts hasConnectedProvider
   - packages/core/src/plugin/provider/opencode.ts (OpenCode Console
     device OAuth, org selection, refresh/revoke, console config)
   - packages/core/src/console-access.ts (default server, legacy
     host rewrite, x-org-id header)
   - packages/core/src/plugin/provider/{google-ai-plan,chatgpt,
     claude-agent/integration}.ts registration labels
   - packages/tui/src/config/keybind.ts dialog.integration.*
   The CLI auth surface (login/logout/export/import/switch/list)
   lives in Auth_login/Auth_models over the same Integration method
   and connection shapes; this module is the TUI side plus the
   console protocol decisions. Transport, browser opening, clipboard
   and credential persistence are injected by the caller; no real
   login happens here. *)

(* --- integration shape (Integration.Info) --- *)

type status = Auth_models.status

type integration = {
  id : string;
  name : string;
  metadata_source : string option;
  methods : Auth_login.method_ list;
  connections : Auth_models.connection list;
  experimental_status : status option;
}

let integration ?metadata_source ?experimental_status ~id ~name ~methods
    ~connections () =
  { id; name; metadata_source; methods; connections; experimental_status }

let of_auth_login (item : Auth_login.integration) =
  {
    id = item.id;
    name = item.name;
    metadata_source = item.metadata_source;
    methods = item.methods;
    connections = item.connections;
    experimental_status = item.experimental_status;
  }

let to_auth_login item : Auth_login.integration =
  {
    id = item.id;
    name = item.name;
    metadata_source = item.metadata_source;
    methods = item.methods;
    connections = item.connections;
    experimental_status = item.experimental_status;
  }

(* dialog-integration.tsx INTEGRATION_PRIORITY / LISTED_UNDER.
   Note this differs from the CLI login priority in Auth_login
   (opencode-go first there, opencode first here). *)
let priority =
  [
    ("opencode", 0);
    ("opencode-go", 1);
    ("google-ai-plan", 2);
    ("openai", 3);
    ("anthropic", 4);
    ("claude-agent", 5);
    ("github-copilot", 6);
    ("google", 7);
  ]

let listed_under = [ ("claude-agent", "anthropic") ]

let credential_connections item =
  List.filter_map
    (function
      | Auth_models.Credential_connection _ as connection -> Some connection
      | Auth_models.Env_connection _ -> None)
    item.connections

let connection_summary connections =
  match connections with
  | [] -> ""
  | [ Auth_models.Credential_connection { label; _ } ] -> label
  | [ Auth_models.Env_connection { name; _ } ] -> "$" ^ name
  | _ -> Printf.sprintf "%d connections" (List.length connections)

(* integrationOptions: OpenCode Go only listed for people who already
   saved a Go key; an integration listed under another row is hidden
   when that row exists; priority, then name, then id. *)
let options list =
  list
  |> List.filter (fun item ->
         item.id <> "opencode-go" || credential_connections item <> [])
  |> List.filter (fun item ->
         not
           (List.exists
              (fun other ->
                List.assoc_opt item.id listed_under = Some other.id)
              list))
  |> List.stable_sort (fun a b ->
         let rank item =
           Option.value (List.assoc_opt item.id priority) ~default:99
         in
         match compare (rank a) (rank b) with
         | 0 -> (
             match Fuzzy.locale_compare a.name b.name with
             | 0 -> Fuzzy.locale_compare a.id b.id
             | other -> other)
         | other -> other)

(* DialogIntegration list: the connect menu leaves MCP servers to the
   MCP dialog; with an integrationID only that row shows. *)
let visible ?integration_id list =
  options list
  |> List.filter (fun item ->
         match integration_id with
         | None -> item.metadata_source <> Some "mcp"
         | Some id -> item.id = id)

(* integrationMembers: the row plus the ones listed under it, whose
   sign-ins and accounts its row offers. *)
let members item list =
  item
  :: List.filter
       (fun other -> List.assoc_opt other.id listed_under = Some item.id)
       list

(* connectMethods/connectChoices: env dropped, key methods last
   (stable), across all members for choices. *)
let connect_methods item = Auth_login.connect_methods (to_auth_login item)

type choice = { integration : integration; method_ : Auth_login.method_ }

let choices members =
  members
  |> List.concat_map (fun item ->
         List.map
           (fun method_ -> { integration = item; method_ })
           (connect_methods item))
  |> List.stable_sort (fun a b ->
         compare
           (match a.method_ with Auth_login.Key_method _ -> 1 | _ -> 0)
           (match b.method_ with Auth_login.Key_method _ -> 1 | _ -> 0))

(* --- the integration list dialog --- *)

let dialog_title = "Connect an integration"
let empty_text = "No integrations available"
let no_match_text = "No integrations found"
let sign_in_required = "Sign in required \xe2\x86\x92"
let environment_only = "Environment only"

type row = {
  title : string;
  value : string;
  search_text : string;
  description : string option;
  footer : string option;
  footer_warning : bool;
  category : string; (* "Popular" | "Services" *)
  disabled : bool;
  gutter_check : bool; (* green check when connected, no status *)
  action : [ `Manage | `Select_method ];
}

let row_of list item =
  let members = members item list in
  let choices = choices members in
  let credentials = List.concat_map credential_connections members in
  let connections = List.concat_map (fun m -> m.connections) members in
  let status =
    List.find_map
      (fun member ->
        match member.connections with
        | Auth_models.Credential_connection { status; _ } :: _
        | Auth_models.Env_connection { status; _ } :: _ ->
            (match status with
             | Some _ -> status
             | None -> member.experimental_status)
        | [] -> member.experimental_status)
      members
  in
  {
    title = item.name;
    value = item.id;
    search_text =
      String.concat " "
        (item.id
        :: List.concat_map
             (fun member -> [ member.id; member.name ])
             (match members with _ :: rest -> rest | [] -> []));
    description = (if choices = [] then Some environment_only else None);
    footer =
      (match status with
       | Some _ -> Some sign_in_required
       | None ->
           let summary = connection_summary connections in
           if summary = "" then None else Some summary);
    footer_warning = status <> None;
    category =
      (if List.mem_assoc item.id priority then "Popular" else "Services");
    disabled = choices = [] && credentials = [];
    gutter_check = connections <> [] && status = None;
    action = (if credentials <> [] then `Manage else `Select_method);
  }

let rows ?integration_id list =
  List.map (row_of list) (visible ?integration_id list)

let dialog ?integration_id ?theme ?color_enabled ?(new_designs = true) list =
  let options =
    List.map
      (fun row ->
        Tui_dialog.make_item ?description:row.description ?footer:row.footer
          ~category:row.category ~search_text:row.search_text
          ~disabled:row.disabled ~footer_warning:row.footer_warning
          ?gutter:(if row.gutter_check then Some "\xe2\x9c\x93" else None)
          ~value:row.value ~title:row.title ())
      (rows ?integration_id list)
  in
  Tui_dialog.create ?theme ?color_enabled ~new_designs
    ~kind:Tui_dialog.Commands ~title:dialog_title
    ~title_placeholder:"Search"
    ~empty_view:empty_text ~no_match_view:no_match_text options

(* autoConnect: existing credentials open account management,
   otherwise straight to method selection. *)
let auto_connect_action list item =
  let members = members item list in
  if List.exists (fun m -> credential_connections m <> []) members then
    `Manage
  else `Select_method

(* --- manage connected accounts --- *)

let add_account_title = "Add account"
let connected_accounts_category = "Connected accounts"
let rename_title = "Rename account"
let rename_placeholder = "Account name"

(* keybind.ts dialog.integration.* *)
let rename_key = "ctrl+r"
let delete_key = "ctrl+d"
let copy_key = "tab"
let rename_action_title = "rename"
let delete_action_title ~new_designs =
  if new_designs then "remove account" else "delete"

type account = {
  member_id : string;
  credential_id : string;
  label : string;
  identity : string option;
  status : status option;
  active : bool;
}

(* dialogs/integration active_accounts: each member has its own
   active account, the first credential connection of each member
   (env connections do not count), in member order, duplicates
   kept -- two members whose first credential shares an id list
   it twice. The manage dialog's built state is this list, and a
   catalog change reopens it only when the list itself changes. *)
let active_accounts members =
  List.filter_map
    (fun member ->
      match credential_connections member with
      | Auth_models.Credential_connection { id; _ } :: _ -> Some id
      | _ -> None)
    members

(* dialogs/integration options/choose: a row is current, and
   choosing it does nothing, when its credential id is in
   active_accounts -- membership by id, not first-row position,
   so a second row carrying the active id (a duplicate within a
   member, or another member's later row) is marked and inert
   too. A status still wins over the active check in choose. *)
let accounts members =
  let active = active_accounts members in
  List.concat_map
    (fun member ->
      credential_connections member
      |> List.map (fun connection ->
             match connection with
             | Auth_models.Credential_connection
                 { id; label; status; identity; _ } ->
                 {
                   member_id = member.id;
                   credential_id = id;
                   label;
                   identity;
                   status;
                   active = List.mem id active;
                 }
             | Auth_models.Env_connection _ -> assert false))
    members

(* dialogs/integration adding(): an identity has one sign-in, so
   adding another account is not offered once any credential
   carries an identity -- identity.is_some(), an empty identity
   still counts. *)
let adding_account members choices =
  choices <> []
  && List.for_all
       (fun account -> account.identity = None)
       (accounts members)

(* dialogs/integration sorted_credentials: localeCompare on the
   label, then the credential id's plain string compare. *)
let sorted_accounts members =
  List.stable_sort
    (fun a b ->
      match Fuzzy.locale_compare a.label b.label with
      | 0 -> String.compare a.credential_id b.credential_id
      | other -> other)
    (accounts members)

let confirm_delete_title ~delete_shortcut account =
  (* dialogs/integration options(): Some(identity) reads the
     sign-out wording even when the identity is empty *)
  match account.identity with
  | Some identity ->
      Printf.sprintf "Press %s again to sign out of %s" delete_shortcut
        identity
  | None -> Printf.sprintf "Press %s again to confirm" delete_shortcut

type account_action =
  | Open_status_url of string
  | Reconnect of string (* member integration id *)
  | Activate of string (* credential id *)
  | Already_active

(* dialog-integration.tsx ClaudeAgentSetup (2.7) *)
let claude_agent_id = "claude-agent"
let claude_login_command = "claude auth login"
let claude_setup_title = "Connect Claude Agent"
let claude_setup_text =
  "Use your Claude plan or another Claude Code login. Install Claude \
   Code and sign in first."
let claude_sign_in_command_label = "Sign-in command"
let claude_checking_text = "Checking Claude Code\xe2\x80\xa6"
(* First credential connection's status problem, if any: the
   server lists the active account first and its status carries
   the latest check of `claude`. *)
let claude_problem integration =
  match credential_connections integration with
  | Auth_models.Credential_connection { status = Some status; _ } :: _ ->
      Some status.Auth_models.message
  | _ -> None

let account_select account =
  match account.status with
  (* dialog-integration.tsx manageConnections (2.7): a Claude
     Agent status row goes to the setup step, never opens the
     status url; other status urls open as-is, even empty ones
     (the open then fails with a toast) *)
  | Some _ when account.member_id = claude_agent_id ->
      Reconnect account.member_id
  | Some { url = Some url; _ } -> Open_status_url url
  | Some _ -> Reconnect account.member_id
  | None ->
      if account.active then Already_active
      else Activate account.credential_id

(* dialogs/integration rename action: hidden when the selected
   account has an identity at all (identity.is_some()), even an
   empty one. The hidden_when (shared) reads every credential
   carrying the selected id -- all_credentials().any(id &&
   identity.is_some()) -- so a duplicate row later in member
   order carrying the identity hides rename (and disables its
   command) even when the first row with that id has none. The
   rename label and the delete toast still read the first row. *)
let shared_identity members credential_id =
  List.find_map
    (fun account ->
      if account.credential_id = credential_id then account.identity
      else None)
    (accounts members)

let rename_hidden ~selected ~identity =
  selected = "add" || identity <> None

let delete_hidden ~selected = selected = "add"

(* Rename trims (Rust str::trim in dialogs/integration) and
   ignores an empty label. *)
let rename_label value =
  let label = Fuzzy.trim_rust value in
  if label = "" then None else Some label

(* Deleting the last account closes the dialog with a toast;
   otherwise the list stays. *)
let disconnected_toast ~integration_name ~identity =
  (* dialogs/integration remove(): Some(identity), even empty *)
  match identity with
  | Some identity -> Printf.sprintf "Signed out of %s everywhere" identity
  | None -> Printf.sprintf "Disconnected %s" integration_name

(* --- select / open method --- *)

(* selectMethod: a single choice opens directly. Method titles in
   the TUI are the method label, key methods defaulting to
   "API key" (the CLI prompt wording differs, see Auth_login). *)
let method_title = function
  | Auth_login.Key_method { label; _ } -> Option.value label ~default:"API key"
  | Auth_login.OAuth_method { label; _ }
  | Auth_login.Command_method { label; _ }
  | Auth_login.External_method { label; _ } ->
      label
  | Auth_login.Env_method _ -> "env"

let method_value = function
  | Auth_login.Key_method _ -> "key"
  | Auth_login.OAuth_method { id; _ }
  | Auth_login.Command_method { id; _ }
  | Auth_login.External_method { id; _ } ->
      id
  | Auth_login.Env_method _ -> "env"

let select_method_title integration_name =
  Printf.sprintf "Connect %s" integration_name

(* dialogs/integration select_method: the picker rows carry the
   choice itself (cli-rs value is the row index, TS onSelect is a
   closure over the choice), so two methods sharing a value --
   a key method and an OAuth method whose id is "key", two key
   methods with different labels/forms, a command and an OAuth
   method with one id -- still open the row picked. The replica
   addresses rows by string, so a repeated value carries its
   occurrence ("<value>\n<n>", n >= 1); the first occurrence
   keeps the plain spelling. The same encoding rides the
   executor action id, where the lookup otherwise re-finds the
   first method with that value across the members. *)
let occurrence_suffix occurrence =
  if occurrence = 0 then "" else "\n" ^ string_of_int occurrence

let nth_matching predicate occurrence choices =
  let rec go occurrence = function
    | [] -> None
    | choice :: rest ->
        if predicate choice then
          if occurrence = 0 then Some choice else go (occurrence - 1) rest
        else go occurrence rest
  in
  go occurrence choices

(* Split an occurrence suffix off [value]; a value that is itself
   a plain spelling in [plain] wins over the suffixed reading. *)
let split_occurrence plain value =
  if List.mem value plain then (value, 0)
  else
    match String.rindex_opt value '\n' with
    | Some at ->
        let suffix =
          String.sub value (at + 1) (String.length value - at - 1)
        in
        if
          suffix <> ""
          && String.for_all (fun c -> c >= '0' && c <= '9') suffix
        then
          match int_of_string_opt suffix with
          | Some occurrence when occurrence > 0 ->
              (String.sub value 0 at, occurrence)
          | _ -> (value, 0)
        else (value, 0)
    | None -> (value, 0)

(* Assign each choice its row value in list order: the plain
   spelling, occurrence-suffixed for repeats. A suffixed
   candidate that is itself another choice's plain spelling --
   a method id spelled "key\n1" beside a repeated "key" -- or
   an earlier row's assigned value bumps to the next occurrence,
   so assigned values are distinct however the ids are spelled
   (the original carries the row itself, so no spelling can
   collide there). Decoding matches the assigned values first
   and only falls back to the plain/occurrence reading for a
   value no current choice was assigned. *)
let assigned_values plain_of choices =
  let plains = List.map plain_of choices in
  let rec go used counts = function
    | [] -> []
    | choice :: rest ->
        let plain = plain_of choice in
        let occurrence =
          Option.value (List.assoc_opt plain counts) ~default:0
        in
        let rec candidate occurrence =
          let value = plain ^ occurrence_suffix occurrence in
          if
            List.mem value used
            || (value <> plain && List.mem value plains)
          then candidate (occurrence + 1)
          else value
        in
        let value = candidate occurrence in
        value
        :: go (value :: used)
             ((plain, occurrence + 1)
             :: List.remove_assoc plain counts)
             rest
  in
  go [] [] choices

let assigned_value plain_of choices choice =
  let rec go values = function
    | [] -> plain_of choice
    | item :: _ when item = choice -> List.hd values
    | _ :: rest -> go (List.tl values) rest
  in
  go (assigned_values plain_of choices) choices

let choice_of_assigned plain_of choices value =
  let rec go values = function
    | [] -> None
    | choice :: _ when List.hd values = value -> Some choice
    | _ :: rest -> go (List.tl values) rest
  in
  go (assigned_values plain_of choices) choices

let method_dialog_plain choice =
  choice.integration.id ^ "\n" ^ method_value choice.method_

let method_dialog_value choices choice =
  assigned_value method_dialog_plain choices choice

let choice_of_method_dialog_value choices value =
  match choice_of_assigned method_dialog_plain choices value with
  | Some _ as choice -> choice
  | None ->
      let base, occurrence =
        split_occurrence (List.map method_dialog_plain choices) value
      in
      nth_matching
        (fun choice -> method_dialog_plain choice = base)
        occurrence choices

(* The executor action id for [choice] among [choices] (the
   members of the choice's integration, as the executor
   re-derives them): the method value, occurrence-suffixed when
   an earlier choice shares it. *)
let method_action_id choices choice =
  assigned_value
    (fun choice -> method_value choice.method_)
    choices choice

(* Resolve an action id back to the wire method id and the exact
   choice it named, when that choice is still listed. *)
let choice_of_method_action_id choices action_id =
  let plain_of choice = method_value choice.method_ in
  match choice_of_assigned plain_of choices action_id with
  | Some choice -> (plain_of choice, Some choice)
  | None ->
      let base, occurrence =
        split_occurrence (List.map plain_of choices) action_id
      in
      ( base,
        nth_matching
          (fun choice -> plain_of choice = base)
          occurrence choices )

(* manageConnections DialogSelect: optional "Add account" first
   (no category), accounts sorted under "Connected accounts",
   active marker, sign-in footer, delete-confirm row in the
   destructive colors; rename/delete footer actions hide per the
   selected row. focusCurrent=false, preserveSelection. *)
let accounts_dialog ?theme ?color_enabled ~new_designs ?deleting
    ?selected ?selected_index ?(filter = "") ?(scroll_offset = 0)
    ?(rename_shortcut = rename_key) ?(delete_shortcut = delete_key) members choices =
  let integration = List.hd members in
  let adding = adding_account members choices in
  (* dialogs/integration build_manage: the focus is "add" while
     adding shows, else no focus target, so the select starts on
     its first row -- the first account in sorted row order *)
  let selected =
    Option.value selected
      ~default:
        (if adding then "add"
         else
           match sorted_accounts members with
           | account :: _ -> account.credential_id
           | [] -> "add")
  in
  let options =
    (if adding then
       [
         Tui_dialog.make_item ~value:"add" ~title:add_account_title ();
       ]
     else [])
    @ List.map
        (fun account ->
          let confirming = deleting = Some account.credential_id in
          let title =
            if confirming then
              confirm_delete_title ~delete_shortcut account
            else account.label
          in
          let row_bg, row_fg =
            if confirming then
              match theme with
              | Some theme ->
                  ( Some theme.Tui_theme.background_action_destructive.focused,
                    Some theme.Tui_theme.text_action_destructive.focused )
              | None -> (None, None)
            else (None, None)
          in
          Tui_dialog.make_item ~category:connected_accounts_category
            ~current:account.active
            ?footer:
              (if account.status <> None then Some sign_in_required
               else None)
            ~footer_warning:(account.status <> None)
            ?row_bg ?row_fg ~value:account.credential_id ~title ())
        (sorted_accounts members)
  in
  (* focusCurrent=false: selected is the focus, not the current
     marker (that is the active account's ~current item flag).
     preserveSelection: the DialogSelect keeps its filter and
     scroll across option changes, reselects by value, and when
     the row is gone (deleted) reconciles to the clamped index
     (dialog-select.tsx + select-controller reconcileSelection). *)
  let dialog =
    Tui_dialog.create ?theme ?color_enabled ~new_designs
      ~kind:Tui_dialog.Commands ~title:integration.name
      ~title_placeholder:"Search" ~focus_current:false
      ~preserve_selection:true
      ~connect_active_accounts:(active_accounts members)
      options
  in
  let dialog = { dialog with Tui_dialog.filter } in
  let visible = Tui_dialog.visible_options dialog in
  let rec find index = function
    | [] -> None
    | (item : Tui_dialog.item) :: rest ->
        if item.value = selected then Some index
        else find (index + 1) rest
  in
  let index =
    match find 0 visible with
    | Some index -> index
    | None ->
        let count = List.length visible in
        if count = 0 then 0
        else
          max 0
            (min (count - 1) (Option.value selected_index ~default:0))
  in
  let actual =
    match List.nth_opt visible index with
    | Some item -> item.Tui_dialog.value
    | None -> selected
  in
  (* dialogs/integration build_manage: the rename action's
     hidden_when reads the highlighted row (the sorted first
     account on open, "add" while adding), and both actions hide
     while "add" is the built selection; a move across that line
     reopens the dialog, so the footer always follows the
     highlighted row, never the first credential in member
     order. *)
  let footer_selected = actual in
  let identity = shared_identity members footer_selected in
  (* DialogSelect visibleActions drops actions with no shortcut
     label (keybind set to "none") *)
  let footer_actions =
    (if
       rename_hidden ~selected:footer_selected ~identity
       || rename_shortcut = ""
     then []
     else [ (rename_action_title, rename_shortcut) ])
    @
    if delete_hidden ~selected:footer_selected || delete_shortcut = ""
    then []
    else [ (delete_action_title ~new_designs, delete_shortcut) ]
  in
  {
    dialog with
    Tui_dialog.selected = index;
    footer_actions;
    scroll_offset;
    navigated = true;
  }

(* selectMethod DialogSelect: filter only in the legacy design. *)
let method_dialog ?theme ?color_enabled ~new_designs integration choices =
  let title = select_method_title integration.name in
  let options =
    List.map2
      (fun choice value ->
        Tui_dialog.make_item ~value
          ~title:(method_title choice.method_) ())
      choices
      (assigned_values method_dialog_plain choices)
  in
  Tui_dialog.create ?theme ?color_enabled ~new_designs
    ~kind:Tui_dialog.Commands ~title ~title_placeholder:"Search"
    ~render_filter:(not new_designs) options

type open_action =
  | Open_key of choice
  | Open_oauth of choice
  | Open_command of choice
  | Open_external of choice

let open_action choice =
  match choice.method_ with
  | Auth_login.Key_method _ -> Open_key choice
  | Auth_login.OAuth_method _ -> Open_oauth choice
  | Auth_login.Command_method _ -> Open_command choice
  | Auth_login.External_method _ -> Open_external choice
  | Auth_login.Env_method _ -> Open_key choice

(* --- key method --- *)

let key_placeholder = "API key"

let key_title integration = function
  | Auth_login.Key_method { label = Some label; _ } -> label
  | _ -> select_method_title integration.name

(* Empty key confirms do nothing. *)
let key_submit key = if key = "" then None else Some key

(* --- oauth / command / external attempts --- *)

let starting_authorization = "Starting authorization\xe2\x80\xa6"
let waiting_authorization = "Waiting for authorization\xe2\x80\xa6"
let authorization_expired = "Authorization expired"
let authentication_expired = "Authentication expired"
let starting_command = "Starting command\xe2\x80\xa6"
let waiting_command = "Waiting for command to finish\xe2\x80\xa6"

(* dialogs/integration Command::poll: the pending message shows
   trimmed (Rust str::trim -- U+0085 goes, U+FEFF stays), a
   missing message as the empty output; the TS dialog kept the
   raw text, cli-rs is the reference here as elsewhere. *)
let command_output_text output =
  Fuzzy.trim_rust (Option.value output ~default:"")
let connecting_external = "Connecting\xe2\x80\xa6"
let copied_to_clipboard = "Copied to clipboard"
(* dialogs/go_upsell.rs copy(): copy_oauth's failure toast for the
   Go connect view, where dialogs/integration's own copy says
   "Failed to copy to clipboard" (dialog-go-upsell.tsx copy()
   toasts the clipboard error; cli-rs wording is the reference) *)
let go_copy_failed = "Could not copy to the clipboard"

(* dialogs/go_upsell.rs GLOBAL_REGION_MODELS / finish():
   Go models Console serves only to workspaces that allow
   Global regions, which a new workspace has off, are skipped
   when the first allowed Go model is picked after sign-in
   (util/go-models.ts firstAllowedGoModel). *)
let go_global_region_models =
  [ "deepseek-v4-pro"; "deepseek-v4-flash"; "deepseek-flash" ]

let first_allowed_go_model models =
  List.find_opt
    (fun (provider_id, model_id, deprecated) ->
      provider_id = "opencode-go" && not deprecated
      && not (List.mem model_id go_global_region_models))
    models
  |> Option.map (fun (provider_id, model_id, _) -> (provider_id, model_id))

(* dialogs/go_upsell.rs valid(): the first credential
   connection of the opencode integration has no error status *)
let go_connect_valid item =
  match credential_connections item with
  | Auth_models.Credential_connection { status; _ } :: _ -> status = None
  | _ -> false

(* dialogs/go_upsell.rs start_oauth answer: the device
   method's form defaults, external fields excluded; no
   answer at all when nothing defaults. The filter reads the
   fields as JSON (`field["type"] != "external" &&
   !field["default"].is_null()`), so a null default is
   excluded like a missing one, while false, 0, "" and []
   defaults answer. The defaults collect into a serde_json
   Map, so a repeated key keeps its first position with its
   last value -- a later external, defaultless or
   null-default field of the same key contributes nothing
   and does not erase the earlier default. *)
let go_form_answer fields =
  let defaults =
    List.filter_map
      (fun (field : Auth_login.form_field) ->
        if field.field_type = "external" then None
        else
          match field.default with
          | Some Json.Null | None -> None
          | Some value -> Some (field.key, value))
      fields
  in
  let keys =
    List.fold_left
      (fun keys (key, _) ->
        if List.mem key keys then keys else keys @ [ key ])
      [] defaults
  in
  let answer =
    List.map
      (fun key ->
        ( key,
          List.fold_left
            (fun value (other, candidate) ->
              if other = key then candidate else value)
            Json.Null defaults ))
      keys
  in
  if answer = [] then None else Some answer
let could_not_open_browser =
  "Could not open the browser. Copy the URL and continue manually."

let poll_interval_ms = 500

type attempt = {
  attempt_id : string;
  url : string;
  instructions : string;
  notice : string option;
  mode : [ `Auto | `Code ];
  paste : bool;
  expires_ms : int;
}

type attempt_status =
  | Pending of string option (* command output message *)
  | Complete
  | Failed of string
  | Expired

(* Poll outcome: pending reschedules after 500ms; complete connects;
   failed/expired toast and close. A not-found status error retries
   while the attempt has not expired (registration may be reloading),
   otherwise it toasts and closes; closing still cancels. *)
type poll_action =
  | Poll_again
  | Poll_connected
  | Poll_toast_close of string

let poll_step ~oauth = function
  | Pending _ -> Poll_again
  | Complete -> Poll_connected
  | Failed message -> Poll_toast_close message
  | Expired ->
      Poll_toast_close
        (if oauth then authorization_expired else authentication_expired)

let poll_error ~now_ms ~expires_ms ~not_found ~message =
  if not_found && now_ms < expires_ms then Poll_again
  else Poll_toast_close message

(* Device-flow codes such as "R283-GOUEO"; when present they are
   copied instead of the URL. OAUTH_CODE = /[A-Z0-9]{4}-[A-Z0-9]{4,5}/ *)
let oauth_code instructions =
  let len = String.length instructions in
  let is_code_char c =
    (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
  in
  let rec scan i =
    if i + 9 > len then None
    else if
      is_code_char instructions.[i]
      && is_code_char instructions.[i + 1]
      && is_code_char instructions.[i + 2]
      && is_code_char instructions.[i + 3]
      && instructions.[i + 4] = '-'
      && is_code_char instructions.[i + 5]
      && is_code_char instructions.[i + 6]
      && is_code_char instructions.[i + 7]
      && is_code_char instructions.[i + 8]
    then
      let tail =
        if i + 9 < len && is_code_char instructions.[i + 9] then 10 else 9
      in
      Some (String.sub instructions i tail)
    else scan (i + 1)
  in
  scan 0

let copy_value attempt =
  Option.value (oauth_code attempt.instructions) ~default:attempt.url

let copy_action_title attempt =
  if oauth_code attempt.instructions <> None then "copy code"
  else "copy link"

(* OAuthAuto keys when there is no paste prompt: open is return in
   the new designs, "o" in the legacy footer; copy is "c". *)
let open_key ~new_designs = if new_designs then "return" else "o"
let copy_shortcut = "c"

let code_placeholder = "Authorization code"
let paste_placeholder = "Redirect URL"

let paste_waiting_text =
  "Waiting for authorization\xe2\x80\xa6 Press enter to open the link. If \
   the browser can't reach this machine, paste the URL it was redirected \
   to."

(* Paste prompt: empty confirm opens the link instead. *)
let paste_submit value =
  (* dialogs/integration paste(): value.trim() is Rust trim *)
  if Fuzzy.trim_rust value = "" then `Open else `Complete value

let code_submit code = if code = "" then None else Some code

(* dialogs/integration link_rows/link_text: at most two rows,
   broken where a URL would wrap, the second truncated. Width is
   dialog medium minus insets, saturating; every count is in
   characters (code points), not display width or UTF-16 units,
   and the second row is select::truncate (width-1 chars plus
   the ellipsis). *)
let link_rows ~terminal_width url =
  let width =
    max 0
      (min (Tui_dialog.dialog_width Tui_dialog.Medium)
         (max 0 (terminal_width - 2))
      - (Tui_dialog.dialog_inset * 2))
  in
  let chars = Array.of_list (Fuzzy.codepoints url) in
  let count = Array.length chars in
  let text_of first last =
    let buf = Buffer.create 64 in
    for i = first to last - 1 do
      Fuzzy.encode_cp buf chars.(i)
    done;
    Buffer.contents buf
  in
  if count <= width then [ url ]
  else
    let head = min width count in
    let last_index cp =
      let rec find i =
        if i < 0 then -1 else if chars.(i) = cp then i else find (i - 1)
      in
      find (head - 1)
    in
    let cut =
      max (last_index (Char.code '/'))
        (max (last_index (Char.code '?')) (last_index (Char.code '&')))
    in
    let at = if cut > 0 && cut + 1 < width then cut + 1 else width in
    let rest_count = count - at in
    let second =
      if rest_count <= width then text_of at count
      else text_of at (at + max 0 (width - 1)) ^ "\u{2026}"
    in
    [ text_of 0 at; second ]

(* --- form answers (dialog-integration formAnswer) --- *)

(* Fields are answered in order; inactive fields (when) are skipped,
   hidden fields take their default, cancel aborts the whole
   method. dialogs/integration/form.rs Run::next also skips
   unknown field types outright, and a hidden external field
   contributes no answer (initial_values has no external value),
   so both leave the plan entirely. *)
(* dialogs/integration/form.rs when_string / text initial: a
   whole number prints with format!("{number:.0}"), any other
   with Rust f64 Display -- shortest digits, never an exponent,
   inf/NaN spelled so. The JS shortest text carries the same
   digits; expand its exponent form. *)
let form_number_text value =
  if Float.is_nan value then "NaN"
  else if value = Float.infinity then "inf"
  else if value = Float.neg_infinity then "-inf"
  else if Float.is_integer value then Printf.sprintf "%.0f" value
  else
    let text = Json.js_number_text value in
    match String.index_opt text 'e' with
    | None -> text
    | Some at ->
        let mantissa = String.sub text 0 at in
        let exponent =
          int_of_string
            (String.sub text (at + 1) (String.length text - at - 1))
        in
        let sign, mantissa =
          if String.starts_with ~prefix:"-" mantissa then
            ("-", String.sub mantissa 1 (String.length mantissa - 1))
          else ("", mantissa)
        in
        let digits, point =
          match String.index_opt mantissa '.' with
          | Some dot ->
              ( String.sub mantissa 0 dot
                ^ String.sub mantissa (dot + 1)
                    (String.length mantissa - dot - 1),
                dot + exponent )
          | None -> (mantissa, String.length mantissa + exponent)
        in
        let len = String.length digits in
        if point <= 0 then
          sign ^ "0." ^ String.make (-point) '0' ^ digits
        else if point >= len then
          sign ^ digits ^ String.make (point - len) '0'
        else
          sign ^ String.sub digits 0 point ^ "."
          ^ String.sub digits point (len - point)

(* dialogs/integration/form.rs active(): every `when` holds on
   the answers so far, external fields included -- the CLI form
   (Auth_login.field_active) exempts external fields, the TUI
   form does not. *)
let form_field_active (field : Auth_login.form_field) answer =
  List.for_all
    (fun (key, op, expected) ->
      match List.assoc_opt key answer with
      | None -> false
      | Some value ->
          let matches =
            match value with
            | Json.Array items ->
                (* form.rs active: the array holds strings, and
                   the wanted value reads as when_string -- a
                   number 1.0 or 1e2 wants "1" / "100" *)
                let want =
                  match expected with
                  | Json.String want -> want
                  | Json.Number want -> (
                      match float_of_string_opt want with
                      | Some number -> form_number_text number
                      | None -> want)
                  | Json.Bool want -> string_of_bool want
                  | _ -> ""
                in
                List.exists
                  (function Json.String text -> text = want | _ -> false)
                  items
            | Json.Number actual -> (
                (* form.rs equal_when: numbers compare as f64, so
                   an answer spelled 1.0 or 1e2 meets a `when`
                   value of 1; other type pairs never match *)
                match expected with
                | Json.Number want -> (
                    match
                      ( float_of_string_opt actual,
                        float_of_string_opt want )
                    with
                    | Some a, Some b -> a = b
                    | _ -> actual = want)
                | _ -> false)
            | Json.String _ | Json.Bool _ -> Json.equal value expected
            | _ -> false (* form.rs: other shapes never match *)
          in
          if op = "eq" then matches else not matches)
    field.when_

let form_plan fields answer =
  List.filter_map
    (fun (field : Auth_login.form_field) ->
      if
        not
          (List.mem field.field_type
             [ "string"; "number"; "integer"; "boolean"; "multiselect";
               "external" ])
      then None
      else if not (form_field_active field answer) then None
      else if field.hidden then
        if field.field_type = "external" then None
        else Some (`Default field)
      else Some (`Ask field))
    fields

let boolean_options ~default =
  if default = Some (Json.Bool false) then [ ("No", false); ("Yes", true) ]
  else [ ("Yes", true); ("No", false) ]

(* util/form.ts formValidateValue, wording verbatim. The CLI form
   (Auth_login.validate_value) has its own messages; the TUI form
   fields validate with these. Pattern uses the JS RegExp syntax;
   the replica matches the common subset (literals, classes,
   anchors, quantifiers, alternation) through a small backtracker
   and reports an unparseable pattern the same way. *)
let form_pattern_match = Auth_login.form_pattern_match

let form_valid_url = Auth_login.form_valid_url

let form_valid_date_time = Auth_login.form_valid_date_time
let form_validate_value (field : Auth_login.form_field) value =
  match value with
  | None -> if field.required then Some "Answer required" else None
  | Some value ->
      if
        field.required
        && (value = Json.String ""
           || value = Json.Array [])
      then
        Some
          (if field.field_type = "multiselect" then
             "Select at least one option"
           else "Answer required")
      else
        (match field.field_type with
         | "string" -> (
             match value with
             | Json.String text ->
                 if
                   match field.min_length with
                   | Some min -> Auth_login.utf16_length text < min
                   | None -> false
                 then
                   Some
                     (Printf.sprintf "Must be at least %d characters"
                        (Option.get field.min_length))
                 else if
                   match field.max_length with
                   | Some max -> Auth_login.utf16_length text > max
                   | None -> false
                 then
                   Some
                     (Printf.sprintf "Must be at most %d characters"
                        (Option.get field.max_length))
                 else if
                   match field.pattern with
                   | Some pattern -> (
                       match form_pattern_match pattern text with
                       | Some true -> false
                       | Some false -> true
                       | None -> true)
                   | None -> false
                 then
                   let pattern = Option.get field.pattern in
                   Some
                     (match form_pattern_match pattern text with
                      | None -> "Invalid pattern: " ^ pattern
                      | _ -> "Must match pattern: " ^ pattern)
                 else if
                   field.format = Some "email"
                   && not (Auth_login.valid_email text)
                 then Some "Expected an email address"
                 else if
                   field.format = Some "uri"
                   && Auth_login.form_url_error text <> None
                 then Auth_login.form_url_error text
                 else if
                   field.format = Some "date"
                   && not (Auth_login.valid_date text)
                 then Some "Expected a date (YYYY-MM-DD)"
                 else if
                   field.format = Some "date-time"
                   && not (form_valid_date_time text)
                 then Some "Expected a date and time"
                 else if
                   field.has_options && not field.custom
                   && not
                        (List.exists
                           (fun (option, _) -> option = text)
                           field.options)
                 then Some "Select an available option"
                 else None
             | _ -> Some "Expected text")
         | "number" | "integer" -> (
             match Json.as_float value with
             | None -> Some "Expected a number"
             | Some number ->
                 if not (Float.is_finite number) then
                   Some "Expected a number"
                 else if
                   field.field_type = "integer"
                   && not (Float.is_integer number)
                 then Some "Expected an integer"
                 else if
                   match field.minimum with
                   | Some minimum -> number < minimum
                   | None -> false
                 then
                   Some
                     ("Must be at least " ^ Json.js_number_text (Option.get field.minimum))
                 else if
                   match field.maximum with
                   | Some maximum -> number > maximum
                   | None -> false
                 then
                   Some
                     ("Must be at most " ^ Json.js_number_text (Option.get field.maximum))
                 else None)
         | "boolean" -> (
             match value with
             | Json.Bool _ -> None
             | _ -> Some "Expected yes or no")
         | "multiselect" -> (
             match value with
             | Json.Array items ->
                 if
                   match field.min_items with
                   | Some min -> List.length items < min
                   | None -> false
                 then
                   Some
                     (Printf.sprintf "Select at least %d"
                        (Option.get field.min_items))
                 else if
                   match field.max_items with
                   | Some max -> List.length items > max
                   | None -> false
                 then
                   Some
                     (Printf.sprintf "Select at most %d"
                        (Option.get field.max_items))
                 else if
                   (not field.custom)
                   && List.exists
                        (fun item ->
                          not
                            (List.exists
                               (fun (option, _) ->
                                 Json.String option = item)
                               field.options))
                        items
                 then Some "Select only available options"
                 else None
             | _ -> Some "Expected selections")
         | _ -> None)

(* util/form.ts formInitialValues/formSelected: a field starts from
   its default — text prefilled, choice row selected (custom row
   when the default is not an option), multiselect pre-checked. *)
let form_text_initial (field : Auth_login.form_field) =
  match field.default with
  | Some (Json.String text) -> text
  | Some (Json.Number text) -> (
      (* form.rs text(): the initial number reads as
         form_number_text, not the raw JSON spelling *)
      match float_of_string_opt text with
      | Some number -> form_number_text number
      | None -> text)
  | Some (Json.Bool value) -> string_of_bool value
  | _ -> ""

let form_custom_initial (field : Auth_login.form_field) =
  match field.default with
  | Some (Json.String text)
    when field.field_type = "string" && field.has_options
         && field.custom
         && not (List.exists (fun (option, _) -> option = text) field.options) ->
      text
  | _ -> ""

let form_selected_initial (field : Auth_login.form_field) =
  if field.field_type = "boolean" then
    match field.default with
    | Some (Json.Bool value) ->
        let options = boolean_options ~default:field.default in
        let rec find index = function
          | [] -> 0
          | (_, option) :: _ when option = value -> index
          | _ :: rest -> find (index + 1) rest
        in
        find 0 options
    | _ -> 0
  else if field.field_type = "string" && field.has_options then
    match field.default with
    | Some (Json.String text) -> (
        let rec find index = function
          | [] -> None
          | (option, _) :: _ when option = text -> Some index
          | _ :: rest -> find (index + 1) rest
        in
        match find 0 field.options with
        | Some index -> index
        | None -> if field.custom then List.length field.options else 0)
    | _ -> 0
  else 0

let form_multi_initial (field : Auth_login.form_field) =
  match field.default with
  | Some (Json.Array items) ->
      List.filter_map
        (function Json.String text -> Some text | _ -> None)
        items
  | _ -> []

(* dialogs/integration/form.rs text()/submit_text(): the input is
   trimmed with Rust whitespace; an empty optional answer is
   skipped; a number/integer parses as f64 (empty required is 0,
   an unparseable or non-finite value fails validation as
   "Expected a number") and is stored as a number, so its JSON
   spelling is canonical ("+1"/".5"/"01" never reach the wire).
   Rust f64 grammar: sign?, then inf/infinity/nan (any case) or
   digits with an optional fraction/exponent (".5", "5.", "5.e3");
   hex and underscores do not parse. *)
let parse_form_f64 text =
  let n = String.length text in
  let lower = String.lowercase_ascii text in
  let body =
    if n > 0 && (text.[0] = '+' || text.[0] = '-') then
      String.sub lower 1 (n - 1)
    else lower
  in
  if body = "inf" || body = "infinity" || body = "nan" then
    Some (float_of_string text)
  else
    let i = ref 0 in
    if !i < n && (text.[!i] = '+' || text.[!i] = '-') then incr i;
    let digits = ref 0 in
    while !i < n && text.[!i] >= '0' && text.[!i] <= '9' do
      incr i; incr digits
    done;
    let fraction = ref 0 in
    if !i < n && text.[!i] = '.' then begin
      incr i;
      while !i < n && text.[!i] >= '0' && text.[!i] <= '9' do
        incr i; incr fraction
      done
    end;
    let exponent_ok =
      if !i < n && (text.[!i] = 'e' || text.[!i] = 'E') then begin
        incr i;
        if !i < n && (text.[!i] = '+' || text.[!i] = '-') then incr i;
        let start = !i in
        while !i < n && text.[!i] >= '0' && text.[!i] <= '9' do incr i done;
        !i > start
      end
      else true
    in
    if (!digits > 0 || !fraction > 0) && exponent_ok && !i = n then
      float_of_string_opt text
    else None

let form_text_value (field : Auth_login.form_field) input =
  let text = Fuzzy.trim_rust input in
  if text = "" && not field.required then None
  else
    match field.field_type with
    | "number" | "integer" ->
        let value =
          if text = "" then Some 0. else parse_form_f64 text
        in
        (match value with
         | Some number when Float.is_finite number ->
             Some (Json.Number (Json.js_number_text number))
         | Some number ->
             (* inf/nan: validation rejects non-finite numbers *)
             Some (Json.Number (if Float.is_nan number then "nan"
                                else if number > 0. then "inf" else "-inf"))
         | None -> Some (Json.String text))
    | _ -> Some (Json.String text)

let skip_title = "Skip"
let type_your_own_title = "Type your own answer"
let continue_title = "Continue"
let open_link_title ~opened = if opened then "Open link again" else "Open link"
let i_finished_title = "I finished"
let opening_link = "Opening link\xe2\x80\xa6"

(* External field: "I finished" stays disabled until the link was
   opened successfully at least once. *)
let external_finished_enabled ~opened = opened

(* --- connected --- *)

(* dialogs/integration connected(): the toast reads the
   integration as it stood when its method was picked
   (open_method's captured IntegrationInfo) -- its name, and the
   credential ids it already had, against which the first new
   credential is "who signed in". A credential another client
   adds while the form/key prompt is open, or a catalog rename
   in between, does not move that baseline; only the updated
   list after the connect is read fresh. *)
type snapshot = {
  snapshot_id : string;
  snapshot_name : string;
  snapshot_before_ids : string list;
}

let snapshot_of item =
  {
    snapshot_id = item.id;
    snapshot_name = item.name;
    snapshot_before_ids =
      List.filter_map
        (function
          | Auth_models.Credential_connection { id; _ } -> Some id
          | Auth_models.Env_connection _ -> None)
        (credential_connections item);
  }

(* connected(): invalidate + sync integration/model/provider, then
   toast who signed in; a connection nothing named is labeled after
   the integration, which the message already says. With onConnected
   the model picker follows (openAfterSignIn), else dialog closes. *)
let connected_toast ~integration_name ~before_ids ~updated =
  let added =
    match updated with
    | None -> None
    | Some item ->
        List.find_opt
          (function
            | Auth_models.Credential_connection { id; _ } ->
                not (List.mem id before_ids)
            | Auth_models.Env_connection _ -> false)
          (credential_connections item)
  in
  let who =
    match added with
    | Some (Auth_models.Credential_connection { label; _ })
      when not
             (String.length label >= String.length integration_name
             && String.sub label 0 (String.length integration_name)
                = integration_name) ->
        " as " ^ label
    | _ -> ""
  in
  Printf.sprintf "Connected %s%s" integration_name who

let connected_sync = [ "integration"; "model"; "provider" ]

(* util/connected-provider.ts: any integration connection, or a
   non-deprecated model from a known provider other than opencode.
   Drives provider.connect suggested = !connected. *)
let has_connected_provider ~integrations ~provider_ids ~models =
  List.exists (fun item -> item.connections <> []) integrations
  || List.exists
       (fun (provider_id, status) ->
         provider_id <> "opencode" && status <> "deprecated"
         && List.mem provider_id provider_ids)
       models

let connect_suggested ~integrations ~provider_ids ~models =
  not (has_connected_provider ~integrations ~provider_ids ~models)

(* --- OpenCode Console (plugin/provider/opencode.ts) --- *)

let console_default_server = "https://opencode.ai/console"
let console_client_id = "opencode-cli"
let console_method_id = "device"
let console_method_label = "OpenCode account"
let console_key_label = "API key (service account)"
let console_integration_id = "opencode"
let console_integration_name = "OpenCode"
let console_env = [ "OPENCODE_API_KEY" ]
let console_config_path = "/api/v2/config"
let console_poll_interval_ms = 5 * 60 * 1000
let console_poll_jitter_ms = 60 * 1000
let console_revoke_timeout_ms = 5000

let console_signed_out_message = "Reconnect OpenCode Console to continue"

let console_sso_message organization =
  Printf.sprintf "Sign in with SSO again to use %s"
    (Option.value organization
       ~default:"your OpenCode Console organization")

(* WHATWG domain-to-ASCII, the host half of the `new URL()`
   behind normalizeServer: the host is percent-decoded, UTF-8
   decoded, mapped (UTS #46 nontransitional -- case folds,
   fullwidth forms and the ideographic/fullwidth dots take
   their ASCII spellings, soft hyphens and variation selectors
   drop, deviation characters like sharp s and final sigma
   stand), and each non-ASCII label is punycode-encoded
   (RFC 3492) behind the xn-- prefix. ASCII labels stand as
   mapped, empty labels and a trailing dot stand, and an xn--
   label must be a real A-label: its punycode decodes to a
   non-ASCII label that maps to itself and re-encodes to the
   same spelling. A forbidden domain code point, a disallowed
   code point (the replacement character an invalid UTF-8 byte
   sequence decodes to, C1 controls, bidi controls,
   noncharacters), or an empty result fails. Subset: the full
   UTS #46 mapping/disallowed tables and NFC composition are
   not reproduced, so a combining sequence encodes as written
   instead of composing first and enclosed/halfwidth forms
   keep their code points. *)
let punycode_adapt delta numpoints first =
  let delta = if first then delta / 700 else delta / 2 in
  let delta = delta + (delta / numpoints) in
  let rec loop k delta =
    if delta > 455 then loop (k + 36) (delta / 35)
    else k + ((36 * delta) / (delta + 38))
  in
  loop 0 delta

let punycode_encode cps =
  let output = Buffer.create 32 in
  let digit d =
    if d < 26 then Char.chr (Char.code 'a' + d)
    else Char.chr (Char.code '0' + d - 26)
  in
  let basic = List.filter (fun cp -> cp < 0x80) cps in
  List.iter (fun cp -> Buffer.add_char output (Char.chr cp)) basic;
  let basic_count = List.length basic in
  if basic_count > 0 then Buffer.add_char output '-';
  let total = List.length cps in
  let rec loop n delta handled bias =
    if handled >= total then Some (Buffer.contents output)
    else if delta < 0 then None
    else
      let m =
        List.fold_left
          (fun acc cp -> if cp >= n && cp < acc then cp else acc)
          max_int cps
      in
      let delta = delta + ((m - n) * (handled + 1)) in
      let rec scan delta handled bias = function
        | [] -> (delta, handled, bias)
        | cp :: rest ->
            if cp < m then scan (delta + 1) handled bias rest
            else if cp = m then begin
              let rec emit q k =
                let t =
                  if k <= bias then 1
                  else if k >= bias + 26 then 26
                  else k - bias
                in
                if q < t then Buffer.add_char output (digit q)
                else begin
                  Buffer.add_char output
                    (digit (t + ((q - t) mod (36 - t))));
                  emit ((q - t) / (36 - t)) (k + 36)
                end
              in
              emit delta 36;
              let bias =
                punycode_adapt delta (handled + 1)
                  (handled = basic_count)
              in
              scan 0 (handled + 1) bias rest
            end
            else scan delta handled bias rest
      in
      let delta, handled, bias = scan delta handled bias cps in
      loop (m + 1) (delta + 1) handled bias
  in
  loop 0x80 0 basic_count 72

let punycode_decode text =
  let digit_value c =
    if c >= 'a' && c <= 'z' then Char.code c - Char.code 'a'
    else if c >= '0' && c <= '9' then Char.code c - Char.code '0' + 26
    else -1
  in
  let basic, rest =
    match String.rindex_opt text '-' with
    | Some index ->
        ( String.sub text 0 index,
          String.sub text (index + 1) (String.length text - index - 1) )
    | None -> ("", text)
  in
  if not (String.for_all (fun c -> Char.code c < 0x80) basic) then None
  else
    let output =
      ref
        (List.init (String.length basic) (fun i -> Char.code basic.[i]))
    in
    let rec loop index n i bias =
      if index >= String.length rest then Some !output
      else
        let old_i = i in
        let rec read index w k i =
          if index >= String.length rest then None
          else
            let digit = digit_value rest.[index] in
            if digit < 0 then None
            else
              let i = i + (digit * w) in
              if i < 0 || i > 0x3fffffff then None
              else
                let t =
                  if k <= bias then 1
                  else if k >= bias + 26 then 26
                  else k - bias
                in
                if digit < t then Some (index + 1, i)
                else read (index + 1) (w * (36 - t)) (k + 36) i
        in
        match read index 1 36 i with
        | None -> None
        | Some (index, i) ->
            let length = List.length !output + 1 in
            let bias = punycode_adapt (i - old_i) length (old_i = 0) in
            let n = n + (i / length) in
            let i = i mod length in
            if n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff) then None
            else begin
              let rec insert at acc = function
                | [] -> List.rev (n :: acc)
                | cp :: rest ->
                    if at = 0 then List.rev_append acc (n :: cp :: rest)
                    else insert (at - 1) (cp :: acc) rest
              in
              output := insert i [] !output;
              loop index n (i + 1) bias
            end
    in
    loop 0 0x80 0 72

let domain_to_ascii host =
  let hex_value c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let bytes = Buffer.create (String.length host) in
  let rec scan i =
    if i < String.length host then begin
      if
        host.[i] = '%'
        && i + 2 < String.length host
        && hex_value host.[i + 1] >= 0
        && hex_value host.[i + 2] >= 0
      then begin
        Buffer.add_char bytes
          (Char.chr ((hex_value host.[i + 1] * 16) + hex_value host.[i + 2]));
        scan (i + 3)
      end
      else begin
        Buffer.add_char bytes host.[i];
        scan (i + 1)
      end
    end
  in
  scan 0;
  let cps = List.map fst (Tui_util.codepoints (Buffer.contents bytes)) in
  let map_cp cp =
    if cp = 0x3002 || cp = 0xff0e || cp = 0xff61 then [ 0x2e ]
    else if cp >= 0xff01 && cp <= 0xff5e then [ cp - 0xfee0 ]
    else if
      cp = 0xad || cp = 0x1806 || cp = 0xfeff
      || (cp >= 0xfe00 && cp <= 0xfe0f)
      || (cp >= 0xe0100 && cp <= 0xe01ef)
    then []
    else
      match cp with
      | 0xaa -> [ 0x61 ]
      | 0xba -> [ 0x6f ]
      | 0xb5 -> [ 0x3bc ]
      | 0x345 -> [ 0x3b9 ]
      | 0x1fbe -> [ 0x3b9 ]
      | 0x3d0 -> [ 0x3b2 ]
      | 0x3d1 -> [ 0x3b8 ]
      | 0x3d5 -> [ 0x3c6 ]
      | 0x3d6 -> [ 0x3c0 ]
      | 0x3f0 -> [ 0x3ba ]
      | 0x3f1 -> [ 0x3c1 ]
      | 0x3f5 -> [ 0x3b5 ]
      | 0xfb00 -> [ 0x66; 0x66 ]
      | 0xfb01 -> [ 0x66; 0x69 ]
      | 0xfb02 -> [ 0x66; 0x6c ]
      | 0xfb03 -> [ 0x66; 0x66; 0x69 ]
      | 0xfb04 -> [ 0x66; 0x66; 0x6c ]
      | 0xfb05 | 0xfb06 -> [ 0x73; 0x74 ]
      | _ -> [ cp ]
  in
  (* UTS #46 mapping is context-free: capital sigma maps to
     medial sigma even word-finally, unlike JS toLowerCase *)
  let fold_case cps = List.concat_map Fuzzy.lowercase_cp cps in
  let mapped = fold_case (List.concat_map map_cp cps) in
  let forbidden cp =
    cp <= 0x20 || cp = 0x7f
    || List.mem cp
         [ 0x23; 0x25; 0x2f; 0x3a; 0x3c; 0x3e; 0x3f; 0x40; 0x5b; 0x5c;
           0x5d; 0x5e; 0x7c ]
  in
  let disallowed cp =
    cp = 0xfffd
    || (cp >= 0x80 && cp <= 0x9f)
    || (cp >= 0xfdd0 && cp <= 0xfdef)
    || cp land 0xfffe = 0xfffe
    || cp = 0x61c
    || (cp >= 0x202a && cp <= 0x202e)
    || (cp >= 0x2066 && cp <= 0x2069)
  in
  if
    mapped = []
    || List.exists (fun cp -> forbidden cp || disallowed cp) mapped
  then None
  else
    let labels =
      let rec split acc label = function
        | [] -> List.rev (List.rev label :: acc)
        | 0x2e :: rest -> split (List.rev label :: acc) [] rest
        | cp :: rest -> split acc (cp :: label) rest
      in
      split [] [] mapped
    in
    let ascii_text cps =
      String.of_seq (List.to_seq (List.map Char.chr cps))
    in
    let convert label =
      match label with
      | 0x78 :: 0x6e :: 0x2d :: 0x2d :: suffix ->
          if
            suffix = []
            || not
                 (List.for_all
                    (fun cp ->
                      (cp >= 0x61 && cp <= 0x7a)
                      || (cp >= 0x30 && cp <= 0x39)
                      || cp = 0x2d)
                    suffix)
          then None
          else
            let suffix = ascii_text suffix in
            (match punycode_decode suffix with
             | None -> None
             | Some decoded ->
                 if List.for_all (fun cp -> cp < 0x80) decoded then None
                 else if
                   fold_case (List.concat_map map_cp decoded)
                   <> decoded
                   || List.exists
                        (fun cp ->
                          cp = 0x2e || forbidden cp || disallowed cp)
                        decoded
                 then None
                 else
                   match punycode_encode decoded with
                   | Some encoded when encoded = suffix ->
                       Some ("xn--" ^ suffix)
                   | _ -> None)
      | _ ->
          if List.for_all (fun cp -> cp < 0x80) label then
            Some (ascii_text label)
          else
            match punycode_encode label with
            | Some encoded -> Some ("xn--" ^ encoded)
            | None -> None
    in
    let rec convert_all acc = function
      | [] -> Some (String.concat "." (List.rev acc))
      | label :: rest -> (
          match convert label with
          | None -> None
          | Some text -> convert_all (text :: acc) rest)
    in
    convert_all [] labels

(* normalizeServer: `new URL(input)`, http(s) only, origin +
   pathname without trailing slashes. WHATWG parsing: scheme and
   host lowercase, userinfo/query/fragment dropped, default port
   dropped (a port's leading zeros do not count against it),
   backslashes are slashes, dot segments resolve, and the path
   is percent-encoded. The host goes through domain-to-ASCII
   (above), an ends-in-a-number host
   is an IPv4 address (shorthand, octal and hex pieces
   serialize dotted-decimal, anything else there fails), and a
   bracketed host must be an IPv6 address, serialized with its
   longest zero run compressed. Error wording verbatim. *)
let normalize_server input =
  let fail message =
    Error (Printf.sprintf "Invalid OpenCode server URL: %s" message)
  in
  (* WHATWG: strip leading/trailing C0-or-space, remove tabs and
     newlines anywhere *)
  let input =
    let stripped =
      String.to_seq input
      |> Seq.filter (fun c -> c <> '\t' && c <> '\n' && c <> '\r')
      |> String.of_seq
    in
    let len = String.length stripped in
    let first = ref 0 and last = ref len in
    while !first < len && Char.code stripped.[!first] <= 0x20 do
      incr first
    done;
    while !last > !first && Char.code stripped.[!last - 1] <= 0x20 do
      decr last
    done;
    String.sub stripped !first (!last - !first)
  in
  let is_scheme_char c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '+' || c = '-' || c = '.'
  in
  let scheme_end =
    let len = String.length input in
    if len = 0 || not ((input.[0] >= 'a' && input.[0] <= 'z') || (input.[0] >= 'A' && input.[0] <= 'Z'))
    then None
    else
      let rec scan i =
        if i >= len then None
        else if input.[i] = ':' then Some i
        else if is_scheme_char input.[i] then scan (i + 1)
        else None
      in
      scan 1
  in
  match scheme_end with
  | None -> fail "Invalid URL"
  | Some index ->
      let scheme =
        String.lowercase_ascii (String.sub input 0 index)
      in
      if scheme <> "http" && scheme <> "https" then
        fail "expected HTTP(S)"
      else
        let rest =
          String.sub input (index + 1) (String.length input - index - 1)
        in
        (* special-scheme authority: slashes/backslashes before
           the authority are skipped *)
        let rest =
          let i = ref 0 in
          while
            !i < String.length rest
            && (rest.[!i] = '/' || rest.[!i] = '\\')
          do
            incr i
          done;
          String.sub rest !i (String.length rest - !i)
        in
        let authority_end =
          let rec scan i =
            if i >= String.length rest then i
            else if List.mem rest.[i] [ '/'; '\\'; '?'; '#' ] then i
            else scan (i + 1)
          in
          scan 0
        in
        let authority = String.sub rest 0 authority_end in
        let tail =
          String.sub rest authority_end (String.length rest - authority_end)
        in
        (* userinfo is not part of the origin *)
        let hostport =
          match String.rindex_opt authority '@' with
          | Some at ->
              String.sub authority (at + 1) (String.length authority - at - 1)
          | None -> authority
        in
        let host, port_text =
          if String.length hostport > 0 && hostport.[0] = '[' then
            match String.index_opt hostport ']' with
            | Some close ->
                let host = String.sub hostport 0 (close + 1) in
                let after =
                  String.sub hostport (close + 1)
                    (String.length hostport - close - 1)
                in
                if after = "" then (host, None)
                else if after.[0] = ':' then
                  ( host,
                    Some (String.sub after 1 (String.length after - 1)) )
                else (hostport, Some "invalid")
            | None -> (hostport, Some "invalid")
          else
            match String.rindex_opt hostport ':' with
            | Some colon ->
                ( String.sub hostport 0 colon,
                  Some
                    (String.sub hostport (colon + 1)
                       (String.length hostport - colon - 1)) )
            | None -> (hostport, None)
        in
        let port =
          match port_text with
          | None | Some "" -> Ok None
          | Some text ->
              if String.for_all (fun c -> c >= '0' && c <= '9') text then
                (* WHATWG port state: digits accumulate, so any
                   number of leading zeros is fine and only the
                   value is capped at 65535 *)
                let value =
                  String.fold_left
                    (fun acc c ->
                      min 65536 ((acc * 10) + Char.code c - Char.code '0'))
                    0 text
                in
                if value > 65535 then Error ()
                else if
                  (scheme = "http" && value = 80)
                  || (scheme = "https" && value = 443)
                then Ok None
                else Ok (Some value)
              else Error ()
        in
        (* WHATWG host parser: a bracketed host is IPv6, anything
           else goes through domain-to-ASCII (percent-decoding,
           UTS #46 mapping, punycode labels, forbidden domain
           code points) and is then read as IPv4 when the ASCII
           result ends in a number. *)
        let normalized_host =
          let hex_value c =
            match c with
            | '0' .. '9' -> Char.code c - Char.code '0'
            | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
            | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
            | _ -> -1
          in
          if
            String.length host > 1
            && host.[0] = '['
            && host.[String.length host - 1] = ']'
          then
            let text = String.sub host 1 (String.length host - 2) in
            let hex_group group =
              let length = String.length group in
              if length = 0 || length > 4 then None
              else if String.for_all (fun c -> hex_value c >= 0) group
              then
                Some
                  (String.fold_left
                     (fun acc c -> (acc * 16) + hex_value c)
                     0 group)
              else None
            in
            (* an embedded dotted quad is the last two pieces;
               its parts are decimal, no leading zeros *)
            let expanded =
              match String.rindex_opt text ':' with
              | Some index
                when String.contains
                       (String.sub text (index + 1)
                          (String.length text - index - 1))
                       '.' -> (
                  let part text =
                    let length = String.length text in
                    if
                      length = 0 || length > 3
                      || (length > 1 && text.[0] = '0')
                      || not
                           (String.for_all
                              (fun c -> c >= '0' && c <= '9')
                              text)
                    then None
                    else
                      let value = int_of_string text in
                      if value <= 255 then Some value else None
                  in
                  match
                    String.split_on_char '.'
                      (String.sub text (index + 1)
                         (String.length text - index - 1))
                  with
                  | [ a; b; c; d ] -> (
                      match (part a, part b, part c, part d) with
                      | Some a, Some b, Some c, Some d ->
                          Some
                            (Printf.sprintf "%s:%x:%x"
                               (String.sub text 0 index)
                               ((a lsl 8) lor b) ((c lsl 8) lor d))
                      | _ -> None)
                  | _ -> None)
              | _ -> Some text
            in
            let groups_of text =
              if text = "" then Some []
              else
                let rec loop acc = function
                  | [] -> Some (List.rev acc)
                  | part :: rest -> (
                      match hex_group part with
                      | Some value -> loop (value :: acc) rest
                      | None -> None)
                in
                loop [] (String.split_on_char ':' text)
            in
            let pieces =
              match expanded with
              | None -> None
              | Some text -> (
                  let rec find_double from =
                    if from + 1 >= String.length text then None
                    else if text.[from] = ':' && text.[from + 1] = ':'
                    then Some from
                    else find_double (from + 1)
                  in
                  match find_double 0 with
                  | None -> (
                      match groups_of text with
                      | Some groups when List.length groups = 8 ->
                          Some (Array.of_list groups)
                      | _ -> None)
                  | Some index -> (
                      let left = String.sub text 0 index in
                      let right =
                        String.sub text (index + 2)
                          (String.length text - index - 2)
                      in
                      let rec second_double from =
                        from + 1 < String.length right
                        && ((right.[from] = ':' && right.[from + 1] = ':')
                           || second_double (from + 1))
                      in
                      if second_double 0 then None
                      else
                        match (groups_of left, groups_of right) with
                        | Some left, Some right
                          when List.length left + List.length right <= 7
                          ->
                            let out = Array.make 8 0 in
                            List.iteri (fun i v -> out.(i) <- v) left;
                            let offset = 8 - List.length right in
                            List.iteri
                              (fun i v -> out.(offset + i) <- v)
                              right;
                            Some out
                        | _ -> None))
            in
            match pieces with
            | None -> None
            | Some pieces ->
                (* IPv6 serializer: the first longest zero run,
                   compressed only when longer than one piece *)
                let best_start = ref (-1) and best_len = ref 0 in
                let run_start = ref 0 in
                for i = 0 to 8 do
                  if i < 8 && pieces.(i) = 0 then begin
                    if i = 0 || pieces.(i - 1) <> 0 then run_start := i
                  end
                  else if i > 0 && pieces.(i - 1) = 0 then begin
                    let length = i - !run_start in
                    if length > !best_len then begin
                      best_start := !run_start;
                      best_len := length
                    end
                  end
                done;
                let hex i = Printf.sprintf "%x" pieces.(i) in
                let join first last =
                  List.init (last - first) (fun i -> hex (first + i))
                  |> String.concat ":"
                in
                Some
                  ("["
                  ^ (if !best_len < 2 then join 0 8
                     else
                       join 0 !best_start ^ "::"
                       ^ join (!best_start + !best_len) 8)
                  ^ "]")
          else
            match domain_to_ascii host with
            | None -> None
            | Some decoded ->
              (* IPv4 number: 0x hex, a leading 0 octal, else
                 decimal; an empty digit run after the prefix
                 reads as 0 *)
              let ipv4_number part =
                if part = "" then None
                else
                  let radix, digits =
                    if
                      String.length part >= 2
                      && part.[0] = '0'
                      && (part.[1] = 'x' || part.[1] = 'X')
                    then (16, String.sub part 2 (String.length part - 2))
                    else if String.length part >= 2 && part.[0] = '0'
                    then (8, String.sub part 1 (String.length part - 1))
                    else (10, part)
                  in
                  if digits = "" then Some 0
                  else
                    let rec loop i acc =
                      if i >= String.length digits then Some acc
                      else
                        let value = hex_value digits.[i] in
                        if value < 0 || value >= radix then None
                        else
                          let acc = (acc * radix) + value in
                          if acc > 0xffffffff then None
                          else loop (i + 1) acc
                    in
                    loop 0 0
              in
              let parts = String.split_on_char '.' decoded in
              let ends_in_number =
                let candidate =
                  match List.rev parts with
                  | "" :: second :: _ -> second
                  | last :: _ -> last
                  | [] -> ""
                in
                candidate <> ""
                && (String.for_all
                      (fun c -> c >= '0' && c <= '9')
                      candidate
                   || ipv4_number candidate <> None)
              in
              if not ends_in_number then
                Some decoded
              else
                let parts =
                  match List.rev parts with
                  | "" :: rest when List.length parts > 1 -> List.rev rest
                  | _ -> parts
                in
                let numbers =
                  if parts = [] || List.length parts > 4 then None
                  else
                    let rec loop acc = function
                      | [] -> Some (List.rev acc)
                      | part :: rest -> (
                          match ipv4_number part with
                          | Some value -> loop (value :: acc) rest
                          | None -> None)
                    in
                    loop [] parts
                in
                match numbers with
                | None -> None
                | Some numbers ->
                    let count = List.length numbers in
                    let rec check = function
                      | [] -> true
                      | [ last ] -> last < 1 lsl (8 * (5 - count))
                      | value :: rest -> value <= 255 && check rest
                    in
                    if not (check numbers) then None
                    else
                      let ipv4 =
                        List.fold_left
                          (fun acc (index, value) ->
                            if index = count - 1 then acc + value
                            else acc + (value lsl (8 * (3 - index))))
                          0
                          (List.mapi (fun i v -> (i, v)) numbers)
                      in
                      Some
                        (Printf.sprintf "%d.%d.%d.%d"
                           ((ipv4 lsr 24) land 0xff)
                           ((ipv4 lsr 16) land 0xff)
                           ((ipv4 lsr 8) land 0xff)
                           (ipv4 land 0xff))
        in
        (match (normalized_host, port) with
         | None, _ | _, Error () -> fail "Invalid URL"
         | Some host, Ok port ->
             let raw_path =
               let stop =
                 let rec scan i =
                   if i >= String.length tail then i
                   else if tail.[i] = '?' || tail.[i] = '#' then i
                   else scan (i + 1)
                 in
                 scan 0
               in
               String.sub tail 0 stop
               |> String.map (fun c -> if c = '\\' then '/' else c)
             in
             (* dot-segment resolution, %2e spellings included *)
             let is_dot segment =
               let lower = String.lowercase_ascii segment in
               lower = "." || lower = "%2e"
             in
             let is_dotdot segment =
               let lower = String.lowercase_ascii segment in
               lower = ".." || lower = ".%2e" || lower = "%2e."
               || lower = "%2e%2e"
             in
             let segments =
               String.split_on_char '/' raw_path
               |> List.fold_left
                    (fun acc segment ->
                      if is_dot segment then acc
                      else if is_dotdot segment then
                        match acc with _ :: rest -> rest | [] -> []
                      else segment :: acc)
                    []
               |> List.rev
             in
             let encode segment =
               let buffer = Buffer.create (String.length segment) in
               String.iter
                 (fun c ->
                   let code = Char.code c in
                   if
                     code <= 0x20 || code >= 0x7f
                     || List.mem c [ '"'; '#'; '<'; '>'; '?'; '^'; '`'; '{'; '}' ]
                   then
                     Buffer.add_string buffer
                       (Printf.sprintf "%%%02X" code)
                   else Buffer.add_char buffer c)
                 segment;
               Buffer.contents buffer
             in
             let path =
               match segments with
               | [] | [ "" ] -> ""
               | _ ->
                   let joined =
                     String.concat "/" (List.map encode segments)
                   in
                   let joined =
                     if joined = "" || joined.[0] = '/' then joined
                     else "/" ^ joined
                   in
                   let len = ref (String.length joined) in
                   while !len > 0 && joined.[!len - 1] = '/' do
                     decr len
                   done;
                   String.sub joined 0 !len
             in
             Ok
               (scheme ^ "://" ^ host
               ^ (match port with
                  | Some value -> ":" ^ string_of_int value
                  | None -> "")
               ^ path))

(* ConsoleAccess.server: metadata.server or default; the retired
   console.opencode.ai host maps onto the default server. *)
let console_server metadata =
  let server =
    match List.assoc_opt "server" metadata with
    | Some (Json.String value) -> value
    | _ -> console_default_server
  in
  let legacy = "https://console.opencode.ai" in
  if
    String.length server >= String.length legacy
    && String.sub server 0 (String.length legacy) = legacy
    && (String.length server = String.length legacy
       || server.[String.length legacy] = '/')
  then
    console_default_server
    ^ String.sub server (String.length legacy)
        (String.length server - String.length legacy)
  else server

(* ConsoleAccess.headers: bearer plus x-org-id when the sign-in
   chose an organization. *)
let console_headers ~access ~metadata =
  ("authorization", "Bearer " ^ access)
  ::
  (match List.assoc_opt "orgID" metadata with
   | Some (Json.String org_id) -> [ ("x-org-id", org_id) ]
   | _ -> [])

let console_device_code_request ~server =
  ( server ^ "/auth/device/code",
    Json.Object
      [
        ("client_id", Json.String console_client_id);
        ("supports_org_scope", Json.Bool true);
      ] )

let console_instructions user_code = "Enter code: " ^ user_code

(* Verification URL: new URL(verification_uri_complete,
   server + "/") and must be http(s), returned as href. The base
   has a trailing slash, so a relative reference resolves under
   the server path, an absolute-path reference replaces it, and
   a query/fragment-only reference keeps it. *)
let console_verification_url ~server verification_uri_complete =
  let fail message =
    Error (Printf.sprintf "Invalid device verification URL: %s" message)
  in
  let reference =
    String.to_seq verification_uri_complete
    |> Seq.filter (fun c -> c <> '\t' && c <> '\n' && c <> '\r')
    |> String.of_seq
  in
  let reference =
    let len = String.length reference in
    let first = ref 0 and last = ref len in
    while !first < len && Char.code reference.[!first] <= 0x20 do
      incr first
    done;
    while !last > !first && Char.code reference.[!last - 1] <= 0x20 do
      decr last
    done;
    String.sub reference !first (!last - !first)
  in
  let origin =
    match String.index_opt server '/' with
    | None -> server
    | Some first -> (
        let rest =
          String.sub server (first + 1) (String.length server - first - 1)
        in
        if String.length rest > 0 && rest.[0] = '/' then
          let authority = String.sub rest 1 (String.length rest - 1) in
          match String.index_opt authority '/' with
          | Some slash -> String.sub server 0 (first + 2 + slash)
          | None -> server
        else server)
  in
  let scheme_of text =
    let len = String.length text in
    if
      len = 0
      || not
           ((text.[0] >= 'a' && text.[0] <= 'z')
           || (text.[0] >= 'A' && text.[0] <= 'Z'))
    then None
    else
      let rec scan i =
        if i >= len then None
        else if text.[i] = ':' then
          Some (String.lowercase_ascii (String.sub text 0 i))
        else if
          (text.[i] >= 'a' && text.[i] <= 'z')
          || (text.[i] >= 'A' && text.[i] <= 'Z')
          || (text.[i] >= '0' && text.[i] <= '9')
          || List.mem text.[i] [ '+'; '-'; '.' ]
        then scan (i + 1)
        else None
      in
      scan 1
  in
  let is_slash c = c = '/' || c = '\\' in
  let candidate =
    match scheme_of reference with
    | Some ("http" | "https") -> Ok reference
    | Some _ -> Error "expected HTTP(S)"
    | None ->
        if
          String.length reference >= 2
          && is_slash reference.[0] && is_slash reference.[1]
        then
          let scheme =
            match scheme_of server with Some scheme -> scheme | None -> "https"
          in
          Ok (scheme ^ ":" ^ reference)
        else if String.length reference > 0 && is_slash reference.[0] then
          Ok (origin ^ reference)
        else Ok (server ^ "/" ^ reference)
  in
  match candidate with
  | Error message -> fail message
  | Ok candidate ->
      (* split fragment, then query; normalize origin + path *)
      let base, fragment =
        match String.index_opt candidate '#' with
        | Some index ->
            ( String.sub candidate 0 index,
              Some
                (String.sub candidate (index + 1)
                   (String.length candidate - index - 1)) )
        | None -> (candidate, None)
      in
      let base, query =
        match String.index_opt base '?' with
        | Some index ->
            ( String.sub base 0 index,
              Some (String.sub base (index + 1) (String.length base - index - 1)) )
        | None -> (base, None)
      in
      (match normalize_server base with
       | Error message ->
           let prefix = "Invalid OpenCode server URL: " in
           let detail =
             if
               String.length message > String.length prefix
               && String.sub message 0 (String.length prefix) = prefix
             then
               String.sub message (String.length prefix)
                 (String.length message - String.length prefix)
             else message
           in
           fail detail
       | Ok normalized ->
           (* WHATWG percent-encode sets: the special-query set
              takes the single quote and leaves the backtick, the
              fragment set the other way round; both take C0
              controls, space, DEL and non-ASCII *)
           let encode extra text =
             let buffer = Buffer.create (String.length text) in
             String.iter
               (fun c ->
                 let code = Char.code c in
                 if
                   code <= 0x20 || code >= 0x7f
                   || List.mem c ('"' :: '<' :: '>' :: extra)
                 then
                   Buffer.add_string buffer (Printf.sprintf "%%%02X" code)
                 else Buffer.add_char buffer c)
               text;
             Buffer.contents buffer
           in
           (* href keeps a trailing slash the pathname had, and
              an empty pathname is "/" *)
           let has_path =
             match String.index_opt normalized '/' with
             | Some first -> (
                 let rest =
                   String.sub normalized (first + 2)
                     (String.length normalized - first - 2)
                 in
                 String.contains rest '/')
             | None -> false
           in
           let lower_base = String.lowercase_ascii base in
           let trailing =
             (not has_path)
             || String.ends_with ~suffix:"/" base
             || String.ends_with ~suffix:"\\/" base
             || String.ends_with ~suffix:"/." lower_base
             || String.ends_with ~suffix:"/.." lower_base
             || String.ends_with ~suffix:"/%2e" lower_base
             || String.ends_with ~suffix:"/.%2e" lower_base
             || String.ends_with ~suffix:"/%2e." lower_base
             || String.ends_with ~suffix:"/%2e%2e" lower_base
           in
           Ok
             (normalized
             ^ (if trailing then "/" else "")
             ^ (match query with
                | Some query -> "?" ^ encode [ '\'' ] query
                | None -> "")
             ^ match fragment with
               | Some fragment -> "#" ^ encode [ '`' ] fragment
               | None -> ""))

type device_poll =
  | Device_pending (* authorization_pending: same interval *)
  | Device_slow_down (* slow_down: interval + 5s *)
  | Device_failed of string
  | Device_token

let device_poll_step = function
  | `Token -> Device_token
  | `Error "authorization_pending" -> Device_pending
  | `Error "slow_down" -> Device_slow_down
  | `Error error ->
      Device_failed (Printf.sprintf "Device authorization failed: %s" error)

let device_next_interval_ms ~interval_ms = function
  | Device_slow_down -> interval_ms + 5000
  | _ -> interval_ms

let console_device_token_request ~server ~device_code =
  ( server ^ "/auth/device/token",
    Json.Object
      [
        ( "grant_type",
          Json.String "urn:ietf:params:oauth:grant-type:device_code" );
        ("device_code", Json.String device_code);
        ("client_id", Json.String console_client_id);
      ] )

let console_refresh_request ~server ~refresh =
  ( server ^ "/auth/device/token",
    Json.Object
      [
        ("grant_type", Json.String "refresh_token");
        ("refresh_token", Json.String refresh);
        ("client_id", Json.String console_client_id);
      ] )

let console_revoke_request ~server ~refresh =
  ( server ^ "/auth/oauth/revoke",
    [
      ("token", refresh);
      ("token_type_hint", "refresh_token");
      ("client_id", console_client_id);
    ] )

(* Org choice after device login: the token's org when scoped, else
   the first org by name then id; a scoped org that is missing is an
   error. No orgs at all means a personal sign-in. *)
let console_choose_org ~org_id orgs =
  match org_id with
  | Some id -> (
      match List.find_opt (fun (org_id, _) -> org_id = id) orgs with
      | Some org -> Ok (Some org)
      | None ->
          Error (Printf.sprintf "OpenCode organization not found: %s" id))
  | None ->
      let sorted =
        List.stable_sort
          (fun (a_id, a_name) (b_id, b_name) ->
            match Fuzzy.locale_compare a_name b_name with
            | 0 -> Fuzzy.locale_compare a_id b_id
            | other -> other)
          orgs
      in
      Ok (match sorted with [] -> None | org :: _ -> Some org)

let console_credential_metadata ~server ~account_id ~email ~org =
  [
    ("server", Json.String server);
    ("accountID", Json.String account_id);
    ("email", Json.String email);
  ]
  @
  match org with
  | None -> []
  | Some (org_id, org_name) ->
      [ ("orgID", Json.String org_id); ("orgName", Json.String org_name) ]

(* Account label is the org name when present. *)
let console_label metadata =
  match List.assoc_opt "orgName" metadata with
  | Some (Json.String name) -> Some name
  | _ -> None

(* Refresh keeps metadata, updating org only when the token carries
   one; the org name survives when the org is unchanged. *)
let console_refresh_metadata ~metadata ~org_id =
  match org_id with
  | None -> metadata
  | Some org_id ->
      let org_name =
        match
          ( List.assoc_opt "orgID" metadata,
            List.assoc_opt "orgName" metadata )
        with
        | Some (Json.String current), Some (Json.String name)
          when current = org_id ->
            name
        | _ -> org_id
      in
      List.filter
        (fun (key, _) -> key <> "orgID" && key <> "orgName")
        metadata
      @ [ ("orgID", Json.String org_id); ("orgName", Json.String org_name) ]

let console_config_url ~server = server ^ console_config_path
let console_user_url ~server = server ^ "/api/user"
let console_orgs_url ~server = server ^ "/api/orgs"
let console_lists_header = "x-opencode-instructions-skills"

(* --- third-party registrations --- *)

(* google-ai-plan.ts / chatgpt.ts / claude-agent/integration.ts *)
let google_ai_plan_id = "google-ai-plan"
let google_ai_plan_name = "Google AI Ultra plan"
let google_ai_plan_method_id = "google"
let google_ai_plan_label = "Sign in with Google (AI Ultra)"
let google_integration_name = "Gemini API key"
let google_key_label = "Gemini API key"
let chatgpt_method_id = "chatgpt-token-sharing"
let chatgpt_label = "Sign in with ChatGPT"
let claude_agent_name = "Claude Agent"
let claude_agent_method_id = "claude-login"
let claude_agent_label = "Claude Agent"

(* The built-in integration list the dialog starts from before
   catalog/config/MCP integrations join: OpenCode Console first,
   then the provider plugins, with the plan/ChatGPT/Claude Agent
   registrations that Provider_plugins does not carry. Names for
   catalog providers come from the catalog at runtime; here the id
   is the fallback name. *)

(* OAuth method forms (github-copilot.ts / gitlab.ts /
   snowflake-cortex.ts / litellm.ts registration form fields). *)
let oauth_form integration_id method_id =
  match (integration_id, method_id) with
  | "github-copilot", "device" ->
      Some
        [
          Auth_login.form_field ~required:true
            ~title:"Select GitHub deployment type"
            ~options:
              [ ("github.com", "GitHub.com"); ("enterprise", "GitHub Enterprise") ]
            ~option_descriptions:
              [
                ("github.com", "Public");
                ("enterprise", "Data residency or self-hosted");
              ]
            ~key:"deploymentType" "string";
          Auth_login.form_field ~required:true
            ~title:"Enter your GitHub Enterprise URL or domain"
            ~placeholder:"company.ghe.com or https://company.ghe.com"
            ~when_:[ ("deploymentType", "eq", Json.String "enterprise") ]
            ~key:"enterpriseUrl" "string";
        ]
  | "gitlab", "pkce" ->
      Some
        [
          (let default_url =
             (* gitlab.ts resolveDefaultInstanceUrl: the env value
                verbatim (?? only falls back when unset, so an
                empty or padded value stands as placeholder and
                default) *)
             Option.value
               (Sys.getenv_opt "GITLAB_INSTANCE_URL")
               ~default:"https://gitlab.com"
           in
           Auth_login.form_field ~title:"GitLab instance URL"
             ~description:
               "Leave the default to use gitlab.com, or enter your \
                self-managed GitLab URL."
             ~placeholder:default_url ~pattern:"^https?://\\S+$"
             ~default:(Json.String default_url) ~key:"instanceUrl" "string");
        ]
  | "snowflake-cortex", "key" ->
      Some
        [
          Auth_login.form_field ~required:true ~title:"Snowflake account"
            ~placeholder:"myorg-myaccount" ~key:"account" "string";
        ]
  | "snowflake-cortex", "browser" ->
      Some
        [
          Auth_login.form_field ~required:true ~title:"Snowflake account"
            ~placeholder:"myorg-myaccount" ~key:"account" "string";
          Auth_login.form_field ~title:"Snowflake role (optional)" ~key:"role"
            "string";
        ]
  | "litellm", ("browser" | "key") ->
      (* litellm.ts: the key method asks the same baseURLField as
         browser sign-in; the answer lands in credential metadata,
         where discovery reads it back *)
      Some
        [
          Auth_login.form_field ~required:true ~title:"LiteLLM proxy URL"
            ~placeholder:"e.g. http://localhost:4000"
            ~pattern:"^https?://\\S+$" ~key:"baseURL" "string";
        ]
  | "bifrost", "key" ->
      Some
        [
          Auth_login.form_field ~required:true ~title:"Bifrost gateway URL"
            ~placeholder:"e.g. http://localhost:8080"
            ~pattern:"^https?://\\S+$" ~key:"baseURL" "string";
        ]
  | "portkey", "key" ->
      (* portkey.ts baseURLField is not required: blank keeps the
         cloud gateway the placeholder names *)
      Some
        [
          Auth_login.form_field
            ~title:"Gateway URL, for a self-hosted Portkey gateway"
            ~placeholder:"https://api.portkey.ai/v1"
            ~pattern:"^https?://\\S+$" ~key:"baseURL" "string";
        ]
  | "kong", "key" ->
      Some
        [
          Auth_login.form_field ~required:true ~title:"Kong route URL"
            ~description:"The route's URL without /chat/completions"
            ~placeholder:"e.g. https://kong.example.com/openai"
            ~format:"uri" ~key:"baseURL" "string";
        ]
  | _ -> None

(* The gateway plugins (litellm/bifrost/portkey/kong.ts) drop the
   baseURL form when config or the environment already names the
   gateway: the field would only collect an ignored value.
   [config_base_url] is the configured provider's settings.baseURL
   as JSON (None when absent). LiteLLM reads
   gatewayURL(config) ?? gatewayURL(first truthy env), so an
   unusable config value still falls through to the environment;
   the others read gatewayURL(config ?? env), so a present but
   unusable config value (even an empty string) blocks the env. *)
let gateway_base_url_preset ~integration_id ~config_base_url ~getenv =
  let gateway suffix = function
    | Some url -> Provider_plugins.gateway_url url suffix <> None
    | None -> false
  in
  let config_string =
    match config_base_url with
    | Some (Json.String url) -> Some url
    | _ -> None
  in
  let config_or_env env_name suffix =
    match config_base_url with
    | Some _ -> gateway suffix config_string
    | None -> gateway suffix (getenv env_name)
  in
  match integration_id with
  | "litellm" ->
      gateway "/v1" config_string
      || gateway "/v1"
           (List.find_map
              (fun name ->
                match getenv name with
                | Some value when value <> "" -> Some value
                | _ -> None)
              [ "LITELLM_BASE_URL"; "LITELLM_PROXY_URL" ])
  | "bifrost" -> config_or_env "BIFROST_BASE_URL" "/v1"
  | "portkey" -> config_or_env "PORTKEY_BASE_URL" "/v1"
  | "kong" -> config_or_env "KONG_BASE_URL" "/chat/completions"
  | _ -> false

(* azure.ts configuredResource: the resourceName form drops when
   settings.resourceName is a non-blank string, either resource
   env name is set non-empty (the first name wins outright, an
   empty value masking the second), or settings.baseURL is any
   string at all. *)
let azure_resource_preset ~config_resource_name ~config_base_url ~getenv =
  let resolved =
    match config_resource_name with
    | Some (Json.String name) when Fuzzy.trim_js name <> "" -> Some name
    | _ -> (
        match getenv "AZURE_RESOURCE_NAME" with
        | Some _ as value -> value
        | None -> getenv "AZURE_COGNITIVE_SERVICES_RESOURCE_NAME")
  in
  (match resolved with Some name -> name <> "" | None -> false)
  || match config_base_url with Some (Json.String _) -> true | _ -> false

(* azure.ts: the Microsoft Entra ID external method registers
   only when the Azure CLI is on PATH (available =
   Boolean(which("az"))); without it the row offers just the
   key and env methods. Its resourceName form drops under the
   same configuredResource preset as the key form, but spells
   the field its own way: title "Azure resource", the resource
   pattern, and a description the key form does not carry. *)
let azure_cli_method ~available ~preset =
  if not available then None
  else
    Some
      (Auth_login.External_method
         {
           id = "azure-cli";
           label = "Microsoft Entra ID (Azure CLI)";
           form =
             (if preset then None
              else
                Some
                  [
                    Auth_login.form_field ~required:true
                      ~title:"Azure resource"
                      ~description:
                        "Enter the name of your Azure OpenAI or AI \
                         Services resource."
                      ~placeholder:"e.g. my-models"
                      ~pattern:"^[a-zA-Z0-9][a-zA-Z0-9-]*$"
                      ~key:"resourceName" "string";
                  ]);
         })

(* cloudflare-{ai-gateway,workers-ai}.ts: the key method asks
   only for the ids config/env do not already name, and for
   nothing when a baseURL is configured (any string, even
   empty, counts: typeof === "string"). The two plugins differ
   on an empty configured accountId: the gateway drops the
   field on env-truthy OR any configured string, while Workers
   resolves configured ?? env, so an empty configured string
   shadows a set environment and the field stays. An empty env
   value is falsy in both. [config_*] are the configured
   provider's settings values as JSON (None when absent). *)
let cloudflare_key_form ~integration_id ~config_base_url ~config_account_id
    ~config_gateway_id ~getenv =
  let is_string = function Some (Json.String _) -> true | _ -> false in
  let env_truthy name =
    match getenv name with Some value -> value <> "" | None -> false
  in
  let account_field =
    Auth_login.form_field ~required:true
      ~title:"Enter your Cloudflare Account ID"
      ~placeholder:"e.g. 1234567890abcdef1234567890abcdef" ~key:"accountId"
      "string"
  in
  let gateway_field =
    Auth_login.form_field ~required:true
      ~title:"Enter your Cloudflare AI Gateway ID"
      ~placeholder:"e.g. my-gateway" ~key:"gatewayId" "string"
  in
  if is_string config_base_url then None
  else
    match integration_id with
    | "cloudflare-ai-gateway" ->
        let fields =
          (if env_truthy "CLOUDFLARE_ACCOUNT_ID" || is_string config_account_id
           then []
           else [ account_field ])
          @
          if env_truthy "CLOUDFLARE_GATEWAY_ID" || is_string config_gateway_id
          then []
          else [ gateway_field ]
        in
        if fields = [] then None else Some fields
    | "cloudflare-workers-ai" ->
        let resolved =
          match config_account_id with
          | Some (Json.String value) -> value <> ""
          | _ -> env_truthy "CLOUDFLARE_ACCOUNT_ID"
        in
        if resolved then None else Some [ account_field ]
    | _ -> None

(* amazon-bedrock.ts / google-vertex.ts: the external methods'
   forms offer what the local AWS / gcloud configuration already
   names -- discovered profile / project / location options with
   a count description, custom entry always allowed -- instead of
   a bare text field claiming nothing was found. The pure pieces
   below take file contents and the environment injected; the
   integration-list normalize in cli.ml reads the real files
   (AWS_CONFIG_FILE / AWS_SHARED_CREDENTIALS_FILE, the gcloud
   configuration directory), as the plugins read them at load. *)

let dedup_preserving values =
  let rec go seen = function
    | [] -> []
    | value :: rest ->
        if List.mem value seen then go seen rest
        else value :: go (value :: seen) rest
  in
  go [] values

(* JS ^ under the m flag: start of input or after a line
   terminator. *)
let js_line_start cps index =
  index = 0 || List.mem cps.(index - 1) [ 10; 13; 0x2028; 0x2029 ]

let string_of_cps cps start length =
  let buffer = Buffer.create length in
  for index = start to start + length - 1 do
    Fuzzy.encode_cp buffer cps.(index)
  done;
  Buffer.contents buffer

(* amazon-bedrock.ts section scan: /^\s*\[([^\]\r\n]+)\]/gm
   captures, in order. The \s* may cross blank lines, so one
   section can be captured from several line starts; the Set
   dedup in aws_profiles absorbs that, as it absorbs repeats. *)
let aws_sections content =
  let cps = Array.of_list (Fuzzy.codepoints content) in
  let count = Array.length cps in
  let captures = ref [] in
  for index = 0 to count - 1 do
    if js_line_start cps index then begin
      let cursor = ref index in
      while !cursor < count && Fuzzy.is_js_whitespace cps.(!cursor) do
        incr cursor
      done;
      if !cursor < count && cps.(!cursor) = Char.code '[' then begin
        let start = !cursor + 1 in
        let stop = ref start in
        while
          !stop < count
          && cps.(!stop) <> Char.code ']'
          && cps.(!stop) <> 10 && cps.(!stop) <> 13
        do
          incr stop
        done;
        if !stop < count && cps.(!stop) = Char.code ']' && !stop > start
        then
          captures :=
            string_of_cps cps start (!stop - start) :: !captures
      end
    end
  done;
  List.rev !captures

(* JS Array.prototype.toSorted() default order: UTF-16 code
   units, so a supplementary character sorts by its high
   surrogate, before BMP characters from U+E000 up. *)
let utf16_compare a b =
  let units text =
    Fuzzy.codepoints text
    |> List.concat_map (fun cp ->
           if cp > 0xffff then
             let value = cp - 0x10000 in
             [ 0xd800 + (value lsr 10); 0xdc00 + (value land 0x3ff) ]
           else [ cp ])
  in
  compare (units a) (units b)

(* amazon-bedrock.ts profiles: the config file prefixes all but
   "default" with "profile " (bare config sections are not
   profiles), the credentials file uses bare names (a literal
   "profile dev" section there stays that name); names are
   trimmed, deduped across both files, empties dropped, sorted.
   [config] / [credentials] are the file contents, None when
   unreadable. *)
let aws_profiles ~config ~credentials =
  let from_config =
    match config with
    | None -> []
    | Some content ->
        List.filter_map
          (fun raw ->
            let section = Fuzzy.trim_js raw in
            if section = "default" then Some section
            else if String.starts_with ~prefix:"profile " section then
              Some
                (Fuzzy.trim_js
                   (String.sub section 8 (String.length section - 8)))
            else None)
          (aws_sections content)
  in
  let from_credentials =
    match credentials with
    | None -> []
    | Some content -> List.map Fuzzy.trim_js (aws_sections content)
  in
  dedup_preserving (from_config @ from_credentials)
  |> List.filter (fun profile -> profile <> "")
  |> List.sort utf16_compare

let bedrock_profile_form profiles =
  [
    Auth_login.form_field ~required:true ~title:"AWS profile"
      ~description:
        (match profiles with
         | [] -> "No profiles found in your AWS configuration."
         | [ _ ] -> "Found 1 profile in your AWS configuration."
         | _ ->
             Printf.sprintf "Found %d profiles in your AWS configuration."
               (List.length profiles))
      ~min_length:1 ~pattern:"\\S" ~placeholder:"Profile name"
      ~custom:true
      ~options:(List.map (fun profile -> (profile, profile)) profiles)
      ~has_options:true ~key:"profile" "string";
  ]

(* google-vertex.ts gcloud configuration scan:
   /^<key>\s*=\s*(\S+)/gm values in order. The key must start a
   line; the \s* runs may cross lines, so the value can land on
   a later line than the key. *)
let gcloud_ini_values key content =
  let cps = Array.of_list (Fuzzy.codepoints content) in
  let count = Array.length cps in
  let key_cps = Fuzzy.codepoints key in
  let values = ref [] in
  let pos = ref 0 in
  while !pos < count do
    let matched_end =
      if not (js_line_start cps !pos) then None
      else
        let cursor = ref !pos in
        let key_ok =
          List.for_all
            (fun cp ->
              if !cursor < count && cps.(!cursor) = cp then begin
                incr cursor;
                true
              end
              else false)
            key_cps
        in
        if not key_ok then None
        else begin
          while !cursor < count && Fuzzy.is_js_whitespace cps.(!cursor) do
            incr cursor
          done;
          if !cursor >= count || cps.(!cursor) <> Char.code '=' then None
          else begin
            incr cursor;
            while !cursor < count && Fuzzy.is_js_whitespace cps.(!cursor)
            do
              incr cursor
            done;
            let start = !cursor in
            while
              !cursor < count && not (Fuzzy.is_js_whitespace cps.(!cursor))
            do
              incr cursor
            done;
            if !cursor = start then None
            else Some (string_of_cps cps start (!cursor - start), !cursor)
          end
        end
    in
    match matched_end with
    | Some (value, stop) ->
        values := value :: !values;
        pos := stop
    | None -> incr pos
  done;
  List.rev !values

(* google-vertex.ts resolveProject / resolveLocation: the
   configured setting wins by ?? (a present non-string blocks
   the environment and then fails the typeof check; null or
   absent falls through), then the first environment name that
   is set at all, even to "". *)
let vertex_resolve config getenv names =
  match config with
  | Some (Json.String value) -> Some value
  | Some Json.Null | None -> List.find_map getenv names
  | Some _ -> None

(* google-vertex.ts projects / locations: the resolved project,
   each gcloud configuration's first project= (in configuration
   order), then the ADC quota project, deduped with empties
   dropped; locations lead with the resolved location (or
   "global"), then global/us/eu and every region= in order,
   deduped with no empty drop -- an empty resolved location
   stays first and becomes the form default. *)
let vertex_discovery ~config_project ~config_location ~getenv
    ~config_contents ~adc_quota_project =
  let project =
    vertex_resolve config_project getenv
      [ "GOOGLE_VERTEX_PROJECT"; "GOOGLE_CLOUD_PROJECT"; "GCP_PROJECT";
        "GCLOUD_PROJECT" ]
  in
  let location =
    vertex_resolve config_location getenv
      [ "GOOGLE_VERTEX_LOCATION"; "GOOGLE_CLOUD_LOCATION";
        "VERTEX_LOCATION" ]
  in
  let projects =
    dedup_preserving
      ((match project with Some value -> [ value ] | None -> [])
      @ List.filter_map
          (fun content ->
            match gcloud_ini_values "project" content with
            | first :: _ -> Some first
            | [] -> None)
          config_contents
      @ match adc_quota_project with Some value -> [ value ] | None -> [])
    |> List.filter (fun value -> value <> "")
  in
  let locations =
    dedup_preserving
      ((match location with Some value -> value | None -> "global")
      :: "global" :: "us" :: "eu"
      :: List.concat_map (gcloud_ini_values "region") config_contents)
  in
  (projects, locations)

(* google-vertex.ts decodeADCFile: quota_project_id only when
   the ADC file is a JSON object naming it as a string; any
   other shape (including a non-string quota_project_id, which
   fails the schema) reads as absent. *)
let adc_quota_project = function
  | None -> None
  | Some content -> (
      match Json.parse_strict content with
      | Ok json -> (
          match Json.find "quota_project_id" json with
          | Some (Json.String value) -> Some value
          | Some _ | None -> None)
      | Error _ -> None)

(* google-vertex.ts gcloud directory, same lookup as gcloud
   itself: CLOUDSDK_CONFIG when set non-empty ("~" and "~/..."
   resolve against home), else %APPDATA%\gcloud on Windows when
   APPDATA is set non-empty, else ~/.config/gcloud. *)
let gcloud_dir ~getenv ~home ~is_windows =
  match getenv "CLOUDSDK_CONFIG" with
  | Some "~" -> home
  | Some value
    when String.length value > 2 && String.sub value 0 2 = "~/" ->
      Filename.concat home (String.sub value 2 (String.length value - 2))
  | Some value when value <> "" -> value
  | _ -> (
      match (is_windows, getenv "APPDATA") with
      | true, Some appdata when appdata <> "" ->
          Filename.concat appdata "gcloud"
      | _ -> Filename.concat (Filename.concat home ".config") "gcloud")

(* google-vertex.ts configuration order: config_* entries only,
   the active configuration first (active_config trimmed, empty
   or unreadable meaning "default"), the rest localeCompare. *)
let gcloud_config_names ~active_config ~names =
  let active =
    "config_"
    ^
    match active_config with
    | Some content ->
        let name = Fuzzy.trim_js content in
        if name = "" then "default" else name
    | None -> "default"
  in
  names
  |> List.filter (String.starts_with ~prefix:"config_")
  |> List.stable_sort (fun a b ->
         compare (b = active) (a = active) |> fun order ->
         if order <> 0 then order else Fuzzy.locale_compare a b)

let vertex_adc_form ~projects ~locations =
  let project_default =
    match projects with
    | first :: _ -> Some (Json.String first)
    | [] -> None
  in
  let location_default =
    match locations with first :: _ -> first | [] -> "global"
  in
  [
    Auth_login.form_field ~required:true ~title:"Google Cloud project"
      ~description:
        (match projects with
         | [] -> "No projects found in your gcloud configuration."
         | [ _ ] -> "Found 1 project in your gcloud configuration."
         | _ ->
             Printf.sprintf "Found %d projects in your gcloud configuration."
               (List.length projects))
      ~min_length:1 ~pattern:"\\S" ~placeholder:"Project ID" ~custom:true
      ~options:(List.map (fun project -> (project, project)) projects)
      ~has_options:true ?default:project_default ~key:"project" "string";
    Auth_login.form_field ~required:true ~title:"Location"
      ~description:
        "global serves the most models. Use us, eu, or a single region \
         for data residency or regional quota."
      ~min_length:1 ~pattern:"\\S" ~placeholder:"Location" ~custom:true
      ~options:(List.map (fun location -> (location, location)) locations)
      ~has_options:true ~default:(Json.String location_default)
      ~key:"location" "string";
  ]

let builtin_integrations ~connections_of =
  let console =
    integration ~id:console_integration_id ~name:console_integration_name
      ~methods:
        [
          Auth_login.OAuth_method
            {
              id = console_method_id;
              label = console_method_label;
              form =
                Some
                  [
                    Auth_login.form_field ~hidden:true
                      ~default:(Json.String console_default_server)
                      ~format:"uri" ~key:"server" "string";
                  ];
            };
          Auth_login.Key_method
            { label = Some console_key_label; form = None };
          Auth_login.Env_method { names = console_env };
        ]
      ~connections:(connections_of console_integration_id) ()
  in
  let google_ai_plan =
    integration ~id:google_ai_plan_id ~name:google_ai_plan_name
      ~methods:
        [
          Auth_login.OAuth_method
            {
              id = google_ai_plan_method_id;
              label = google_ai_plan_label;
              form = None;
            };
        ]
      ~connections:(connections_of google_ai_plan_id) ()
  in
  let from_plugins =
    List.map
      (fun (plugin : Provider_plugins.plugin) ->
        let methods =
          List.map
            (fun (method_ : Provider_plugins.auth_method) ->
              match method_.kind with
              | Provider_plugins.Env ->
                  Auth_login.Env_method { names = method_.env_names }
              | Provider_plugins.Key ->
                  Auth_login.Key_method
                    {
                      label = method_.label;
                      form =
                        (match method_.form with
                         | [] -> oauth_form plugin.integration_id "key"
                         | fields ->
                             Some
                               (List.map
                                  (fun (field : Provider_plugins.form_field) ->
                                    Auth_login.form_field ~title:field.title
                                      ~required:field.required ~key:field.key
                                      "string")
                                  fields));
                    }
              | Provider_plugins.Oauth ->
                  Auth_login.OAuth_method
                    {
                      id = Option.value method_.method_id ~default:"browser";
                      label = Option.value method_.label ~default:"";
                      form =
                        oauth_form plugin.integration_id
                          (Option.value method_.method_id ~default:"browser");
                    }
              | Provider_plugins.External ->
                  Auth_login.External_method
                    {
                      id = Option.value method_.method_id ~default:"";
                      label = Option.value method_.label ~default:"";
                      form = None;
                    })
            plugin.methods
        in
        integration ~id:plugin.integration_id ~name:plugin.integration_id
          ~methods
          ~connections:(connections_of plugin.integration_id) ())
      Provider_plugins.all
  in
  console :: google_ai_plan :: from_plugins

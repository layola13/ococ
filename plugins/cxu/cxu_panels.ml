(* cxu panels: the whole cxu plugin surface is six slash
   commands, each opening a real in-TUI panel flow (host
   ui.dialog select/prompt/confirm over the session). No
   per-action slash commands, no exit/re-enter, no help-text
   stubs. Data semantics follow the cxu web UI
   (codex-react-ui): provider -> groups -> keys/models,
   protocol/key-mode/ratio per group. *)
open Plugin_sdk

let opt ?description ?category ?(disabled = false) title =
  dialog_option ?description ?category ~disabled title

(* Panel copy i18n (r33a): existing cxu locale-pack keys via
   Cxu_lang_common.t; a missing key returns the key itself,
   so fall back to the English source string. Strings with
   no pack key stay English (listed in the round report). *)
let tr key fallback =
  let text = Cxu_lang_common.t key in
  if text = key then fallback else text

let trv key values fallback =
  let text = Cxu_lang_common.t ~values key in
  if text = key then fallback else text

let back_label () = tr "settings.back" "Back"

(* "Use a model from this relay" request for the host
   dispatch_result model hook: set when the panel picks a
   model, consumed by the tui command's run_model so the
   live session switches when the panel closes (writing the
   config model alone left the running TUI on the old model
   while the toast claimed it was set). *)
let pending_model_request : string option ref = ref None

(* auto-ban (web semantics): a banned group stays disabled
   until the user sets Status back to enabled -- fixing the
   key does not re-enable it. Every surface that can leave
   the user thinking the group is live again must say so. *)
let group_ban_reason group =
  if
    Cxu_common.get_string_default "status" "enabled" group
    = "disabled"
  then
    match Cxu_common.get_string "banReason" group with
    | Some reason when String.trim reason <> "" -> Some reason
    | _ -> None
  else None

let group_disabled_note group =
  if
    Cxu_common.get_string_default "status" "enabled" group
    <> "disabled"
  then ""
  else
    " · "
    ^
    match group_ban_reason group with
    | Some _ -> tr "cxu.relay.disabledAutoBan" "disabled (auto-ban)"
    | None -> tr "cxu.relay.disabled" "disabled"

let maybe_auto_ban_hint pid gid =
  let store = Cxu_common.load_store () in
  match Cxu_common.find_provider store pid with
  | Some provider -> (
      match Cxu_common.find_group provider gid with
      | Some group -> (
          match group_ban_reason group with
          | Some reason ->
              dialog_alert
                ~title:
                  (tr "cxu.relay.disabledAutoBan"
                     "disabled (auto-ban)")
                ~message:
                  (trv "cxu.relay.autoBanHint"
                     [ ("reason", reason) ]
                     ("This group is still disabled by auto-ban ("
                     ^ reason
                     ^ "). The key works now, but the group will \
                        not be used until you set Status to enabled \
                        in Edit group fields."))
                ()
          | None -> ())
      | None -> ())
  | None -> ()
let actions_category () = tr "settings.members.actions" "Actions"

(* Errors must be visible in-panel: returning Error here was
   swallowed by every [|> ignore] call site, making failures
   look like success. Alert and settle Ok. *)
(* short success = toast (non-blocking), long output
   (diff/history/stats/list) = scrollable alert, errors
   always alert *)
(* commons result lines are English templates; the ones with
   an existing cxu pack key are rendered through it (the
   rest stay English until a key exists -- never invent a
   key the packs do not carry). *)
let translate_result_line line =
  let exact =
    [
      ("Profile exported.", "settings.profile.exported");
      ("Profile imported.", "settings.profile.imported");
      ("Relay config exported.", "settings.relay.relayExported");
      ("Profile export failed.", "settings.profile.exportFailed");
      ("Profile import failed.", "settings.profile.importFailed");
      ("Failed to fetch models", "settings.relay.fetchModelsFailed");
    ]
  in
  match List.assoc_opt line exact with
  | Some key -> tr key line
  | None -> line

let show_result title = function
  | Ok lines ->
      let lines = List.map translate_result_line lines in
      let message = String.concat "\n" lines in
      if List.length lines <= 2 && String.length message <= 160
      then dialog_toast ~title message
      else dialog_alert ~title ~message ();
      Ok []
  | Error message ->
      dialog_alert
        ~title:(title ^ " " ^ tr "settings.gateway.kpi.fail" "failed")
        ~message ();
      Ok []

(* panel exec is argv-shaped everywhere: values with spaces
   (names, paths, models, keys) must never be word-split.
   Cxu_common has a real exec_args; the other commons take a
   single input string, so their adapters join argv where
   every argument is a single token by construction (theme
   id/mode, lang code, git branch/flag) or the whole tail is
   one path. Explorer open reads directly instead. *)

(* Async panel operations (user order 2026-12-25: every
   panel async): slow work runs behind a loading dialog
   (Plugin_sdk.dialog_loading) -- first frame immediate,
   keys answered while it runs, Esc cancels the wait,
   errors still alert in-panel. Fast work settles inside
   the grace window with no dialog flash. *)
let show_result_async title work =
  match dialog_loading ~title work with
  | Some result -> show_result title result
  | None ->
      dialog_toast ~title (tr "settings.cancel" "Cancelled");
      Ok []

let git_exec_args = Cxu_git_common.exec_args
let theme_exec_args = Cxu_theme_common.exec_args
let lang_exec_args = Cxu_lang_common.exec_args

let prompt_required ~title ?description ?placeholder ?value
    ?(secret = false) () =
  match
    dialog_prompt ~title ?description ?placeholder ?value ~secret ()
  with
  | Some text when String.trim text <> "" -> Some (String.trim text)
  | _ -> None

(* Multi-key input (user 2026-12-26, corrected): one key
   per line in a multiline textbox -- paste several lines at
   once, Enter adds a line, Ctrl+S submits. Existing keys
   prefill the box but render masked per line; deleting a
   line deletes that key. Saved pools rotate per keyMode
   (polling default); a single key is used as-is. *)
let dedup_keys keys =
  List.fold_left
    (fun acc key ->
      let key = String.trim key in
      if key = "" || List.mem key acc then acc else acc @ [ key ])
    [] keys

let parse_keys_text text =
  text
  |> String.split_on_char '\n'
  |> List.concat_map (String.split_on_char ',')
  |> List.concat_map (String.split_on_char ';')
  |> dedup_keys

let keys_editor ~title initial =
  let initial = dedup_keys initial in
  match
    dialog_prompt ~title ~secret:true ~multiline:true
      ~description:
        (Printf.sprintf
           "One key per line; paste multiple lines at once. Enter = new line, Ctrl+S = submit. Current: %d key%s%s. Stored in ~/.config/opencode/cxu.json (0600), shown masked only; the pool rotates per request."
           (List.length initial)
           (if List.length initial = 1 then "" else "s")
           (match initial with
            | [] -> ""
            | keys ->
                " · "
                ^ String.concat ", "
                    (List.map Cxu_common.mask_key keys)))
      ~placeholder:"sk-...\nsk-..."
      ~value:(String.concat "\n" initial) ()
  with
  | None -> None
  | Some text -> Some (parse_keys_text text)

let keys_display keys =
  match dedup_keys keys with
  | [] -> ""
  | keys ->
      Printf.sprintf "%d key%s · %s" (List.length keys)
        (if List.length keys = 1 then "" else "s")
        (String.concat ", "
           (List.map Cxu_common.mask_key keys))

(* ---------- /cxu-replay: relay provider panel ---------- *)

(* Field-by-field edit form: every web-UI field listed with
   its current value; enums/bools picked, others prompted.
   No key=value shorthand, no hidden fields. *)
let field_value_text json field =
  let json =
    match String.split_on_char '.' field with
    | [ parent; child ] -> (
        match Json.find parent json with
        | Some nested -> (nested, child)
        | None -> (Json.Null, child))
    | _ -> (json, field)
  in
  let json, field = json in
  match Json.find field json with
  | None | Some Json.Null -> "(empty)"
  | Some (Json.String value) ->
      if field = "apiKey" then Cxu_common.mask_key value
      else if value = "" then "(empty)"
      else value
  | Some (Json.Bool b) -> string_of_bool b
  | Some (Json.Number n) -> n
  | Some (Json.Array items) -> (
      match field with
      | "modelMapping" ->
          String.concat ", "
            (List.filter_map
               (fun item ->
                 match
                   ( Cxu_common.get_string "from" item,
                     Cxu_common.get_string "to" item )
                 with
                 | Some from_, Some to_ -> Some (from_ ^ "=" ^ to_)
                 | _ -> None)
               items)
      | "statusCodeMapping" ->
          String.concat ", "
            (List.filter_map
               (fun item ->
                 match
                   ( Cxu_common.get_int "from" item,
                     Cxu_common.get_int "to" item )
                 with
                 | Some from_, Some to_ ->
                     Some
                       (string_of_int from_ ^ "="
                       ^ string_of_int to_)
                 | _ -> None)
               items)
      | "advancedModelMapping" ->
          String.concat ", "
            (List.filter_map
               (fun item ->
                 match
                   Cxu_common.get_string "requestModel" item
                 with
                 | None -> None
                 | Some request ->
                     let target =
                       Cxu_common.get_string_default
                         "targetModel" "" item
                     in
                     let where =
                       match
                         ( Cxu_common.get_string
                             "targetProviderId" item,
                           Cxu_common.get_string "targetGroupId"
                             item )
                       with
                       | Some provider, Some group ->
                           provider ^ "/" ^ group ^ ":"
                       | _ -> ""
                     in
                     Some (request ^ ">" ^ where ^ target))
               items)
      | "tieredContextRatios" ->
          String.concat ", "
            (List.filter_map
               (fun item ->
                 match
                   ( Cxu_common.get_int "minTokens" item,
                     Cxu_common.get_float "ratio" item )
                 with
                 | Some min_tokens, Some ratio ->
                     Some
                       (Printf.sprintf "%d-%s=%g" min_tokens
                          (match
                             Cxu_common.get_int "maxTokens" item
                           with
                           | Some max_tokens ->
                               string_of_int max_tokens
                           | None -> "")
                          ratio)
                 | _ -> None)
               items)
      | _ ->
          let strings =
            List.filter_map
              (function Json.String s -> Some s | _ -> None)
              items
          in
          if field = "keys" then
            String.concat ", "
              (List.map Cxu_common.mask_key strings)
          else String.concat ", " strings)
  | Some other -> Json.to_string other

let enum_options = function
  | "status" -> Some [ "enabled"; "disabled" ]
  | "kind" -> Some [ "text"; "image" ]
  | "providerKind" ->
      Some
        [
          "chatgpt"; "openai"; "responsesRelay"; "ollama";
          "lmstudio"; "bedrock";
        ]
  | "keyMode" -> Some [ "polling"; "random"; "single" ]
  | "responseProtocol" -> Some Cxu_common.protocols
  | "responseProtocolMode" -> Some [ "fixed"; "model_auto" ]
  | "authType" ->
      Some
        [
          "inherit";
          "bearer";
          "anthropic";
          "google_api_key";
          "google_query_key";
          "none";
        ]
  | "credentialMode" -> Some [ "group"; "provider" ]
  | "promptCacheRouting" -> Some [ "auto"; "enabled"; "disabled" ]
  | "channelMode" -> Some [ "fast"; "advanced" ]
  | "stationType" ->
      Some [ "third_party"; "rich"; "charity"; "official" ]
  | _ -> None

(* display translation for wizard field labels; the label
   itself stays the English apply key *)
let field_label_text = function
  | "Instance name" -> tr "settings.relay.instanceName" "Instance name"
  | "Service provider" ->
      tr "settings.relay.serviceProvider" "Service provider"
  | "Base URL" -> tr "settings.relay.baseUrl" "Base URL"
  | "API key" -> tr "settings.relay.apiKey" "API Key"
  | "Response protocol" ->
      tr "settings.relay.responseProtocol" "Response protocol"
  | "Group name" -> tr "settings.relay.groupName" "Group Name / ID"
  | "Group ratio" -> tr "settings.relay.groupRatio" "Group Ratio"
  | "Priority" -> tr "settings.relay.priority" "Priority"
  | "Weight" -> tr "settings.relay.weight" "Weight"
  | "Model mapping" ->
      tr "settings.relay.groupModelMapping" "Model mapping"
  | "Status-code mapping" ->
      tr "settings.relay.groupStatusCodeMapping"
        "Status-code mapping"
  | "Remark" -> tr "settings.relay.remark" "Remark"
  | "Channel name" -> tr "settings.relay.channelName" "Channel name"
  | "Models" -> tr "settings.relay.models" "Models"
  | other -> other

let edit_fields_panel ~title ~fields ~bools ~provider
    ~readonly ~get_json ~apply ?(describe = fun _ _ -> None)
    ?(on_applied = fun _ -> ()) () =
  let rec loop () =
    let json = get_json () in
    match json with
    | None -> Ok []
    | Some json -> (
        let options =
          List.map
            (fun field ->
              opt
                ~description:
                  (field_value_text json field
                  ^
                  match describe json field with
                  | Some note -> " · " ^ note
                  | None -> "")
                field)
            fields
          @ List.map
              (fun field ->
                opt ~category:"Read-only (derived)"
                  ~description:(field_value_text json field)
                  field)
              readonly
          @ [ opt "Done" ]
        in
        match dialog_select ~title options with
        | None -> Ok []
        | Some index
          when index >= List.length fields
               && index < List.length fields + List.length readonly
          ->
            dialog_alert
              ~title:(List.nth readonly (index - List.length fields))
              ~message:
                (field_value_text json
                   (List.nth readonly
                      (index - List.length fields))
                ^ "\n(derived, read-only)")
              ();
            loop ()
        | Some index when index >= List.length fields -> Ok []
        | Some index -> (
            let field = List.nth fields index in
            let current = field_value_text json field in
            let enum_field =
              if field = "kind" && provider then "providerKind"
              else field
            in
            let index_of value choices =
              let rec go i = function
                | [] -> None
                | choice :: rest ->
                    if choice = value then Some i
                    else go (i + 1) rest
              in
              go 0 choices
            in
            let value =
              if List.mem field bools then
                match
                  dialog_select ~title:(field_label_text field)
                    ?current:
                      (index_of current [ "true"; "false" ])
                    [ opt "true"; opt "false" ]
                with
                | Some 0 -> Some "true"
                | Some 1 -> Some "false"
                | _ -> None
              else if field = "keys" then
                (* multi-key pool: multiline, one per line *)
                let current_keys =
                  Cxu_common.get_strings "keys" json
                in
                (match
                   keys_editor ~title:"API Keys" current_keys
                 with
                 | None -> None
                 | Some keys when keys = current_keys ->
                     Some current (* marker: keep *)
                 | Some keys -> Some (String.concat "," keys))
              else
                match enum_options enum_field with
                | Some choices -> (
                    match
                      dialog_select ~title:(field_label_text field)
                        ?current:(index_of current choices)
                        (List.map opt choices)
                    with
                    | Some i -> Some (List.nth choices i)
                    | None -> None)
                | None ->
                    (* secret fields: never prefill (masked text
                       would be written back as a real key);
                       empty submit keeps the current value *)
                    dialog_prompt ~title:(field_label_text field)
                      ~secret:(field = "apiKey" || field = "keys")
                      ~description:
                        (if field = "apiKey" || field = "keys"
                         then
                           "current: " ^ current
                           ^ " (masked; empty = keep, type to                               replace)"
                         else "current: " ^ current)
                      ~value:
                        (if current = "(empty)" then ""
                         else if field = "apiKey" || field = "keys"
                         then ""
                         else current)
                      ()
                    |> Option.map (fun entered ->
                           if
                             (field = "apiKey" || field = "keys")
                             && String.trim entered = ""
                           then current (* marker: keep *)
                           else entered)
            in
            match value with
            | None -> loop ()
            | Some value
              when (field = "apiKey" || field = "keys")
                   && value = current ->
                loop ()
            | Some value ->
                (match apply field value with
                 | Ok _ -> on_applied field
                 | Error message ->
                     dialog_alert ~title:"Edit failed"
                       ~message ());
                loop ()))
  in
  loop ()

let group_fields =
  Cxu_common.group_string_fields @ Cxu_common.group_numeric_fields
  @ Cxu_common.group_bool_fields @ Cxu_common.group_list_fields
  @ [
      "modelMapping";
      "statusCodeMapping";
      "advancedModelMapping";
      "tieredContextRatios";
      "capabilities.text";
      "capabilities.imageGeneration";
      "capabilities.imageEdits";
      "image.generations";
      "image.edits";
      "image.defaultModel";
      "image.defaultProtocol";
    ]

let group_readonly_fields = [ "usedQuotaUsd"; "fetchedModels" ]

let provider_fields =
  Cxu_common.provider_string_fields
  @ Cxu_common.provider_numeric_fields
  @ Cxu_common.provider_bool_fields
  @ Cxu_common.provider_list_fields

let provider_readonly_fields =
  [ "nativeModels"; "defaultModel"; "usedQuotaUsd" ]

(* ---------- Add relay: quick create / advanced wizard ----------
   Original (SettingsDrawer new-channel dialogs): a chooser,
   Quick create (connection form, models auto-fetched), and
   Advanced setup in three steps -- 1 Connection (vendor
   directory + instance name/base URL/API key/protocol, Next
   fetches models and only advances on success), 2 Advanced
   (group name/ratio/priority/weight/model mapping/status
   mapping/remark), 3 Review (service provider, channel name,
   base URL, group, fetched model count, protocol) then
   Create relay. Esc goes back one step and every entered
   value is kept in the draft. The vendor directory is the
   configured providers merged into one list (cxu relays
   merge into the existing provider; opencode-config
   providers preset name/base/protocol) plus Custom manual
   entry, until a template exec exists to source it from. *)

type add_draft = {
  mutable target_pid : string option;
  mutable service_id : string;
  mutable service_name : string;
  mutable name : string;
  mutable base_url : string;
  mutable api_key : string;
  mutable api_keys : string list;
  mutable protocol : string;
  mutable group_name : string;
  mutable ratio : string;
  mutable priority : string;
  mutable weight : string;
  mutable model_mapping : string;
  mutable status_mapping : string;
  mutable remark : string;
  mutable models : string list;
  mutable capabilities : Json.t;
  mutable manual_models : bool;
  mutable manual_models_text : string;
}

let new_draft () =
  {
    target_pid = None;
    service_id = "openai";
    service_name = "OpenAI";
    name = "OpenAI 1";
    base_url = "https://api.openai.com/v1";
    api_key = "";
    api_keys = [];
    protocol = "openai-response";
    group_name = "default";
    ratio = "1";
    priority = "1";
    weight = "0";
    model_mapping = "";
    status_mapping = "";
    remark = "";
    models = [];
    capabilities = Json.Object [];
    manual_models = false;
    manual_models_text = "";
  }

type vendor = {
  vendor_label : string;
  vendor_category : string;
  vendor_description : string;
  vendor_target : string option;
  vendor_target_name : string option;
  vendor_service_id : string;
  vendor_service : string;
  vendor_base_url : string;
  vendor_protocol : string;
}

(* Vendor directory (web buildAdvancedRelayDirectory): exactly
   the 8 visible templates in priority order; a configured
   provider with the same serviceProvider id becomes that
   row's merge target; custom never merges. No opencode-config
   providers, no other templates. *)
let vendor_directory () =
  let store = Cxu_common.load_store () in
  let providers = Cxu_common.active_providers store in
  List.map
    (fun (id, label, kind, _api_format, base_url, _native,
          _catalog, _image) ->
      let target =
        if id = "custom" then None
        else
          List.find_opt
            (fun provider ->
              match Cxu_common.get "serviceProvider" provider with
              | Some service ->
                  let service_id =
                    Cxu_common.get_string_default "id" "" service
                  in
                  service_id = id
                  || service_id = Cxu_common.slug label
              | None -> false)
            providers
      in
      let label =
        if id = "custom" then
          tr "settings.relay.customProvider" "Custom provider"
        else label
      in
      {
        vendor_label = label;
        vendor_category = "Service providers";
        vendor_description =
          (match target with
           | Some provider ->
               "merge into "
               ^ Cxu_common.provider_id provider
               ^ " · "
               ^ Cxu_common.get_string_default "baseUrl" ""
                   provider
           | None -> id ^ if base_url = "" then "" else " · " ^ base_url);
        vendor_target =
          Option.map Cxu_common.provider_id target;
        vendor_target_name =
          Option.map
            (fun provider ->
              Cxu_common.get_string_default "name"
                (Cxu_common.provider_id provider) provider)
            target;
        vendor_service_id = id;
        vendor_service = label;
        vendor_base_url =
          (match target with
           | Some provider ->
               Cxu_common.get_string_default "baseUrl" base_url
                 provider
           | None -> base_url);
        vendor_protocol =
          (if kind = "openai" then "openai"
           else "openai-response");
      })
    Cxu_common.visible_relay_templates

let apply_vendor draft vendor =
  draft.target_pid <- vendor.vendor_target;
  draft.service_id <- vendor.vendor_service_id;
  draft.service_name <- vendor.vendor_service;
  draft.name <-
    (match vendor.vendor_target_name with
     | Some name -> name
     | None -> vendor.vendor_label ^ " 1");
  if vendor.vendor_base_url <> "" then
    draft.base_url <- vendor.vendor_base_url;
  (* never wipe a typed key, never prefill a stored key *)
  draft.protocol <- vendor.vendor_protocol;
  draft.models <- [];
  draft.capabilities <- Json.Object []

type wizard_field = {
  field_label : string;
  field_display : string;
  field_edit : unit -> string option;
}

let prompt_field ~title ?description ?placeholder ?(secret = false)
    value =
  dialog_prompt ~title:(field_label_text title) ?description
    ?placeholder ~secret ~value:(if secret then "" else value) ()

let protocol_field draft =
  {
    field_label = "Response protocol";
    field_display = draft.protocol;
    field_edit =
      (fun () ->
        let current =
          let rec go i = function
            | [] -> None
            | p :: _ when p = draft.protocol -> Some i
            | _ :: rest -> go (i + 1) rest
          in
          go 0 Cxu_common.protocols
        in
        match
          dialog_select ~title:(field_label_text "Response protocol") ?current
            (List.map
               (fun p ->
                 opt
                   ~description:
                     (match p with
                      | "openai-response" -> "OpenAI Responses"
                      | "openai" -> "OpenAI Chat Completions"
                      | "anthropic" -> "Anthropic Messages"
                      | "gemini" -> "Gemini Native"
                      | "mistral" -> "Mistral Chat (opencode)"
                      | "cohere" -> "Cohere Chat (opencode)"
                      | other -> other)
                   p)
               Cxu_common.protocols)
        with
        | Some i -> Some (List.nth Cxu_common.protocols i)
        | None -> None);
  }

(* field-list step: returns `Next / `Back (Esc or Back row);
   edits write through [apply] immediately so Esc at any
   point keeps every entered value *)
(* [fields] is a thunk rebuilt every iteration: field_display
   values (masked key, edited URL, fetched model count) must
   reflect the draft after each edit, not the snapshot from
   when the step opened. Selection stays on the edited row. *)
let wizard_step ~title ~fields ~next_label ~apply =
  let rec loop current =
    let fields = fields () in
    let options =
      List.map
        (fun field ->
          opt ~category:"Fields"
            ~description:
              (if field.field_display = "" then "(empty)"
               else field.field_display)
            (field_label_text field.field_label))
        fields
      @ [
          opt ~category:(actions_category ()) next_label;
          opt ~category:(actions_category ()) (back_label ());
        ]
    in
    match dialog_select ~title ?current options with
    | None -> `Back
    | Some i when i < List.length fields ->
        let field = List.nth fields i in
        (match field.field_edit () with
         | Some value -> apply field.field_label value
         | None -> ());
        loop (Some i)
    | Some i when i = List.length fields -> `Next
    | Some _ -> `Back
  in
  loop None

let valid_base_url url =
  String.length url > 7
  && (String.sub url 0 7 = "http://"
      || (String.length url > 8
          && String.sub url 0 8 = "https://"))

let wizard_alert title message =
  dialog_alert ~title ~message ()

let fetch_gate draft =
  if String.trim draft.name = "" then
    Error "Enter a channel name before creating or saving."
  else if not (valid_base_url (String.trim draft.base_url)) then
    Error "Enter Base URL before fetching models"
  else if String.trim draft.api_key = "" then
    Error "Enter API Key before fetching models"
  else
    let provider =
      Cxu_common.default_provider ~name:draft.name
        ~provider_name:draft.service_name
        ~base_url:(String.trim draft.base_url)
        ~api_key:(String.trim draft.api_key)
        ~protocol:draft.protocol
    in
    let group =
      Cxu_common.default_group ~name:draft.group_name
        ~protocol:draft.protocol
        ~keys:
        (match dedup_keys draft.api_keys with
         | [] -> [ String.trim draft.api_key ]
         | keys -> keys)
    in
    match
      dialog_loading ~title:"Fetch models"
        (fun () -> Cxu_common.fetch_models_full provider group)
    with
    | None -> Error "Cancelled"
    | Some (Ok (models, capabilities)) when models <> [] ->
        draft.models <- models;
        draft.capabilities <- capabilities;
        Ok ()
    | Some (Ok _) -> Error "The upstream returned no models."
    | Some (Error message) ->
        (* fetch_models_full errors already carry the
           "Failed to fetch models:" prefix *)
        Error message

let valid_mapping text =
  match Cxu_common.parse_model_mapping_text text with
  | Ok _ -> true
  | Error _ -> false

let valid_status_mapping text =
  match Cxu_common.parse_status_mapping_text text with
  | Ok _ -> true
  | Error _ -> false

let advanced_settings_error draft =
  let number text = float_of_string_opt (String.trim text) in
  if String.trim draft.group_name = "" then
    Some "Group name must not be empty"
  else
    match number draft.ratio with
    | None -> Some "Group ratio must be a number >= 0"
    | Some ratio when ratio < 0.0 ->
        Some "Group ratio must be a number >= 0"
    | Some _ -> (
        match number draft.priority with
        | Some p when p >= 0.0 && p = Float.floor p -> (
            match number draft.weight with
            | Some w when w >= 0.0 && w = Float.floor w ->
                if not (valid_mapping draft.model_mapping) then
                  Some
                    "Model mapping must be from=to pairs separated by commas"
                else if not (valid_status_mapping draft.status_mapping)
                then
                  Some
                    "Status-code mapping must be code=code pairs (200-599) separated by commas"
                else None
            | _ -> Some "Weight must be an integer >= 0")
        | _ -> Some "Priority must be an integer >= 0")

(* one in-memory transaction in Cxu_common.create_relay:
   merge preserves provider fields, group increments, one
   save + one sync; retry after failure cannot half-apply *)
let create_from_draft draft ~group_name ~ratio ~priority ~weight
    ~model_mapping ~status_mapping ~remark =
  match
    ( Cxu_common.parse_model_mapping_text model_mapping,
      Cxu_common.parse_status_mapping_text status_mapping )
  with
  | Error message, _ | _, Error message -> Error message
  | Ok model_mapping, Ok status_mapping -> (
      match
        dialog_loading ~title:"Create relay" (fun () ->
            Cxu_common.create_relay ?target_pid:draft.target_pid
          ~service_id:draft.service_id
          ~service_name:draft.service_name ~name:draft.name
          ~base_url:draft.base_url ~api_key:draft.api_key
          ~api_keys:draft.api_keys
          ~protocol:draft.protocol ~group_name ~ratio ~priority
          ~weight ~model_mapping ~status_mapping ~remark
            ~models:draft.models
            ~capabilities:draft.capabilities ())
      with
      | None -> Error "Cancelled"
      | Some (Error _ as error) -> error
      | Some (Ok (_pid, _gid, lines)) -> Ok lines)

let create_advanced draft =
  create_from_draft draft
    ~group_name:(String.trim draft.group_name)
    ~ratio:
      (Option.value
         (float_of_string_opt (String.trim draft.ratio))
         ~default:1.0)
    ~priority:
      (Option.value
         (int_of_string_opt (String.trim draft.priority))
         ~default:1)
    ~weight:
      (Option.value
         (int_of_string_opt (String.trim draft.weight))
         ~default:0)
    ~model_mapping:draft.model_mapping
    ~status_mapping:draft.status_mapping ~remark:draft.remark

let connection_fields draft =
  let merging = draft.target_pid <> None in
  [
    {
      field_label = "Instance name";
      field_display =
        draft.name ^ if merging then " (merge, read-only)" else "";
      field_edit =
        (fun () ->
          if merging then Some draft.name
          else
            prompt_field ~title:"Instance name"
              ~description:"Provider instance name"
              ~placeholder:"myrelay" draft.name);
    };
    {
      field_label = "Service provider";
      field_display = draft.service_name;
      field_edit =
        (fun () ->
          if draft.service_id = "custom" then
            prompt_field ~title:"Service provider"
              ~placeholder:"Custom provider" draft.service_name
          else Some draft.service_name);
    };
    {
      field_label = "Base URL";
      field_display = draft.base_url;
      field_edit =
        (fun () ->
          prompt_field ~title:"Base URL"
            ~placeholder:"https://relay.example/v1" draft.base_url);
    };
    {
      field_label = "API key";
      field_display =
        keys_display
          (match draft.api_keys with
           | [] ->
               if draft.api_key = "" then []
               else [ draft.api_key ]
           | keys -> keys);
      field_edit =
        (fun () ->
          (* multiline textbox, one key per line; returns
             the whole pool newline-joined for apply *)
          keys_editor ~title:"API Key"
            (match draft.api_keys with
             | [] ->
                 if draft.api_key = "" then []
                 else [ draft.api_key ]
             | keys -> keys)
          |> Option.map (String.concat "\n"));
    };
    protocol_field draft;
  ]

let apply_connection draft label value =
  let changed =
    match label with
    | "Instance name" ->
        let value = String.trim value in
        let changed = value <> draft.name in
        if draft.target_pid = None then draft.name <- value;
        changed && draft.target_pid = None
    | "Service provider" ->
        let value = String.trim value in
        let changed = value <> draft.service_name in
        if draft.service_id = "custom" then
          draft.service_name <- value;
        changed && draft.service_id = "custom"
    | "Base URL" ->
        let value = String.trim value in
        let changed = value <> draft.base_url in
        draft.base_url <- value;
        changed
    | "API key" ->
        let keys =
          dedup_keys (String.split_on_char '\n' value)
        in
        let changed = keys <> draft.api_keys in
        draft.api_keys <- keys;
        draft.api_key <-
          (match keys with first :: _ -> first | [] -> "");
        changed
    | "Response protocol" ->
        let changed = value <> draft.protocol in
        draft.protocol <- value;
        changed
    | _ -> false
  in
  if changed then begin
    draft.models <- [];
    draft.capabilities <- Json.Object []
  end

let group_fields_wizard draft =
  let text_field label value placeholder =
    {
      field_label = label;
      field_display = value;
      field_edit =
        (fun () ->
          prompt_field ~title:label ~placeholder value);
    }
  in
  [
    text_field "Group name" draft.group_name "default";
    text_field "Group ratio" draft.ratio "1";
    text_field "Priority" draft.priority "1";
    text_field "Weight" draft.weight "0";
    text_field "Model mapping" draft.model_mapping
      "from=to, from2=to2 (optional)";
    text_field "Status-code mapping" draft.status_mapping
      "429=503 (optional)";
    text_field "Remark" draft.remark "optional";
  ]

let apply_group draft label value =
  match label with
  | "Group name" -> draft.group_name <- String.trim value
  | "Group ratio" -> draft.ratio <- String.trim value
  | "Priority" -> draft.priority <- String.trim value
  | "Weight" -> draft.weight <- String.trim value
  | "Model mapping" -> draft.model_mapping <- String.trim value
  | "Status-code mapping" ->
      draft.status_mapping <- String.trim value
  | "Remark" -> draft.remark <- String.trim value
  | _ -> ()

let vendor_step ~title draft next =
  let vendors = vendor_directory () in
  match
    dialog_select ~title
      ~placeholder:(tr "settings.relay.vendorSearch" "Search providers")
      (List.map
         (fun vendor ->
           opt ~category:vendor.vendor_category
             ~description:vendor.vendor_description
             vendor.vendor_label)
         vendors
      @ [ opt ~category:(actions_category ()) (back_label ()) ])
  with
  | None -> `Back
  | Some i when i < List.length vendors ->
      apply_vendor draft (List.nth vendors i);
      next ()
  | Some _ -> `Back

let advanced_wizard draft =
  let rec vendor () =
    vendor_step
      ~title:
        (tr "settings.relay.advancedCreate" "Advanced setup"
        ^ " · "
        ^ tr "settings.relay.vendorDirectory" "Service providers")
      draft connection_step
  and connection_step () =
    match
      wizard_step
        ~title:(trv "settings.relay.advancedWizardTitle" [ ("step", "1") ] "Advanced relay setup · Step 1" ^ " · " ^ tr "settings.relay.advancedStep1" "Connection")
        ~fields:(fun () -> connection_fields draft) ~next_label:(tr "settings.relay.next" "Next")
        ~apply:(apply_connection draft)
    with
    | `Back -> vendor ()
    | `Next -> (
        match fetch_gate draft with
        | Error message ->
            wizard_alert "Advanced relay setup" message;
            connection_step ()
        | Ok () -> group_step ())
  and group_step () =
    match
      wizard_step ~title:(trv "settings.relay.advancedWizardTitle" [ ("step", "2") ] "Advanced relay setup · Step 2" ^ " · " ^ tr "settings.relay.advancedStep2" "Advanced")
        ~fields:(fun () -> group_fields_wizard draft) ~next_label:(tr "settings.relay.next" "Next")
        ~apply:(apply_group draft)
    with
    | `Back -> connection_step ()
    | `Next -> (
        match advanced_settings_error draft with
        | Some message ->
            wizard_alert "Advanced relay setup" message;
            group_step ()
        | None -> review_step ())
  and review_step () =
    let rows =
      [
        ("Service provider", draft.service_name);
        ("Channel name", draft.name);
        ("Base URL", draft.base_url);
        ("Group name", draft.group_name);
        ( "Models",
          trv "settings.relay.fetchModelsSuccess"
            [ ("count", string_of_int (List.length draft.models)) ]
            (Printf.sprintf "Fetched %d models"
               (List.length draft.models)) );
        ("Response protocol", draft.protocol);
        ("Group ratio", draft.ratio);
        ("Priority", draft.priority);
        ("Weight", draft.weight);
        ("API key", keys_display draft.api_keys);
      ]
    in
    match
      dialog_select ~title:(trv "settings.relay.advancedWizardTitle" [ ("step", "3") ] "Advanced relay setup · Step 3" ^ " · " ^ tr "settings.relay.advancedStep3" "Review")
        (List.map
           (fun (label, value) ->
             opt ~category:"Review" ~description:value
               (field_label_text label))
           rows
        @ [
            opt ~category:(actions_category ()) (tr "settings.relay.createChannel" "Create relay");
            opt ~category:(actions_category ()) (back_label ());
          ])
    with
    | None -> group_step ()
    | Some i when i = List.length rows -> (
        match create_advanced draft with
        | Ok lines ->
            dialog_alert ~title:"Relay created"
              ~message:(String.concat "\n" lines) ();
            `Done
        | Error message ->
            wizard_alert "Create relay failed" message;
            review_step ())
    | Some i when i < List.length rows -> review_step ()
    | Some _ -> group_step ()
  in
  vendor ()

let quick_create draft =
  (* signature of the last immediate fetch, so re-entering the
     same key/base does not refetch; a changed key or base
     URL fetches again right away (web quick-create pulls
     models as soon as the key lands) *)
  let last_fetch = ref "" in
  let fetch_now () =
    if
      (not draft.manual_models)
      && String.trim draft.name <> ""
      && valid_base_url (String.trim draft.base_url)
      && String.trim draft.api_key <> ""
    then begin
      let signature =
        String.trim draft.base_url ^ "\n" ^ draft.protocol ^ "\n"
        ^ String.concat "\n" (dedup_keys draft.api_keys)
      in
      if signature <> !last_fetch then begin
        last_fetch := signature;
        dialog_toast ~title:"Quick create"
          "Fetching models from upstream…";
        match fetch_gate draft with
        | Ok () ->
            dialog_alert ~title:"Models fetched"
              ~message:
                (Printf.sprintf "Fetched %d models:\n%s"
                   (List.length draft.models)
                   (String.concat "\n"
                      (List.filteri (fun i _ -> i < 20)
                         draft.models)
                   ^ if List.length draft.models > 20 then
                       Printf.sprintf "\n… and %d more"
                         (List.length draft.models - 20)
                     else ""))
              ()
        | Error message ->
            last_fetch := "";
            wizard_alert "Fetch models failed" message
      end
    end
  in
  let rec vendor () =
    vendor_step
      ~title:
        (tr "settings.relay.quickCreate" "Quick create"
        ^ " · "
        ^ tr "settings.relay.vendorDirectory" "Service providers")
      draft loop
  and loop () =
    let fields () =
      connection_fields draft
      @ [
          {
            field_label = "Models";
            field_display =
              (if draft.manual_models then
                 "manual"
               else if draft.models = [] then
                 "not fetched yet (enter API key to fetch)"
               else
                 Printf.sprintf "%d fetched: %s"
                   (List.length draft.models)
                   (String.concat ", "
                      (List.filteri (fun i _ -> i < 3) draft.models)
                   ^ if List.length draft.models > 3 then ", …"
                     else ""));
            field_edit =
              (fun () ->
                if draft.models = [] then None
                else begin
                  dialog_alert ~title:"Models"
                    ~message:(String.concat "\n" draft.models)
                    ();
                  None
                end);
          };
        ]
      @ [
          {
            field_label = "Manual models";
            field_display =
              (if draft.manual_models then "on" else "off")
              ^ if draft.manual_models_text = "" then ""
                else ": " ^ draft.manual_models_text;
            field_edit =
              (fun () ->
                match
                  dialog_select ~title:"Manual models"
                    [
                      opt ~description:"fetch models automatically"
                        "Off (auto-fetch)";
                      opt
                        ~description:
                          "type model ids instead of fetching"
                        "On (manual)";
                    ]
                with
                | Some 0 -> Some "off"
                | Some 1 -> (
                    match
                      prompt_field ~title:"Manual models"
                        ~description:
                          "comma / space / 、 separated model ids"
                        ~placeholder:"model-a, model-b"
                        draft.manual_models_text
                    with
                    | Some text -> Some ("on:" ^ text)
                    | None -> None)
                | _ -> None);
          };
        ]
    in
    match
      wizard_step ~title:(tr "settings.relay.quickCreate" "Quick create")
        ~fields
        ~next_label:(tr "settings.relay.createChannel" "Create relay")
        ~apply:(fun label value ->
          (* begin/end matters: without it the trailing else
             binds to the inner if and connection fields
             (name/base URL/API key/protocol) are never
             applied -- the key looked accepted but stayed
             empty and Create relay always failed *)
          if label = "Manual models" then begin
            if value = "off" then draft.manual_models <- false
            else if
              String.length value > 3
              && String.sub value 0 3 = "on:"
            then begin
              draft.manual_models <- true;
              draft.manual_models_text <-
                String.sub value 3 (String.length value - 3)
            end
          end
          else if label = "Models" then ()
          else begin
            apply_connection draft label value;
            if label = "API key" || label = "Base URL" then
              fetch_now ()
          end)
    with
    | `Back -> vendor ()
    | `Next ->
        if String.trim draft.name = "" then begin
          wizard_alert "Quick create"
            "Enter a channel name before creating or saving.";
          loop ()
        end
        else if not (valid_base_url (String.trim draft.base_url))
        then begin
          wizard_alert "Quick create"
            "Enter Base URL before fetching models";
          loop ()
        end
        else if String.trim draft.api_key = "" then begin
          wizard_alert "Quick create"
            "Enter API Key before fetching models";
          loop ()
        end
        else
          let ready =
            if draft.manual_models then
              let models =
                Cxu_common.parse_manual_models
                  draft.manual_models_text
              in
              if models = [] then
                Error "Enter at least one manual model"
              else begin
                draft.models <- models;
                draft.capabilities <- Json.Object [];
                Ok ()
              end
            else if draft.models <> [] then Ok ()
            else fetch_gate draft
          in
          (match ready with
           | Error message ->
               wizard_alert "Quick create failed" message;
               loop ()
           | Ok () -> (
               match
                 create_from_draft draft ~group_name:"default"
                   ~ratio:1.0 ~priority:1 ~weight:0
                   ~model_mapping:"" ~status_mapping:""
                   ~remark:""
               with
               | Ok lines ->
                   dialog_alert ~title:"Relay created"
                     ~message:(String.concat "\n" lines) ();
                   `Done
               | Error message ->
                   wizard_alert "Quick create failed" message;
                   loop ()))
  in
  vendor ()

(* chooser loop: Back from quick/advanced returns here with
   the same draft, so entered values survive mode switches *)
let replay_add () =
  let draft = new_draft () in
  let rec chooser () =
    match
      dialog_select ~title:(tr "settings.relay.newChannelModeTitle" "New relay channel")
        [
          opt ~description:(tr "settings.relay.quickCreateDescription" "Enter the essentials; models are fetched automatically and saved into the default group.")
            (tr "settings.relay.quickCreate" "Quick create");
          opt ~description:(tr "settings.relay.advancedCreateDescription" "Configure groups, mappings, catalogs, quotas, image capabilities, and fallback rules.")
            (tr "settings.relay.advancedCreate" "Advanced setup");
          opt (back_label ());
        ]
    with
    | Some 0 -> (
        match quick_create draft with
        | `Done -> Ok []
        | `Back -> chooser ())
    | Some 1 -> (
        match advanced_wizard draft with
        | `Done -> Ok []
        | `Back -> chooser ())
    | _ -> Ok []
  in
  chooser ()

(* Fetched-models toggle panel (axonhub semantics): existing
   models start unselected; applying removes selected∩existing,
   adds selected−existing, keeps unselected. Empty group starts
   all-selected. Kind-filtered; Select all = filtered set. *)
let rec fetch_models_panel pid gid =
  let store = Cxu_common.load_store () in
  match Cxu_common.find_provider store pid with
  | None -> show_result "Fetch models" (Error "no provider")
  | Some provider -> (
      match Cxu_common.find_group provider gid with
      | None -> show_result "Fetch models" (Error "no group")
      | Some group
        when Cxu_common.effective_keys provider group = []
             && Cxu_common.get_string_default "authType"
                  "inherit" group
                <> "none"
             && not (Cxu_common.is_free_group provider group) -> (
          (* no key anywhere: fetching would only surface a
             bare upstream 401. Guide to Add key first. *)
          match
            dialog_select ~title:"Fetch models · no API key"
              [
                opt
                  ~description:
                    "this group has no key and the provider \
                     has none to inherit"
                  "＋ Add key…";
                opt (back_label ());
              ]
          with
          | Some 0 -> (
              match
                prompt_required ~secret:true
                  ~title:"Add key to rotation pool"
                  ~placeholder:"sk-..." ()
              with
              | None -> Ok []
              | Some key -> (
                  match
                    show_result_async "Keys" (fun () ->
                        Cxu_common.exec_args "cxu-keys"
                          [ pid; gid; "add"; key ])
                  with
                  | Ok _ -> fetch_models_panel pid gid
                  | Error _ as error -> error))
          | _ -> Ok [])
      | Some group -> (
          match
            dialog_loading ~title:"Fetch models"
              (fun () -> Cxu_common.fetch_models_full provider group)
          with
          | None -> Ok []
          | Some (Error message) ->
              show_result "Fetch models" (Error message)
          | Some (Ok (fetched_all, capabilities)) ->
              let kind =
                Cxu_common.get_string_default "kind" "text" group
              in
              let fetched =
                Cxu_common.filter_models_for_kind kind fetched_all
              in
              let current =
                ref (Cxu_common.get_strings "models" group)
              in
              (* Empty group: fetched models are saved+synced
                 immediately (like quick-create / share import),
                 so Esc here still leaves them in /model. The
                 toggle panel below then only edits removals. *)
              (if !current = [] && fetched <> [] then
                 match
                   Cxu_common.apply_fetched_models pid gid
                     ~selected:fetched ~fetched ~capabilities
                 with
                 | Ok _ ->
                     current := fetched;
                     dialog_toast ~title:"Fetch models"
                       (Printf.sprintf
                          "%d models saved to %s/%s (in /model)"
                          (List.length fetched) pid gid)
                 | Error message ->
                     dialog_toast ~title:"Fetch models" message);
              let selected = ref [] in
              let filter = ref "" in
              let current_row = ref None in
              let filtered () =
                let needle =
                  String.lowercase_ascii (String.trim !filter)
                in
                if needle = "" then fetched
                else
                  List.filter
                    (fun model ->
                      let lower = String.lowercase_ascii model in
                      let n = String.length needle in
                      let rec go i =
                        i + n <= String.length lower
                        && (String.sub lower i n = needle
                            || go (i + 1))
                      in
                      go 0)
                    fetched
              in
              (* group models the upstream list does not
                 contain (e.g. a -thinking suffix the relay
                 does not serve) must be visible here, not
                 silently kept. Enter on such a row deletes
                 it immediately (with confirm): hiding the
                 delete behind select-then-Apply left users
                 unable to remove a nonexistent model, the
                 description truncating before the hint. *)
              let missing () =
                List.filter
                  (fun model -> not (List.mem model fetched))
                  !current
              in
              let rec loop () =
                let rows = missing () @ fetched in
                let options =
                  List.map
                    (fun model ->
                      let in_group = List.mem model !current in
                      let upstream = List.mem model fetched in
                      opt
                        ~category:
                          (if upstream then
                             tr "settings.relay.fetchedModels"
                               "Fetched models"
                           else
                             "⚠ In group, not fetched upstream")
                        ~description:
                          ((if not upstream then
                              "not in upstream list · Enter to delete"
                            else if in_group then
                              "in group · select to remove"
                            else "not in group · select to add")
                           ^ if List.mem model !selected then
                               " · selected"
                             else "")
                        ((if not upstream then "🗑 "
                          else if List.mem model !selected then
                            "✓ "
                          else "  ")
                         ^ model))
                    rows
                  @ [
                      opt ~category:(actions_category ()) (tr "settings.relay.selectAll" "Select all");
                      opt ~category:(actions_category ()) (tr "settings.relay.deselectAll" "Select none");
                      opt ~category:(actions_category ())
                        (tr "settings.relay.confirmSelection" "Apply selection" ^ Printf.sprintf " (%d)%s" (List.length !selected) (if !selected = [] then " (disabled)" else ""));
                      opt ~category:(actions_category ()) (tr "settings.cancel" "Cancel");
                    ]
                in
                let choice, typed =
                  dialog_select_full
                    ~title:(tr "settings.relay.fetchModels" "Fetch models")
                    ~placeholder:(tr "settings.relay.fetchedModelsSearch" "Search fetched models")
                    ?current:!current_row ~filter:!filter options
                in
                filter := typed;
                match choice with
                | None -> Ok []
                | Some i when i < List.length rows ->
                    current_row := Some i;
                    let model = List.nth rows i in
                    if not (List.mem model fetched) then begin
                      (* nonexistent upstream: direct delete *)
                      if
                        dialog_confirm ~danger:true
                          ~title:"Delete model"
                          ~message:
                            ("Delete " ^ model
                           ^ " from this group? It is not in \
                              the upstream model list, so chat \
                              with it will fail.")
                          ()
                      then begin
                        let result =
                          Cxu_common.apply_fetched_models pid
                            gid ~selected:[ model ] ~fetched
                            ~capabilities
                        in
                        (match result with
                         | Ok _ ->
                             current :=
                               List.filter
                                 (fun item -> item <> model)
                                 !current;
                             selected :=
                               List.filter
                                 (fun item -> item <> model)
                                 !selected;
                             current_row := None
                         | Error _ -> ());
                        ignore
                          (show_result "Fetch models" result)
                      end;
                      loop ()
                    end
                    else begin
                      selected :=
                        (if List.mem model !selected then
                           List.filter
                             (fun item -> item <> model)
                             !selected
                         else !selected @ [ model ]);
                      loop ()
                    end
                | Some i -> (
                    current_row := Some i;
                    match i - List.length rows with
                    | 0 ->
                        selected := filtered ();
                        loop ()
                    | 1 ->
                        selected := [];
                        loop ()
                    | 2 ->
                        if !selected = [] then begin
                          wizard_alert "Fetch models"
                            "Select at least one model: selected in-group models are removed, selected new models are added.";
                          loop ()
                        end
                        else
                          let result =
                            Cxu_common.apply_fetched_models pid
                              gid ~selected:!selected ~fetched
                              ~capabilities
                          in
                          let shown =
                            show_result "Fetch models" result
                          in
                          (match result with
                           | Ok _ -> maybe_auto_ban_hint pid gid
                           | Error _ -> ());
                          shown
                    | _ -> Ok [])
              in
              loop ()))

(* Response protocol picker (web group form): the first
   four are the web RelayResponseProtocol enum; mistral and
   cohere are opencode-native protocols (labelled as such)
   spoken through opencode's own provider implementation --
   sync maps protocol -> @ai-sdk package, gateway forwards
   same-protocol. Choosing one must be visible at group
   level: a claude group silently inheriting the provider's
   openai-response protocol cannot chat. *)
let protocol_label = function
  | "openai-response" -> "OpenAI Responses"
  | "openai" -> "OpenAI Chat Completions"
  | "anthropic" -> "Anthropic Messages"
  | "gemini" -> "Gemini Native"
  | "mistral" -> "Mistral Chat (opencode)"
  | "cohere" -> "Cohere Chat (opencode)"
  | other -> other

let protocol_select ~title ~current () =
  match
    dialog_select ~title
      (List.map
         (fun protocol ->
           opt
             ~description:
               (protocol
               ^ (if protocol = current then " · current"
                  else ""))
             (protocol_label protocol))
         Cxu_common.protocols)
  with
  | None -> None
  | Some i -> Some (List.nth Cxu_common.protocols i)

let replay_group_menu provider group =
  let pid = Cxu_common.provider_id provider in
  (* ref: rename moves the group id; the panel must follow *)
  let gid = ref (Cxu_common.group_id group) in
  let rec loop () =
    (* refresh each round: edits must show without re-entering *)
    let store = Cxu_common.load_store () in
    let provider, group =
      match Cxu_common.find_provider store pid with
      | Some provider ->
          ( provider,
            Option.value (Cxu_common.find_group provider !gid)
              ~default:group )
      | None -> (provider, group)
    in
    let models = Cxu_common.get_strings "models" group in
    let keys = Cxu_common.get_strings "keys" group in
    let key_note =
      if keys <> [] then
        String.concat ", " (List.map Cxu_common.mask_key keys)
      else if Cxu_common.effective_keys provider group <> []
      then "inherits provider key · Add key for its own"
      else "no key · Add key first"
    in
    let base_note =
      match Cxu_common.get_string "baseUrl" group with
      | Some url when url <> "" -> "baseUrl override: " ^ url
      | _ ->
          "baseUrl inherits provider: "
          ^ Cxu_common.get_string_default "baseUrl" "" provider
    in
    match
      dialog_select
        ~title:
          (Printf.sprintf "Group %s / %s%s" pid !gid
             (group_disabled_note group))
        [
          opt
            ~description:
              (let fetched =
                 Cxu_common.get_strings "fetchedModels" group
               in
               let missing =
                 if fetched = [] then []
                 else
                   List.filter
                     (fun model ->
                       not (List.mem model fetched))
                     models
               in
               (if missing = [] then ""
                else
                  "⚠ not fetched upstream: "
                  ^ String.concat ", " missing ^ " · ")
               ^ Printf.sprintf "%d models: %s"
                   (List.length models)
                   (String.concat ", " models))
            (tr "settings.relay.models" "Models");
          opt
            ~description:
              (Cxu_common.group_protocol group
              ^ " · syncs as "
              ^ Cxu_common.npm_of_protocol
                  (Cxu_common.group_protocol group))
            (tr "settings.relay.responseProtocol"
               "Response protocol");
          opt
            ~description:
              (Cxu_common.get_string_default "status"
                 "enabled" group
              ^ group_disabled_note group)
            "Status";
          opt
            ~description:
              (if models = [] then
                 "no models yet · fetch models first"
               else
                 Printf.sprintf "%d models" (List.length models))
            "Use model";
          opt
            ~description:
              (if
                 Cxu_common.get_bool
                   "claudeCodeHeadersEnabled" group
                 = Some true
               then "on · claude-cli headers"
               else "off")
            "Simulate Claude Code";
          opt
            ~description:
              (match
                 Cxu_common.get_string "endpointPathOverride"
                   group
               with
               | Some path when String.trim path <> "" -> path
               | _ ->
                   "empty · group protocol default path")
            "Endpoint path override";
          opt
            ~description:
              (match Cxu_common.get_int "contextWindow" group with
               | Some value when value >= 1024 ->
                   string_of_int value
               | _ -> "empty/0 · model default")
            (tr "settings.relay.groupContextWindow"
               "Context window");
          opt
            ~description:
              (Printf.sprintf "%d keys · mode %s%s"
                 (List.length keys)
                 (Cxu_common.get_string_default "keyMode" "polling"
                    group)
                 (" · " ^ key_note))
            "Key rotation pool";
          opt (tr "settings.relay.fetchModels" "Fetch models");
          opt
            ~description:(base_note ^ " · incl. name")
            "Edit group fields";
          (* rename was only reachable one level down inside
             Edit group fields -- too hidden; surface it here,
             same cxu-group-set name= path underneath *)
          opt
            ~description:
              (Cxu_common.get_string_default "name" !gid group)
            "Rename group";
          opt (tr "settings.relay.groupModelMapping" "Model mapping");
          opt (tr "settings.relay.commandBlacklist" "Dangerous command blacklist");
          opt "Test channel";
          opt
            ~description:
              "codex/claude/agy/pi/meta/grok/mini/… on/off/status"
            "Export to client…";
          opt "Clone group";
          opt (trv "settings.relay.deleteGroup" [ ("name", !gid) ] "Remove group");
          opt (back_label ());
        ]
    with
    | None | Some 17 -> Ok []
    | Some 1 -> (
        (* protocol: set + sync (cxu-group-set syncs, host
           hot-loads the new npm entry) + fetch to validate
           against the group's effective baseUrl/key *)
        match
          protocol_select
            ~title:"Response protocol"
            ~current:(Cxu_common.group_protocol group) ()
        with
        | None -> loop ()
        | Some protocol
          when protocol = Cxu_common.group_protocol group ->
            loop ()
        | Some protocol -> (
            match
              dialog_loading ~title:"Response protocol"
                (fun () ->
                  Cxu_common.exec_args "cxu-group-set"
                    [ pid; !gid;
                      "responseProtocol=" ^ protocol ])
            with
            | Some (Ok lines) ->
                ignore
                  (show_result "Response protocol" (Ok lines));
                ignore (fetch_models_panel pid !gid);
                loop ()
            | Some (Error _ as error) ->
                ignore
                  (show_result "Response protocol" error);
                loop ()
            | None -> loop ()))
    | Some 2 -> (
        match
          dialog_select ~title:"Status"
            [ opt ~description:"group serves requests" "enabled";
              opt ~description:"group refuses requests" "disabled" ]
        with
        | None -> loop ()
        | Some i ->
            show_result_async "Status"
              (fun () ->
                Cxu_common.exec_args "cxu-group-set"
                  [ pid; !gid;
                    "status="
                    ^ (if i = 0 then "enabled" else "disabled") ])
            |> ignore;
            loop ())
    | Some 3 -> (
        if models = [] then begin
          dialog_alert ~title:"Use model"
            ~message:
              "No models in this group yet. Fetch models first."
            ();
          loop ()
        end
        else
          match
            dialog_select ~title:"Use model"
              (List.map
                 (fun model ->
                   opt
                     ~description:
                       (protocol_label
                          (Cxu_common.group_protocol group))
                     model)
                 models)
          with
          | None -> loop ()
          | Some i -> (
              let model = List.nth models i in
              match
                dialog_loading ~title:"Active model" (fun () ->
                    Cxu_common.exec_args "cxu-use"
                      [ pid; !gid; model ])
              with
              | Some result ->
                  ignore (show_result "Active model" result);
                  (match result with
                   | Ok _ ->
                       pending_model_request :=
                         Some
                           (Cxu_common.entry_id provider group
                           ^ "/" ^ model)
                   | Error _ -> ());
                  loop ()
              | None -> loop ()))
    | Some 4 ->
        let enabled =
          Cxu_common.get_bool "claudeCodeHeadersEnabled" group
          = Some true
        in
        show_result_async "Simulate Claude Code"
          (fun () ->
            Cxu_common.exec_args "cxu-group-set"
              [ pid; !gid;
                "claudeCodeHeadersEnabled="
                ^ (if enabled then "false" else "true") ])
        |> ignore;
        loop ()
    | Some 5 -> (
        match
          dialog_prompt ~title:"Endpoint path override"
            ~description:
              "Used only by this group. Empty = fall back to                the group protocol default path."
            ~value:
              (Cxu_common.get_string_default
                 "endpointPathOverride" "" group)
            ~placeholder:"/v1/messages" ()
          |> Option.map String.trim
        with
        | None -> loop ()
        | Some path ->
            show_result_async "Endpoint path override"
              (fun () ->
                Cxu_common.exec_args "cxu-group-set"
                  [ pid; !gid;
                    "endpointPathOverride=" ^ path ])
            |> ignore;
            loop ())
    | Some 6 -> (
        (* cxu original group contextWindow: empty/0 (or
           <1024, dropped on save) = model default; sync
           writes limit.context so /model and the compaction
           ceiling follow *)
        match
          dialog_prompt
            ~title:
              (tr "settings.relay.groupContextWindow"
                 "Context window")
            ~description:
              "Leave empty or use 0 for the model default;                for example, use 200000 for NVIDIA."
            ~value:
              (match
                 Cxu_common.get_int "contextWindow" group
               with
               | Some value when value >= 1024 ->
                   string_of_int value
               | _ -> "")
            ~placeholder:"258000" ()
          |> Option.map String.trim
        with
        | None -> loop ()
        | Some value -> (
            match
              if value = "" then Some 0
              else int_of_string_opt value
            with
            | Some n when n >= 0 ->
                show_result_async "Context window"
                  (fun () ->
                    Cxu_common.exec_args "cxu-group-set"
                      [ pid; !gid;
                        "contextWindow=" ^ string_of_int n ])
                |> ignore;
                loop ()
            | _ ->
                dialog_alert ~title:"Context window"
                  ~message:
                    "Enter a whole number of tokens, or empty/0                      for the model default."
                  ();
                loop ()))
    | Some 0 -> (
        match
          dialog_select ~title:(tr "settings.relay.models" "Models")
            (List.map opt models
            @ [ opt "＋ Add model…"; opt (back_label ()) ])
        with
        | None -> loop ()
        | Some i when i < List.length models ->
            if
              dialog_confirm ~title:"Remove model"
                ~message:("Remove " ^ List.nth models i ^ "?")
                ()
            then
              show_result_async "Models"
                (fun () -> (Cxu_common.exec_args "cxu-models"
                   [ pid; !gid; "remove"; List.nth models i ]))
              |> ignore;
            loop ()
        | Some i when i = List.length models -> (
            match
              prompt_required ~title:"Add model"
                ~placeholder:"model-id" ()
            with
            | None -> loop ()
            | Some model ->
                show_result_async "Models"
                  (fun () -> (Cxu_common.exec_args "cxu-models"
                     [ pid; !gid; "add"; model ]))
                |> ignore;
                loop ())
        | Some _ -> loop ())
    | Some 7 -> (
        (* key rotation pool: list (masked), add, remove,
           clear, rotate preview, test each, keyMode.
           Single key = no rotation (pick_key). *)
        let key_options =
          List.mapi
            (fun i key ->
              opt ~category:"Keys"
                ~description:(string_of_int (i + 1))
(Cxu_common.mask_key key))
            keys
        in
        match
          dialog_select
            ~title:
              (Printf.sprintf "Key rotation pool · %s · %d keys"
                 (Cxu_common.get_string_default "keyMode"
                    "polling" group)
                 (List.length keys))
            (key_options
            @ [ opt ~category:(actions_category ()) "Add key…";
                opt ~category:(actions_category ()) (tr "settings.relay.groupKeyMode" "Key mode" ^ "…");
                opt ~category:(actions_category ()) "Next key (rotate)";
                opt ~category:(actions_category ()) "Test all keys";
                opt ~category:(actions_category ()) "Clear pool";
                opt ~category:(actions_category ()) (back_label ()) ])
        with
        | Some i when i < List.length keys -> (
            (* key row opens a submenu; removal is an explicit
               menu choice plus danger confirm, never one
               accidental Enter on the row *)
            match
              dialog_select
                ~title:(Cxu_common.mask_key (List.nth keys i))
                [ opt "Remove key…"; opt (back_label ()) ]
            with
            | Some 0 ->
                if
                  dialog_confirm ~danger:true ~title:"Remove key"
                    ~message:
                      ("Remove "
                      ^ Cxu_common.mask_key (List.nth keys i)
                      ^ " from the pool?")
                    ()
                then
                  show_result_async "Keys"
                    (fun () -> (Cxu_common.exec_args "cxu-keys"
                       [ pid; !gid; "remove";
                         string_of_int (i + 1) ]))
                  |> ignore;
                loop ()
            | _ -> loop ())
        | Some i -> (
            match i - List.length keys with
            | 0 -> (
                match
                  keys_editor
                    ~title:"Add keys to rotation pool" []
                with
                | None | Some [] -> loop ()
                | Some new_keys -> (
                    match
                      dialog_loading ~title:"Keys" (fun () ->
                          Cxu_common.exec_args "cxu-keys"
                            ([ pid; !gid; "add" ] @ new_keys))
                    with
                    | Some result ->
                        ignore (show_result "Keys" result);
                        (match result with
                         | Ok _ -> maybe_auto_ban_hint pid !gid
                         | Error _ -> ());
                        loop ()
                    | None ->
                        dialog_toast ~title:"Keys"
                          (tr "settings.cancel" "Cancelled");
                        loop ()))
            | 1 -> (
                match
                  dialog_select ~title:(tr "settings.relay.groupKeyMode" "Key mode")
                    [ opt ~description:"rotate per request"
                        (tr "settings.relay.groupKeyModePolling" "Polling");
                      opt ~description:"random per request"
                        (tr "settings.relay.groupKeyModeRandom" "Random");
                      opt ~description:"first key only" (tr "settings.relay.groupKeyModeSingle" "Single key") ]
                with
                | None -> loop ()
                | Some mode ->
                    show_result_async "Key mode"
                      (fun () -> (Cxu_common.exec_args "cxu-group-set"
                         [
                           pid;
                           !gid;
                           "keyMode="
                           ^ [| "polling"; "random"; "single" |].(mode);
                         ]))
                    |> ignore;
                    loop ())
            | 2 ->
                show_result_async "Next key"
                  (fun () -> (Cxu_common.exec_args "cxu-keys" [ pid; !gid; "rotate" ]))
                |> ignore;
                loop ()
            | 3 ->
                show_result_async "Test keys"
                  (fun () -> (Cxu_common.exec_args "cxu-keys" [ pid; !gid; "test" ]))
                |> ignore;
                loop ()
            | 4 ->
                if
                  dialog_confirm ~title:"Clear key pool"
                    ~message:"Remove all keys from this group?"
                    ()
                then
                  show_result_async "Keys"
                    (fun () -> (Cxu_common.exec_args "cxu-keys" [ pid; !gid; "clear" ]))
                  |> ignore;
                loop ()
            | _ -> loop ())
        | None -> loop ())
    | Some 8 ->
        ignore (fetch_models_panel pid !gid);
        loop ()
    | Some 9 ->
        ignore
          (edit_fields_panel ~provider:false
             ~title:(Printf.sprintf "Edit group %s / %s" pid !gid)
             ~fields:group_fields
             ~readonly:group_readonly_fields
             ~bools:
               (Cxu_common.group_bool_fields
               @ [
                   "capabilities.text";
                   "capabilities.imageGeneration";
                   "capabilities.imageEdits";
                   "image.generations";
                   "image.edits";
                 ])
             ~get_json:(fun () ->
               let store = Cxu_common.load_store () in
               match Cxu_common.find_provider store pid with
               | None -> None
               | Some provider ->
                   Cxu_common.find_group provider !gid)
             ~apply:(fun field value ->
               let result =
                 Cxu_common.exec_args "cxu-group-set"
                   [ pid; !gid; field ^ "=" ^ value ]
               in
               (* rename via the fields form moves the id too;
                  follow it so this panel keeps editing the
                  same group *)
               (match result with
                | Ok _ when field = "name" ->
                    gid :=
                      Cxu_common.slug (String.trim value)
                | _ -> ());
               result)
             ~describe:(fun group field ->
               (* per-group independent settings: unset
                  inherits the provider, set overrides it *)
               match field with
               | "baseUrl" -> (
                   match Cxu_common.get_string "baseUrl" group with
                   | Some url when url <> "" ->
                       Some "override (group)"
                   | _ ->
                       Some
                         ("inherits provider: "
                         ^ Cxu_common.get_string_default
                             "baseUrl" "" provider))
               | "keys" ->
                   if Cxu_common.get_strings "keys" group <> []
                   then Some "own key pool (group)"
                   else if
                     Cxu_common.effective_keys provider group
                     <> []
                   then Some "inherits provider key"
                   else Some "no key · add one"
               | "credentialMode" ->
                   Some
                     (if
                        Cxu_common.get_string_default
                          "credentialMode" "group" group
                        = "provider"
                      then "uses provider key"
                      else "uses group key pool")
               | "responseProtocol" -> Some "group protocol"
               | "status" -> (
                   match group_ban_reason group with
                   | Some reason ->
                       Some
                         (trv "cxu.relay.autoBanStatusNote"
                            [ ("reason", reason) ]
                            ("disabled by auto-ban (" ^ reason
                           ^ "); set Status to enabled after \
                              fixing the key"))
                   | None -> None)
               | _ -> None)
             ~on_applied:(fun field ->
               (* baseUrl/key edits validate right away *)
               if
                 List.mem field
                   [ "baseUrl"; "keys"; "credentialMode";
                     "responseProtocol"; "endpointPathOverride" ]
               then ignore (fetch_models_panel pid !gid))
             ());
        loop ()
    | Some 10 -> (
        (* Rename group: first-level row, reuses the Edit
           group fields name= logic (cxu-group-set) *)
        match
          prompt_required ~title:"Rename group"
            ~description:
              "New group name; the synced provider id and /model entry follow, the old entry is removed"
            ~value:
              (Cxu_common.get_string_default "name" !gid group)
            ()
        with
        | None -> loop ()
        | Some new_name
          when new_name
               = Cxu_common.get_string_default "name" !gid
                   group ->
            loop ()
        | Some new_name -> (
            match
              dialog_loading ~title:"Rename group" (fun () ->
                  Cxu_common.exec_args "cxu-group-set"
                    [ pid; !gid; "name=" ^ new_name ])
            with
            | Some (Ok _ as result) ->
                gid := Cxu_common.slug new_name;
                ignore (show_result "Rename group" result);
                loop ()
            | Some (Error _ as result) ->
                ignore (show_result "Rename group" result);
                loop ()
            | None -> loop ()))
    | Some 11 -> (
        (* model mapping: from -> to rules, panel list/add/remove *)
        let rules =
          match Cxu_common.get "modelMapping" group with
          | Some (Json.Array items) ->
              List.filter_map
                (fun item ->
                  match
                    ( Cxu_common.get_string "from" item,
                      Cxu_common.get_string "to" item )
                  with
                  | Some from_, Some to_ -> Some (from_, to_)
                  | _ -> None)
                items
          | _ -> []
        in
        let save rules =
          Cxu_common.set_group_field_json pid !gid "modelMapping"
            (Cxu_common.model_mapping_json rules)
        in
        match
          dialog_select ~title:(tr "settings.relay.groupModelMapping" "Model mapping")
            (List.map
               (fun (a, b) ->
                 opt ~description:("→ " ^ b) a)
               rules
            @ [ opt "＋ Add mapping…"; opt (back_label ()) ])
        with
        | Some i when i < List.length rules ->
            if
              dialog_confirm ~title:"Remove mapping"
                ~message:
                  (let a, b = List.nth rules i in
                   a ^ " → " ^ b ^ "?")
                ()
            then
              show_result_async "Model mapping"
                (fun () -> (save
                   (List.filteri (fun j _ -> j <> i) rules)))
              |> ignore;
            loop ()
        | Some i when i = List.length rules -> (
            match
              prompt_required ~title:"Mapping from (shown model)"
                ()
            with
            | None -> loop ()
            | Some from_ -> (
                match
                  prompt_required
                    ~title:"Mapping to (upstream model)" ()
                with
                | None -> loop ()
                | Some to_ ->
                    show_result_async "Model mapping"
                      (fun () -> (save (rules @ [ (from_, to_) ])))
                    |> ignore;
                    loop ()))
        | _ -> loop ())
    | Some 12 -> (
        match
          dialog_select ~title:(tr "settings.relay.commandBlacklist" "Dangerous command blacklist")
            [ opt "Rules"; opt "Check a command…"; opt (back_label ()) ]
        with
        | Some 0 ->
            show_result_async "Blacklist rules"
              (fun () -> (Cxu_common.exec_args "cxu-blacklist" [ pid; !gid; "rules" ]))
            |> ignore;
            loop ()
        | Some 1 -> (
            match
              prompt_required ~title:"Check command" ()
            with
            | None -> loop ()
            | Some command ->
                show_result_async "Blacklist check"
                  (fun () -> (Cxu_common.exec_args "cxu-blacklist"
                     [ pid; !gid; "check"; command ]))
                |> ignore;
                loop ())
        | _ -> loop ())
    | Some 13 ->
        show_result_async "Test channel"
          (fun () -> (Cxu_common.exec_args "cxu-test" [ pid; !gid ]))
        |> ignore;
        loop ()
    | Some 14 -> (
        (* export this group to an external CLI: preview the
           exact config write (token masked), confirm, then
           on; off restores the pre-on backup *)
        match
          dialog_select ~title:"Export to client"
            (List.map
               (fun (client : Cxu_common.relay_client) ->
                 opt ~description:client.rc_note
                   (client.rc_icon ^ " " ^ client.rc_label
                  ^ "  /cxu-relay-" ^ client.rc_id))
               Cxu_common.relay_clients
            @ [ opt (back_label ()) ])
        with
        | Some i when i < List.length Cxu_common.relay_clients -> (
            let client = List.nth Cxu_common.relay_clients i in
            match
              dialog_select
                ~title:
                  (client.rc_icon ^ " " ^ client.rc_label
                 ^ " · " ^ pid ^ "/" ^ !gid)
                [ opt ~description:"preview snippet, then write"
                    "Preview + turn on";
                  opt ~description:"restore original config"
                    "Turn off";
                  opt "Status"; opt (back_label ()) ]
            with
            | Some 0 -> (
                match
                  dialog_loading ~title:"Export preview"
                    (fun () ->
                      Cxu_common.exec_args "cxu-relay-client"
                        [ client.rc_id; "preview"; pid; !gid ])
                with
                | Some (Ok lines) ->
                    if
                      dialog_confirm ~danger:false
                        ~title:
                          ("Write " ^ client.rc_label ^ " config?")
                        ~message:(String.concat "\n" lines)
                        ~confirm_label:"Write" ()
                    then
                      show_result_async "Export to client"
                        (fun () ->
                          Cxu_common.exec_args "cxu-relay-client"
                            [ client.rc_id; "on"; pid; !gid ])
                      |> ignore;
                    loop ()
                | Some (Error _ as error) ->
                    ignore (show_result "Export preview" error);
                    loop ()
                | None -> loop ())
            | Some 1 ->
                show_result_async "Export to client"
                  (fun () ->
                    Cxu_common.exec_args "cxu-relay-client"
                      [ client.rc_id; "off" ])
                |> ignore;
                loop ()
            | Some 2 ->
                show_result_async "Export to client"
                  (fun () ->
                    Cxu_common.exec_args "cxu-relay-client"
                      [ client.rc_id; "status" ])
                |> ignore;
                loop ()
            | _ -> loop ())
        | _ -> loop ())
    | Some 15 -> (
        match
          prompt_required ~title:"Clone group as"
            ~placeholder:(!gid ^ "-copy") ()
        with
        | None -> loop ()
        | Some new_name ->
            show_result_async "Clone group"
              (fun () -> (Cxu_common.exec_args "cxu-group-clone"
                 [ pid; !gid; new_name ]))
            |> ignore;
            loop ())
    | Some 16 ->
        if
          dialog_confirm ~title:"Remove group"
            ~message:(Printf.sprintf "Remove %s / %s?" pid !gid)
            ()
        then
          show_result_async "Remove group"
            (fun () -> (Cxu_common.exec_args "cxu-group-remove" [ pid; !gid ]))
        else loop ()
    | Some _ -> loop ()
  in
  loop ()

(* Unified edit form for an existing relay: the fields a
   user expects to modify after creation (name / Base URL /
   API key / protocol / enabled) in one place, instead of
   hunting raw provider vs group field lists. Protocol and
   status apply to every group; name/URL/key are provider
   fields (key propagates to mirrored single-key pools in
   cxu-set). URL/key edits fetch models right away with a
   loading toast, like quick create's fetch-on-key. Saving
   syncs to opencode config, hot-loaded by the host. *)
let edit_relay_panel pid =
  let fetch_models () =
    show_result_async "Fetch models" (fun () ->
        Cxu_common.exec_args "cxu-fetch" [ pid ])
    |> ignore
  in
  let rec loop () =
    let store = Cxu_common.load_store () in
    match Cxu_common.find_provider store pid with
    | None -> Ok []
    | Some provider ->
        let groups = Cxu_common.groups_of provider in
        let protocol =
          match groups with
          | first :: _ ->
              Cxu_common.get_string_default "responseProtocol"
                "openai-response" first
          | [] -> "openai-response"
        in
        let enabled =
          List.exists
            (fun group ->
              Cxu_common.get_string_default "status" "enabled"
                group
              = "enabled")
            groups
        in
        let model_count =
          List.fold_left
            (fun acc group ->
              acc
              + List.length
                  (Cxu_common.get_strings "models" group))
            0 groups
        in
        let api_key =
          Cxu_common.get_string_default "apiKey" "" provider
        in
        (match
           dialog_select
             ~title:
               ("Edit relay "
               ^ Cxu_common.get_string_default "name" pid
                   provider)
             [
               opt
                 ~description:
                   (Cxu_common.get_string_default "name" ""
                      provider)
                 "Name";
               opt
                 ~description:
                   (Cxu_common.get_string_default "baseUrl" ""
                      provider)
                 "Base URL";
               opt
                 ~description:
                   (let pool =
                      match groups with
                      | first :: _ ->
                          Cxu_common.get_strings "keys" first
                      | [] -> []
                    in
                    match
                      keys_display
                        (if pool <> [] then pool
                         else if api_key = "" then []
                         else [ api_key ])
                    with
                    | "" -> "(empty)"
                    | text -> text)
                 "API key";
               opt ~description:protocol "Protocol";
               opt
                 ~description:
                   (if enabled then "enabled" else "disabled")
                 "Status";
               opt
                 ~description:
                   (Printf.sprintf "%d models" model_count)
                 "Fetch models";
               opt "Done";
             ]
         with
         | None | Some 6 -> Ok []
         | Some 0 -> (
             match
               prompt_required ~title:"Name"
                 ~value:
                   (Cxu_common.get_string_default "name" ""
                      provider)
                 ()
             with
             | None -> loop ()
             | Some name ->
                 show_result "Edit relay"
                   (Cxu_common.exec_args "cxu-set"
                      [ pid; "name=" ^ name ])
                 |> ignore;
                 loop ())
         | Some 1 -> (
             match
               prompt_required ~title:"Base URL"
                 ~value:
                   (Cxu_common.get_string_default "baseUrl" ""
                      provider)
                 ()
             with
             | None -> loop ()
             | Some url ->
                 (match
                    Cxu_common.exec_args "cxu-set"
                      [ pid; "baseUrl=" ^ url ]
                  with
                  | Ok _ -> fetch_models ()
                  | Error message ->
                      dialog_alert ~title:"Edit failed"
                        ~message ());
                 loop ())
         | Some 2 -> (
             (* multi-key multiline, one key per line.
                First key becomes the provider key; the pool
                is written to groups that mirror the provider
                key (empty pool or the old single key), groups
                with their own pool keep it. *)
             let pool =
               match groups with
               | first :: _ ->
                   Cxu_common.get_strings "keys" first
               | [] -> []
             in
             let initial =
               if pool <> [] then pool
               else if api_key = "" then []
               else [ api_key ]
             in
             match keys_editor ~title:"API Key" initial with
             | None -> loop ()
             | Some [] ->
                 dialog_alert ~title:"API Key"
                   ~message:
                     "Keep at least one key, or clear the pool in the group Key rotation pool."
                   ();
                 loop ()
             | Some (first :: _ as keys) ->
                 (match
                    Cxu_common.exec_args "cxu-set"
                      [ pid; "apiKey=" ^ first ]
                  with
                  | Error message ->
                      dialog_alert ~title:"Edit failed"
                        ~message ()
                  | Ok _ ->
                      List.iter
                        (fun group ->
                          let own =
                            Cxu_common.get_strings "keys" group
                          in
                          if own = [] || own = [ api_key ]
                             || own = initial
                          then
                            ignore
                              (Cxu_common.exec_args
                                 "cxu-group-set"
                                 [
                                   pid;
                                   Cxu_common.group_id group;
                                   "keys="
                                   ^ String.concat "," keys;
                                 ]))
                        groups;
                      fetch_models ());
                 loop ())
         | Some 3 -> (
             match
               dialog_select ~title:"Protocol"
                 (List.map opt Cxu_common.protocols)
             with
             | None -> loop ()
             | Some i ->
                 let chosen = List.nth Cxu_common.protocols i in
                 List.iter
                   (fun group ->
                     show_result "Edit relay"
                       (Cxu_common.exec_args "cxu-group-set"
                          [
                            pid;
                            Cxu_common.group_id group;
                            "responseProtocol=" ^ chosen;
                          ])
                     |> ignore)
                   groups;
                 loop ())
         | Some 4 -> (
             match
               dialog_select ~title:"Status"
                 [ opt "enabled"; opt "disabled" ]
             with
             | None -> loop ()
             | Some i ->
                 let chosen =
                   if i = 0 then "enabled" else "disabled"
                 in
                 List.iter
                   (fun group ->
                     show_result "Edit relay"
                       (Cxu_common.exec_args "cxu-group-set"
                          [
                            pid;
                            Cxu_common.group_id group;
                            "status=" ^ chosen;
                          ])
                     |> ignore)
                   groups;
                 loop ())
         | Some _ ->
             fetch_models ();
             loop ())
  in
  loop ()


(* ---------- relay share (web 分享中转站): password-encrypted
   cxu-niumao- text, same format on desktop/phone/web ---------- *)

let share_export_panel provider =
  let pid = Cxu_common.provider_id provider in
  match
    prompt_required ~title:"分享中转站 · 分享密码" ~secret:true
      ~description:
        "分享内容包含密钥，请仅发送给可信用户。 (contains API keys; trusted recipients only)"
      ()
  with
  | None -> Ok []
  | Some password -> (
      match
        prompt_required ~title:"分享中转站 · 确认密码" ~secret:true ()
      with
      | None -> Ok []
      | Some confirm when confirm <> password ->
          dialog_alert ~title:"分享中转站"
            ~message:"两次输入的分享密码不一致" ();
          Ok []
      | Some _ -> (
          match
            dialog_loading ~title:"生成分享内容" (fun () ->
                let store = Cxu_common.load_store () in
                match Cxu_common.find_provider store pid with
                | None -> Error ("relay not found: " ^ pid)
                | Some fresh ->
                    Cxu_share_common.encrypt_share ~provider:fresh
                      ~password)
          with
          | None ->
              dialog_toast ~title:"分享中转站" "Cancelled";
              Ok []
          | Some (Error message) ->
              dialog_alert ~title:"生成分享内容失败" ~message ();
              Ok []
          | Some (Ok text) ->
              (* alert message wraps the long share text (a
                 prompt field truncates it); import strips
                 whitespace, so copying across wrapped lines
                 still imports *)
              (* select list scrolls: every 48-char chunk is a
                 visible row (alert truncates long messages);
                 also saved to a file for easy sending *)
              let chunks =
                let rec go i acc =
                  if i >= String.length text then List.rev acc
                  else
                    go (i + 48)
                      (String.sub text i
                         (min 48 (String.length text - i))
                       :: acc)
                in
                go 0 []
              in
              let path =
                Filename.concat (Cxu_common.config_dir ())
                  ("cxu-share-" ^ pid ^ ".txt")
              in
              (try
                 let oc = open_out path in
                 output_string oc (text ^ "\n");
                 close_out oc
               with _ -> ());
              ignore
                (dialog_select
                   ~title:
                     ("分享内容 (复制全部行, 已存 " ^ path ^ ")")
                   (List.map
                      (fun chunk ->
                        opt
                          ~description:
                            "对方粘贴到输入框或 /cxu-share <串> 密码导入"
                          chunk)
                      chunks));
              Ok []))

let share_import_text text =
  match Cxu_share_common.validate_format text with
  | Error message ->
      dialog_alert ~title:"导入分享中转站" ~message ();
      Ok []
  | Ok _ -> (
      match
        prompt_required ~title:"导入分享中转站 · 分享密码"
          ~secret:true
          ~description:"输入分享者设置的密码" ()
      with
      | None -> Ok []
      | Some password -> (
          match
            dialog_loading ~title:"导入分享中转站" (fun () ->
                Cxu_share_common.decrypt_share ~text ~password)
          with
          | None ->
              dialog_toast ~title:"导入分享中转站" "Cancelled";
              Ok []
          | Some (Error message) ->
              dialog_alert ~title:"导入分享中转站失败" ~message ();
              Ok []
          | Some (Ok provider) ->
              let pid = Cxu_common.provider_id provider in
              let existing =
                Cxu_common.find_provider
                  (Cxu_common.load_store ()) pid
              in
              (* same relay/group already present: ask overwrite
                 or skip (user order), copy as third option *)
              let mode =
                match existing with
                | None -> Some `Add
                | Some old ->
                    let old_groups =
                      List.map Cxu_common.group_id
                        (Cxu_common.groups_of old)
                    in
                    let new_groups =
                      List.map Cxu_common.group_id
                        (Cxu_common.groups_of provider)
                    in
                    (match
                       dialog_select
                         ~title:
                           ("已存在中转站 " ^ pid ^ ", 如何导入?")
                         [
                           opt
                             ~description:
                               ("覆盖已有 (分组: "
                                ^ String.concat ", " old_groups
                                ^ " -> "
                                ^ String.concat ", " new_groups
                                ^ ")")
                             "覆盖已有";
                           opt ~description:"不导入, 保留现有"
                             "跳过";
                           opt
                             ~description:
                               "作为副本导入 (id 加 -shared 后缀)"
                             "作为副本导入";
                         ]
                     with
                     | Some 0 -> Some `Overwrite
                     | Some 1 -> Some `Skip
                     | Some 2 -> Some `Copy
                     | _ -> None)
              in
              (match mode with
               | None -> Ok []
               | Some `Skip ->
                   dialog_toast ~title:"导入分享中转站"
                     ("已跳过 " ^ pid);
                   Ok []
               | Some mode ->
                   let imported = ref "" in
                   Cxu_common.update_store (fun store ->
                       let providers =
                         Cxu_common.providers_of store
                       in
                       let provider =
                         match mode with
                         | `Copy ->
                             let suffix =
                               Printf.sprintf "%x"
                                 (Cxu_common.now_ms ())
                             in
                             provider
                             |> Cxu_common.set_field "id"
                                  (Json.String
                                     (pid ^ "-shared-" ^ suffix))
                             |> Cxu_common.set_field "name"
                                  (Json.String
                                     (Cxu_common
                                      .get_string_default "name"
                                        pid provider
                                      ^ "（分享）"))
                         | _ -> provider
                       in
                       let provider =
                         Cxu_common.set_field "sharedImport"
                           (Json.Object
                              [
                                ( "source",
                                  Json.String
                                    "codex-ultra-share" );
                                ( "importedAt",
                                  Json.Number
                                    (string_of_int
                                       (Cxu_common.now_ms ())) );
                              ])
                           provider
                       in
                       imported :=
                         Cxu_common.provider_id provider;
                       let providers =
                         match mode with
                         | `Overwrite ->
                             List.map
                               (fun item ->
                                 if
                                   Cxu_common.provider_id item
                                   = pid
                                 then provider
                                 else item)
                               providers
                         | _ -> providers @ [ provider ]
                       in
                       Some
                         (Cxu_common.with_providers store
                            providers));
                   ignore
                     (Cxu_common.exec_args "cxu-sync" []);
                   show_result "导入分享中转站"
                     (Ok
                        [
                          "已导入中转站 " ^ !imported
                          ^ " (synced to /model)";
                        ]))))

let share_import_panel () =
  match
    prompt_required ~title:"导入分享中转站"
      ~placeholder:"cxu-niumao-…" ()
  with
  | None -> Ok []
  | Some text -> share_import_text text

(* /cxu-share [串]: with a share string import it; bare opens
   export (pick relay) / import choice *)
let share_command arg =
  let arg = String.trim (Option.value arg ~default:"") in
  if arg <> "" then share_import_text arg
  else
    match
      dialog_select ~title:"分享中转站"
        [
          opt ~description:"选 relay, 设密码生成分享串"
            "Share export…";
          opt ~description:"粘贴 cxu-niumao- 分享串导入"
            "Import share…";
        ]
    with
    | Some 0 -> (
        let providers =
          Cxu_common.active_providers (Cxu_common.load_store ())
        in
        if providers = [] then begin
          (* empty select was a dead-end "No items available"
             with no guidance (pty scan 2026-12-26) *)
          dialog_alert ~title:"分享中转站"
            ~message:
              "还没有可分享的中转站。先在 /cxu-replay 里添加 \
               relay, 再回来生成分享串。"
            ();
          Ok []
        end
        else
        match
          dialog_select ~title:"分享哪个中转站"
            (List.map
               (fun provider ->
                 opt
                   ~description:
                     (Cxu_common.get_string_default "baseUrl" ""
                        provider)
                   (Cxu_common.provider_id provider))
               providers)
        with
        | Some i when i < List.length providers ->
            share_export_panel (List.nth providers i)
        | _ -> Ok [])
    | Some 1 -> share_import_panel ()
    | _ -> Ok []

let replay_provider_menu provider =
  let pid = Cxu_common.provider_id provider in
  let rec loop () =
    let store = Cxu_common.load_store () in
    match Cxu_common.find_provider store pid with
    | None -> Ok []
    | Some provider ->
        let groups = Cxu_common.groups_of provider in
        let group_options =
          List.map
            (fun group ->
              (* a group may override the provider base URL and
                 may run on the provider key with an empty pool;
                 the row must say so, otherwise two groups look
                 identical while hitting different upstreams *)
              let own_keys =
                Cxu_common.get_strings "keys" group
              in
              let key_hint =
                if own_keys <> [] then
                  Printf.sprintf "%d keys" (List.length own_keys)
                else if
                  Cxu_common.get_string_default "apiKey" ""
                    provider
                  <> ""
                then "provider key"
                else "0 keys"
              in
              let url_hint =
                match Cxu_common.get_string "baseUrl" group with
                | Some url when String.trim url <> "" ->
                    (* scheme dropped: the dialog row is narrow
                       and the host/path is what distinguishes
                       this group from its siblings *)
                    let url = String.trim url in
                    let url =
                      match String.index_opt url ':' with
                      | Some i
                        when i + 2 < String.length url
                             && String.sub url (i + 1) 2 = "//" ->
                          String.sub url (i + 3)
                            (String.length url - i - 3)
                      | _ -> url
                    in
                    Some url
                | _ -> None
              in
              opt ~category:(tr "settings.relay.groups" "Relay Groups")
                ~description:
                  ((* with an override the upstream host leads
                      and protocol drops: the row is too narrow
                      for both, and the host is what tells
                      sibling groups apart *)
                   (match url_hint with
                    | Some url ->
                        Printf.sprintf "%s · %s · %d models · %s"
                          url
                          (Cxu_common.group_protocol group)
                          (List.length
                             (Cxu_common.get_strings "models"
                                group))
                          key_hint
                    | None ->
                        Printf.sprintf "%s · %d models · %s"
                          (Cxu_common.get_string_default
                             "responseProtocol"
                             "openai-response" group)
                          (List.length
                             (Cxu_common.get_strings "models"
                                group))
                          key_hint)
                   ^ group_disabled_note group)
                (Cxu_common.group_id group))
            groups
        in
        let actions =
          [
            opt ~category:(tr "settings.relay.provider" "Provider")
              ~description:"name / Base URL / API key / protocol / status"
              "Edit relay…";
            opt ~category:(tr "settings.relay.provider" "Provider") (tr "settings.relay.addGroup" "Add Group");
            opt ~category:(tr "settings.relay.provider" "Provider") (trv "settings.relay.editProvider" [ ("name", pid) ] "Edit provider fields");
            opt ~category:(tr "settings.relay.provider" "Provider") "Sync to opencode config";
            opt ~category:(tr "settings.relay.provider" "Provider") "Use a model from this relay";
            opt ~category:(tr "settings.relay.provider" "Provider") (tr "settings.relay.importCatalog" "Import capability catalog");
            opt ~category:(tr "settings.relay.provider" "Provider") "Test channel";
            opt ~category:(tr "settings.relay.provider" "Provider") ~description:"密码加密分享串, 手机/电脑同格式导入" "Share export…";
            opt ~category:(tr "settings.relay.provider" "Provider") (trv "settings.relay.deleteProvider" [ ("name", pid) ] "Remove provider");
            opt ~category:(tr "settings.relay.provider" "Provider") (back_label ());
          ]
        in
        (match
           dialog_select
             ~title:
               (Printf.sprintf "Relay %s · %s" pid
                  (Cxu_common.get_string_default "baseUrl" ""
                     provider))
             (group_options @ actions)
         with
         | None -> Ok []
         | Some index when index < List.length groups ->
             ignore
               (replay_group_menu provider
                  (List.nth groups index));
             loop ()
         | Some index -> (
             match index - List.length groups with
             | 0 ->
                 ignore (edit_relay_panel pid);
                 loop ()
             | 1 -> (
                 let default_name =
                   Cxu_common.unique_group_name provider
                     ("group_"
                     ^ string_of_int (List.length groups + 1))
                 in
                 match
                   dialog_prompt ~title:"Add group · name"
                     ~value:default_name ()
                 with
                 | None -> loop ()
                 | Some group_name
                   when String.trim group_name = "" -> loop ()
                 | Some group_name -> (
                     let group_name = String.trim group_name in
                     (* protocol is a group setting (web form):
                        ask it here instead of silently
                        inheriting the first group's protocol --
                        a claude group created under an
                        openai-response provider could not chat *)
                     match
                       protocol_select
                         ~title:"Add group · Response protocol"
                         ~current:
                           (match groups with
                            | first :: _ ->
                                Cxu_common.group_protocol first
                            | [] -> "openai-response")
                         ()
                     with
                     | None -> loop ()
                     | Some protocol -> (
                     let provider_key =
                       Cxu_common.get_string_default "apiKey" ""
                         provider
                     in
                     (* Every group has its own settings
                        (web credentialMode semantics): always
                        ask for the group's key. Entering one
                        makes an own key pool; empty explicitly
                        inherits the provider key
                        (credentialMode=provider) instead of
                        silently creating a 0-key group. *)
                     match
                       if provider_key <> "" then
                         dialog_prompt ~secret:true
                           ~title:"Add group · API key"
                           ~description:
                             "Group's own key (masked). Empty = \
                              inherit the provider key."
                           ~placeholder:"sk-..." ()
                         |> Option.map String.trim
                       else
                         prompt_required ~secret:true
                           ~title:"Add group · API key"
                           ~description:
                             "Required: the provider has no key \
                              to inherit"
                           ~placeholder:"sk-..." ()
                     with
                     | None -> loop ()
                     | Some key -> (
                         match
                           dialog_prompt
                             ~title:"Add group · Base URL override"
                             ~description:
                               ("Empty = inherit provider: "
                               ^ Cxu_common.get_string_default
                                   "baseUrl" "" provider)
                             ~placeholder:
                               "https://relay.example/v1" ()
                           |> Option.map String.trim
                         with
                         | None -> loop ()
                         | Some base_override -> (
                             let assignments =
                               [ "responseProtocol=" ^ protocol ]
                               @ (if key = "" then
                                  [ "credentialMode=provider" ]
                                else
                                  [
                                    "keys=" ^ key;
                                    "credentialMode=group";
                                  ])
                               @
                               if base_override = "" then []
                               else [ "baseUrl=" ^ base_override ]
                             in
                             match
                               dialog_loading ~title:"Add group"
                                 (fun () ->
                                   Cxu_common.exec_args
                                     "cxu-group-add"
                                     ([ pid; group_name ]
                                     @ assignments))
                             with
                             | Some (Ok lines) ->
                                 ignore
                                   (show_result "Group added"
                                      (Ok lines));
                                 (* fetch models right away
                                    with the group's effective
                                    baseUrl/key *)
                                 ignore
                                   (fetch_models_panel pid
                                      group_name);
                                 loop ()
                             | Some (Error _ as error) ->
                                 ignore
                                   (show_result "Group added"
                                      error);
                                 loop ()
                             | None ->
                                 dialog_toast ~title:"Add group"
                                   "Cancelled";
                                 loop ())))))
             | 2 ->
                 ignore
                   (edit_fields_panel ~provider:true
                      ~title:("Edit provider " ^ pid)
                      ~fields:provider_fields
                      ~readonly:provider_readonly_fields
                      ~bools:Cxu_common.provider_bool_fields
                      ~get_json:(fun () ->
                        let store = Cxu_common.load_store () in
                        Cxu_common.find_provider store pid)
                      ~apply:(fun field value ->
                        Cxu_common.exec_args "cxu-set"
                          [ pid; field ^ "=" ^ value ])
                      ());
                 loop ()
             | 3 ->
                 show_result_async "Sync"
                   (fun () -> (Cxu_common.exec_args "cxu-sync" []))
                 |> ignore;
                 loop ()
             | 4 -> (
                 let choices =
                   List.concat_map
                     (fun group ->
                       List.map
                         (fun model -> (group, model))
                         (Cxu_common.get_strings "models" group))
                     groups
                 in
                 match
                   dialog_select ~title:"Use model"
                     (List.map
                        (fun (group, model) ->
                          opt
                            ~description:
                              (Cxu_common.group_id group
                              ^ group_disabled_note group)
                            model)
                        choices)
                 with
                 | None -> loop ()
                 | Some i -> (
                     let group, model = List.nth choices i in
                     let gid = Cxu_common.group_id group in
                     match
                       dialog_loading ~title:"Active model"
                         (fun () ->
                           Cxu_common.exec_args "cxu-use"
                             [ pid; gid; model ])
                     with
                     | Some result ->
                         ignore
                           (show_result "Active model" result);
                         (match result with
                          | Ok _ ->
                              (* switch the live session too,
                                 not only the config model *)
                              pending_model_request :=
                                Some
                                  (Cxu_common.entry_id provider
                                     group
                                  ^ "/" ^ model)
                          | Error _ -> ());
                         loop ()
                     | None ->
                         dialog_toast ~title:"Active model"
                           (tr "settings.cancel" "Cancelled");
                         loop ()))
             | 5 -> (
                 let run_catalog url_args =
                   match
                     Cxu_common.exec_args "cxu-catalog"
                       ([ pid ] @ url_args @ [ "preview" ])
                   with
                   | Error message ->
                       wizard_alert "Catalog preview failed"
                         message;
                       loop ()
                   | Ok lines -> (
                       match
                         dialog_select
                           ~title:"Catalog preview"
                           [
                             opt
                               ~description:
                                 (String.concat "\n" lines)
                               "Import (merge)";
                             opt
                               ~description:
                                 "drop catalog groups missing                                  from the catalog"
                               "Import (replace)";
                             opt (back_label ());
                           ]
                       with
                       | Some 0 ->
                           show_result_async "Catalog"
                             (fun () -> (Cxu_common.exec_args "cxu-catalog"
                                ([ pid ] @ url_args @ [ "merge" ])))
                           |> ignore;
                           loop ()
                       | Some 1 ->
                           show_result_async "Catalog"
                             (fun () -> (Cxu_common.exec_args "cxu-catalog"
                                ([ pid ] @ url_args
                                @ [ "replace" ])))
                           |> ignore;
                           loop ()
                       | _ -> loop ())
                 in
                 match
                   dialog_select ~title:"Import capability catalog"
                     [
                       opt
                         ~description:
                           "provider catalog URL / origin                              /api/pricing, preview first"
                         "Preview catalog";
                       opt
                         ~description:
                           "one-time URL (not saved), preview                              first"
                         "Preview from URL…";
                       opt (back_label ());
                     ]
                 with
                 | Some 0 -> run_catalog []
                 | Some 1 -> (
                     match
                       prompt_required ~title:"Catalog URL"
                         ~placeholder:"https://relay.example/api/pricing"
                         ()
                     with
                     | None -> loop ()
                     | Some url -> run_catalog [ url ])
                 | _ -> loop ())
             | 6 ->
                 show_result_async "Test channel"
                   (fun () -> (Cxu_common.exec_args "cxu-test" [ pid ]))
                 |> ignore;
                 loop ()
             | 7 ->
                 ignore (share_export_panel provider);
                 loop ()
             | 8 ->
                 if
                   dialog_confirm ~title:"Remove provider"
                     ~message:("Remove relay " ^ pid ^ "?")
                     ()
                 then
                   show_result_async "Remove provider"
                     (fun () -> (Cxu_common.exec_args "cxu-remove" [ pid ]))
                 else loop ()
             | _ -> Ok []))
  in
  loop ()

let replay_panel () =
  (* [first_store]: the store the gateway heal just loaded,
     reused for the first listing when the heal did not sync
     (re-parsing the whole store per panel open dominated
     /cxu-replay latency with a large catalog). Later loop
     returns reload, as before. *)
  let rec loop_with first_store =
    match
      dialog_loading ~title:"cxu replay"
        (fun () ->
          match first_store with
          | Some store -> store
          | None -> Cxu_common.load_store ())
    with
    | None -> Ok []
    | Some store ->
    let providers = Cxu_common.active_providers store in
    let provider_options =
      if providers = [] then
        [
          opt ~category:(tr "settings.permissions.relays" "Relays")
            ~description:
              "No relays yet — select to add your first relay \
               (Quick create)"
            "(no relays yet)";
        ]
      else
        List.map
          (fun provider ->
            let groups = Cxu_common.groups_of provider in
            let model_count =
              List.fold_left
                (fun acc group ->
                  acc
                  + match Cxu_common.get "models" group with
                    | Some (Json.Array items) -> List.length items
                    | _ -> 0)
                0 groups
            in
            let enabled =
              List.exists
                (fun group ->
                  Cxu_common.get_string_default "status" "enabled"
                    group
                  = "enabled")
                groups
            in
            let name =
              Cxu_common.get_string_default "name" "" provider
            in
            opt ~category:(tr "settings.permissions.relays" "Relays")
              ~description:
                (Printf.sprintf "%s · %s · %d groups · %d models · %s"
                   (Cxu_common.provider_id provider)
                   (Cxu_common.get_string_default "baseUrl" ""
                      provider)
                   (List.length groups) model_count
                   (if enabled then "enabled" else "disabled"))
              (if name = "" then Cxu_common.provider_id provider
               else name))
          providers
    in
    let provider_rows = List.length provider_options in
    let actions =
      [
        opt ~category:(actions_category ()) ("＋ " ^ tr "settings.relay.addChannel" "Add channel");
        opt ~category:(actions_category ()) "Sync all to opencode config";
        opt ~category:(actions_category ()) (tr "settings.nav.gateway" "Gateway Stats" ^ "…");
        opt ~category:(actions_category ()) "Request stats…";
        opt ~category:(actions_category ()) "Trash…";
        opt ~category:(actions_category ()) (tr "settings.profile.export" "Export profile" ^ "…");
        opt ~category:(actions_category ()) (tr "settings.profile.import" "Import profile" ^ "…");
        opt ~category:(actions_category ()) ~description:"粘贴 cxu-niumao- 分享串, 密码导入" "Import share…";
        opt ~category:(actions_category ()) "Remove synced cxu-* entries";
      ]
    in
    match
      dialog_select ~title:("cxu replay · " ^ tr "settings.nav.relay" "Relay")
        ~placeholder:(tr "topbar.relay.searchPlaceholder" "Search relays or groups...")
        (provider_options @ actions)
    with
    | None -> Ok []
    | Some index when providers = [] && index = 0 ->
        ignore (replay_add ());
        loop_with None
    | Some index when index < List.length providers ->
        ignore
          (replay_provider_menu (List.nth providers index));
        loop_with None
    | Some index -> (
        match index - provider_rows with
        | 0 ->
            ignore (replay_add ());
            loop_with None
        | 1 ->
            show_result_async "Sync" (fun () -> (Cxu_common.exec_args "cxu-sync" []))
            |> ignore;
            loop_with None
        | 2 -> (
            match
              dialog_select ~title:(tr "settings.nav.gateway" "Gateway Stats")
                [
                  opt (tr "chat.status" "Status"); opt "Start"; opt "Stop";
                  opt "Enable (on)"; opt "Disable (off)";
                  opt (back_label ());
                ]
            with
            | Some i when i < 5 ->
                show_result_async "Gateway"
                  (fun () -> (Cxu_common.exec_args "cxu-gateway"
                     [ [| "status"; "start"; "stop"; "on"; "off" |]
                         .(i) ]))
                |> ignore;
                loop_with None
            | _ -> loop_with None)
        | 3 -> (
            match
              dialog_select ~title:"Request stats"
                [ opt "Show stats"; opt "Reset stats…"; opt (back_label ()) ]
            with
            | Some 0 ->
                show_result_async "Stats"
                  (fun () -> (Cxu_common.exec_args "cxu-stats" []))
                |> ignore;
                loop_with None
            | Some 1 ->
                if
                  dialog_confirm ~title:"Reset stats"
                    ~message:"Delete the request log?" ()
                then
                  show_result_async "Stats"
                    (fun () -> (Cxu_common.exec_args "cxu-stats-reset" []))
                  |> ignore;
                loop_with None
            | _ -> loop_with None)
        | 4 ->
            (* Esc in a trashed item menu returns to the trash
               list, Esc there returns to the relay panel *)
            let rec trash_loop () =
              let trashed =
                List.filter Cxu_common.provider_trashed
                  (Cxu_common.providers_of
                     (Cxu_common.load_store ()))
              in
              match
                dialog_select ~title:"Trash"
                  ((if trashed = [] then
                      [
                        opt ~category:"Trashed relays"
                          ~description:"nothing to restore or                            purge"
                          "(trash is empty)";
                      ]
                    else
                      List.map
                        (fun provider ->
                          opt ~category:"Trashed relays"
                            ~description:
                              (Cxu_common.get_string_default
                                 "name"
                                 (Cxu_common.provider_id provider)
                                 provider
                              ^ " · "
                              ^ Cxu_common.get_string_default
                                  "baseUrl" "" provider)
                            (Cxu_common.provider_id provider))
                        trashed)
                   @ [ opt (back_label ()) ])
              with
              | Some i when i < List.length trashed -> (
                  let pid =
                    Cxu_common.provider_id (List.nth trashed i)
                  in
                  match
                    dialog_select ~title:pid
                      [ opt "Restore"; opt "Delete forever…";
                        opt (back_label ()) ]
                  with
                  | Some 0 ->
                      show_result_async "Trash"
                        (fun () -> (Cxu_common.exec_args "cxu-restore" [ pid ]))
                      |> ignore;
                      trash_loop ()
                  | Some 1 ->
                      if
                        dialog_confirm ~danger:true
                          ~title:"Delete forever"
                          ~message:
                            ("Permanently delete " ^ pid
                             ^ "? This cannot be undone.")
                          ()
                      then
                        show_result_async "Trash"
                          (fun () -> (Cxu_common.exec_args "cxu-purge" [ pid ]))
                        |> ignore;
                      trash_loop ()
                  | _ -> trash_loop ())
              | _ -> loop_with None
            in
            trash_loop ()
        | 5 -> (
            match
              dialog_select ~title:"Export"
                [
                  opt
                    ~description:"profile.v1, no keys (web                                   default)"
                    "Export profile (no keys)";
                  opt
                    ~description:"relay-config.v1, includes                                   secrets"
                    "Export WITH keys…";
                  opt (back_label ());
                ]
            with
            | Some kind when kind < 2 -> (
                match
                  prompt_required ~title:"Export to"
                    ~placeholder:"cxu-profile.json" ()
                with
                | None -> loop_with None
                | Some path ->
                    if
                      kind = 0
                      || dialog_confirm ~title:"Export with keys"
                           ~message:
                             "This file will contain plaintext                               API keys. Continue?"
                           ()
                    then
                      show_result_async "Export"
                        (fun () -> (Cxu_common.exec_args
                           (if kind = 0 then "cxu-export"
                            else "cxu-export-keys")
                           [ path ]))
                      |> ignore;
                    loop_with None)
            | _ -> loop_with None)
        | 6 -> (
            match
              prompt_required ~title:"Import profile from" ()
            with
            | None -> loop_with None
            | Some path ->
                show_result_async "Import"
                  (fun () -> (Cxu_common.exec_args "cxu-import" [ path ]))
                |> ignore;
                loop_with None)
        | 7 ->
            ignore (share_import_panel ());
            loop_with None
        | 8 ->
            if
              dialog_confirm ~title:"Unsync"
                ~message:
                  "Remove all cxu-* entries from opencode config?"
                ()
            then
              show_result_async "Unsync"
                (fun () -> (Cxu_common.exec_args "cxu-unsync" []))
              |> ignore;
            loop_with None
        | _ -> Ok [])
  in
  (* Panel open heals a dead gateway: if relays exist, the
     gateway is enabled and down (killed while the host
     kept running, or a corrupt store was repaired after
     it died), restart it and re-sync the new port before
     listing -- otherwise the list looks healthy while cxu
     models point at a dead port. Async loading like every
     panel operation: first frame immediate, Esc cancels
     the wait (the heal still finishes in the background).
     Gateway alive / no relays / disabled: zero writes.
     Only on open, not on loop returns, so Gateway > Stop
     inside the panel is not undone by coming back to the
     list. A corrupt store raises here once (alerted by
     the command wrapper); a failed heal alerts in-panel
     and the list still opens for manual Sync all. *)
  match
    dialog_loading ~title:"cxu replay"
      ~message:"Checking cxu gateway…\nEsc to cancel"
      (fun () ->
        let store = Cxu_common.load_store () in
        let result, synced =
          Cxu_common.ensure_gateway_and_sync_status ~store ()
        in
        ((if synced then None else Some store), result))
  with
  | None -> Ok []
  | Some (store, Ok []) -> loop_with store
  | Some (store, Ok warnings) ->
      dialog_alert ~title:"cxu replay"
        ~message:(String.concat "\n" warnings) ();
      loop_with store
  | Some (store, Error message) ->
      dialog_alert ~title:"cxu replay"
        ~message:("Gateway restart/sync failed: " ^ message)
        ();
      loop_with store

(* ---------- /cxu-git: git panel ---------- *)

let git_panel () =
  (* The whole fill -- git status plus building every row
     option -- runs behind the loading dialog, so the panel
     is never invisible-but-busy: Esc cancels the wait at
     any point and the select paints as soon as loading
     clears. Building options after the clear used to leave
     a frozen, panel-less TUI for ~28s in a 13.5k-entry repo
     (per-row List.filter over all entries for the section
     counts made option building O(n^2)); counts and section
     labels are computed once here. A fill failure alerts
     in-panel instead of the panel silently vanishing. *)
  let fill () =
    let status = Cxu_git_common.read_status (Cxu_git_common.cwd ()) in
    match status.error with
    | Some message -> `Failed message
    | None ->
        if not status.is_repository then `Not_repo
        else
          (* web GitReviewPanel: Staged and Changes are
             separate sections; a file in both appears in
             both, each row acting on its own section. *)
          let staged_count = ref 0 in
          let changes_count = ref 0 in
          List.iter
            (fun (e : Cxu_git_common.entry) ->
              if e.staged then incr staged_count;
              if e.unstaged || e.untracked then incr changes_count)
            status.entries;
          let staged_category =
            trv "cxu.git.stagedCount"
              [ ("count", string_of_int !staged_count) ]
              (Printf.sprintf "Staged (%d)" !staged_count)
          in
          let changes_category =
            trv "cxu.git.changesCount"
              [ ("count", string_of_int !changes_count) ]
              (Printf.sprintf "Changes (%d)" !changes_count)
          in
          let staged_label = tr "cxu.git.staged" "staged" in
          let untracked_label = tr "cxu.git.untracked" "untracked" in
          let modified_label = tr "cxu.git.modified" "modified" in
          let rows =
            List.filter_map
              (fun (e : Cxu_git_common.entry) ->
                if e.staged then Some (e, true) else None)
              status.entries
            @ List.filter_map
                (fun (e : Cxu_git_common.entry) ->
                  if e.unstaged || e.untracked then Some (e, false)
                  else None)
                status.entries
          in
          let entry_options =
            List.rev_map
              (fun ((e : Cxu_git_common.entry), staged_row) ->
                opt
                  ~category:
                    (if staged_row then staged_category
                     else changes_category)
                  ~description:
                    (Printf.sprintf "%c%c %s" e.index_status
                       e.worktree_status
                       (if staged_row then staged_label
                        else if e.untracked then untracked_label
                        else modified_label))
                  (Cxu_git_common.entry_title e))
              rows
            |> List.rev
          in
          let actions =
            [
              opt ~category:(actions_category ()) (tr "cxu.git.commitStaged" "Commit staged…");
              opt ~category:(actions_category ()) (tr "cxu.git.stageAll" "Stage all");
              opt ~category:(actions_category ()) (tr "cxu.git.unstageAll" "Unstage all");
              opt ~category:(actions_category ()) (tr "cxu.git.branches" "Branches…");
              opt ~category:(actions_category ()) (tr "settings.codex.segment.history" "History");
              opt ~category:(actions_category ()) (tr "cxu.git.stash" "Stash…");
              opt ~category:(actions_category ()) (tr "cxu.git.fetch" "Fetch");
              opt ~category:(actions_category ()) (tr "cxu.git.pull" "Pull (ff-only)");
              opt ~category:(actions_category ()) (tr "cxu.git.push" "Push");
              opt ~category:(actions_category ()) (tr "app.refresh" "Refresh");
            ]
          in
          let entry_options =
            (if rows = [] then
               [ opt ~category:changes_category (tr "cxu.git.noChanges" "No working tree changes") ]
             else [])
            @ entry_options
          in
          `Ready (status, rows, entry_options @ actions)
  in
  let rec loop () =
    match
      (try dialog_loading ~title:"cxu git" fill
       with exn -> Some (`Failed (Printexc.to_string exn)))
    with
    | None -> Ok []
    | Some (`Failed message) ->
        (* git missing / corrupt repo / dubious ownership /
           fill defect: show the real error in-panel, never
           "not a repository", clean, or a vanished panel *)
        dialog_alert ~title:"cxu git" ~message ();
        Ok []
    | Some `Not_repo ->
        dialog_alert ~title:"cxu git"
          ~message:
            (tr "cxu.git.notRepo"
               "The selected workspace is not a Git repository")
          ();
        Ok []
    | Some (`Ready (status, rows, options)) ->
      let entries = rows in
      let empty_offset = if rows = [] then 1 else 0 in
      match
        dialog_select
          ~title:
            ("cxu git · " ^ Cxu_git_common.branch_label status)
          ~placeholder:(tr "cxu.git.searchChanges" "Search changes")
          options
      with
      | None -> Ok []
      | Some index when index < List.length entries -> (
          let e, staged_row = List.nth entries index in
          let dir = Cxu_git_common.cwd () in
          (* direct calls, not exec strings: paths with spaces
             must not be word-split *)
          let menu =
            [ opt (tr "cxu.git.diff" "Diff");
              opt
                (if staged_row then tr "cxu.git.unstage" "Unstage"
                 else tr "cxu.git.stage" "Stage") ]
            @ (if staged_row then []
               else [ opt (tr "cxu.git.discard" "Discard changes") ])
            @ [ opt (back_label ()) ]
          in
          match
            dialog_select ~title:(Cxu_git_common.entry_title e) menu
          with
          | Some 0 ->
              show_result_async
                ((tr "cxu.git.diff" "Diff") ^ " · " ^ Cxu_git_common.entry_title e)
                (fun () -> (match
                   Cxu_git_common.read_diff_paths dir
                     (Cxu_git_common.entry_paths e)
                     staged_row
                 with
                 | Ok patch ->
                     Ok
                       (Cxu_git_common.patch_lines patch
                          (tr "cxu.git.noTextualDiff" "No textual diff for this file."))
                 | Error _ as error -> error))
              |> ignore;
              loop ()
          | Some 1 ->
              show_result_async "cxu git"
                (fun () -> (match
                   if staged_row then
                     Cxu_git_common.unstage_paths dir
                       (Cxu_git_common.entry_paths e)
                   else
                     Cxu_git_common.mutate_paths dir [ "add"; "--" ]
                       (Cxu_git_common.entry_paths e)
                 with
                 | Ok result ->
                     Ok (Cxu_git_common.status_result result)
                 | Error _ as error -> error))
              |> ignore;
              loop ()
          | Some 2 when not staged_row ->
              if
                dialog_confirm
                  ~title:(tr "cxu.git.discard" "Discard changes")
                  ~message:
                    (trv "cxu.git.discardConfirm"
                       [ ("path", e.path) ]
                       ("Discard changes in " ^ e.path
                      ^ "? This cannot be undone."))
                  ()
              then
                show_result_async "cxu git"
                  (fun () -> (Cxu_git_common.discard_path dir e.path))
                |> ignore;
              loop ()
          | _ -> loop ())
      | Some index -> (
          match index - List.length entries - empty_offset with
          | -1 -> loop ()
          | 0 -> (
              (* web: message + Amend checkbox; disabled with
                 nothing staged unless amend *)
              match
                dialog_select ~title:(tr "cxu.git.commit" "Commit")
                  [ opt (tr "cxu.git.commitStaged" "Commit staged…");
                    opt (tr "cxu.git.amend" "Amend last commit…");
                    opt (back_label ()) ]
              with
              | Some amend_index when amend_index < 2 -> (
                  let amend = amend_index = 1 in
                  let has_staged =
                    List.exists
                      (fun (e : Cxu_git_common.entry) -> e.staged)
                      status.entries
                  in
                  if (not has_staged) && not amend then begin
                    dialog_alert
                      ~title:(tr "cxu.git.commit" "Commit")
                      ~message:
                        (tr "cxu.git.nothingStaged"
                           "Nothing staged to commit")
                      ();
                    loop ()
                  end
                  else
                    match
                      prompt_required ~title:(tr "cxu.git.commitMessage" "Commit message")
                        ~placeholder:"feat: …" ()
                    with
                    | None -> loop ()
                    | Some message ->
                        show_result_async (tr "cxu.git.commit" "Commit")
                          (fun () -> (match
                             Cxu_git_common.mutate
                               (Cxu_git_common.cwd ())
                               (if amend then
                                  [ "commit"; "--amend"; "-m";
                                    message ]
                                else
                                  [ "commit"; "-m"; message ])
                           with
                           | Ok result ->
                               Ok
                                 (Cxu_git_common.status_result
                                    result)
                           | Error _ as error -> error))
                        |> ignore;
                        loop ())
              | _ -> loop ())
          | 1 ->
              show_result_async "cxu git"
                (fun () -> (git_exec_args "cxu-git-stage-all" []))
              |> ignore;
              loop ()
          | 2 ->
              show_result_async "cxu git"
                (fun () -> (git_exec_args "cxu-git-unstage-all" []))
              |> ignore;
              loop ()
          | 3 ->
              (* web: local+remote list, current marked,
                 checkout/delete only where allowed. Esc in a
                 branch menu returns to the branch list, Esc
                 there returns to the git panel. *)
              let dir = Cxu_git_common.cwd () in
              let rec branches_loop () =
                match
                  dialog_loading ~title:(tr "cxu.git.branchesTitle" "Branches")
                    (fun () -> Cxu_git_common.read_branches dir)
                with
                | None -> loop ()
                | Some (Error message) ->
                    dialog_alert ~title:(tr "cxu.git.branchesTitle" "Branches") ~message ();
                    loop ()
                | Some (Ok (_, branches)) -> (
                let empty_offset = if branches = [] then 1 else 0 in
                match
                  dialog_select ~title:(tr "cxu.git.branchesTitle" "Branches")
                    ~placeholder:(tr "cxu.git.searchBranches" "Search branches")
                    ((if branches = [] then
                        [ opt
                            ~category:(tr "cxu.git.local" "Local")
                            (tr "cxu.git.noBranches"
                               "No branches yet (no commits)") ]
                      else [])
                    @ List.map
                       (fun (b : Cxu_git_common.branch) ->
                         opt
                           ~category:
                             (if b.remote then tr "cxu.git.remote" "Remote" else tr "cxu.git.local" "Local")
                           ~description:
                             (Printf.sprintf "%s%s%s" b.short_sha
                                (if b.current then " · " ^ tr "cxu.git.current" "current"
                                 else "")
                                (if b.upstream <> "" then
                                   " → " ^ b.upstream
                                 else ""))
                           ((if b.current then "● " else "  ")
                           ^ b.name))
                       branches
                    @ [ opt ~category:(actions_category ())
                          (tr "cxu.git.createBranch" "＋ Create branch…");
                        opt ~category:(actions_category ())
                          (back_label ()) ])
                with
                | Some i when i < List.length branches -> (
                    let b = List.nth branches i in
                    let menu =
                      (if b.current || b.remote then []
                       else [ opt (tr "cxu.git.checkout" "Checkout") ])
                      @ (if b.current || b.remote then []
                         else
                           [ opt (tr "cxu.git.delete" "Delete");
                             opt (tr "cxu.git.forceDelete" "Force delete") ])
                      @ [ opt (back_label ()) ]
                    in
                    match dialog_select ~title:b.name menu with
                    | Some 0 when not (b.current || b.remote) ->
                        show_result_async (tr "cxu.git.checkout" "Checkout")
                          (fun () -> (git_exec_args "cxu-git-checkout" [ b.name ]))
                        |> ignore;
                        branches_loop ()
                    | Some action
                      when (not (b.current || b.remote))
                           && action < 3 ->
                        let force = action = 2 in
                        if
                          dialog_confirm ~danger:true
                            ~title:
                              (tr "cxu.git.deleteBranch"
                                 "Delete branch")
                            ~message:
                              (trv "cxu.git.deleteBranchConfirm"
                                 [ ("name", b.name);
                                   ( "force",
                                     if force then
                                       tr "cxu.git.forceSuffix"
                                         " (force)"
                                     else "" ) ]
                                 ("Delete " ^ b.name
                                 ^ (if force then " (force)" else "")
                                 ^ "?"))
                            ()
                        then
                          show_result_async (tr "cxu.git.branch" "Branch")
                            (fun () -> (match
                               Cxu_git_common.mutate dir
                                 [ "branch";
                                   (if force then "-D" else "-d");
                                   b.name ]
                             with
                             | Ok result ->
                                 Ok
                                   (Cxu_git_common.status_result
                                      result)
                             | Error _ as error -> error))
                          |> ignore;
                        branches_loop ()
                    | _ -> branches_loop ())
                | Some i when i < List.length branches + empty_offset ->
                    branches_loop ()
                | Some i
                  when i = List.length branches + empty_offset -> (
                    match
                      prompt_required ~title:(tr "cxu.git.newBranchName" "New branch name") ()
                    with
                    | None -> branches_loop ()
                    | Some branch ->
                        show_result_async (tr "cxu.git.branch" "Branch")
                          (fun () -> (git_exec_args "cxu-git-branch-create"
                             [ branch ]))
                        |> ignore;
                        branches_loop ())
                | _ -> loop ())
              in
              branches_loop ()
          | 4 ->
              (* web: limit 80, select commit to view its diff;
                 Esc after a diff returns to the history list *)
              let rec history_loop () =
                match
                  dialog_loading ~title:(tr "settings.codex.segment.history" "History")
                    (fun () ->
                      Cxu_git_common.read_history
                        (Cxu_git_common.cwd ()) 80)
                with
                | None -> loop ()
                | Some (Error message) ->
                    dialog_alert
                      ~title:
                        (tr "settings.codex.segment.history"
                           "History")
                      ~message ();
                    loop ()
                | Some (Ok commits) -> (
                    match
                      dialog_select
                        ~title:
                          (tr "settings.codex.segment.history"
                             "History")
                        ~placeholder:(tr "cxu.git.searchCommits" "Search commits")
                        ((if commits = [] then
                            [ opt (tr "cxu.git.noCommits" "No commits yet") ]
                          else [])
                        @ List.map
                           (fun (c : Cxu_git_common.commit) ->
                             opt
                               ~description:
                                 (Printf.sprintf "%s · %s · %s"
                                    c.short_sha c.author
                                    (Cxu_git_common.format_time
                                       c.timestamp))
                               c.subject)
                           commits
                        @ [ opt (back_label ()) ])
                    with
                    | Some i when i < List.length commits ->
                        let c = List.nth commits i in
                        show_result_async
                          (c.short_sha ^ " · " ^ c.subject)
                          (fun () -> (match
                             Cxu_git_common.read_show
                               (Cxu_git_common.cwd ()) c.sha
                           with
                           | Ok patch ->
                               Ok
                                 (Cxu_git_common.patch_lines patch
                                    (tr "cxu.git.noCommitDiff" "No commit diff available."))
                           | Error _ as error -> error))
                        |> ignore;
                        history_loop ()
                    | _ -> loop ())
              in
              history_loop ()
          | 5 ->
              (* web: per-entry Apply/Pop/Drop by index;
                 cancelling the push prompt must not stash.
                 Esc in an entry menu returns to the stash
                 list. *)
              let dir = Cxu_git_common.cwd () in
              let rec stash_loop () =
                match
                  dialog_loading ~title:(tr "cxu.git.stashTitle" "Stash")
                    (fun () -> Cxu_git_common.read_stash dir)
                with
                | None -> loop ()
                | Some (Error message) ->
                    dialog_alert ~title:(tr "cxu.git.stashTitle" "Stash") ~message ();
                    loop ()
                | Some (Ok entries) -> (
                let empty_offset = if entries = [] then 1 else 0 in
                match
                  dialog_select ~title:(tr "cxu.git.stashTitle" "Stash")
                    ((if entries = [] then
                        [ opt
                            ~category:
                              (tr "cxu.git.stashEntries"
                                 "Stash entries")
                            (tr "cxu.git.noStash"
                               "No stash entries") ]
                      else [])
                    @ List.map
                       (fun (e : Cxu_git_common.stash_entry) ->
                         opt ~category:(tr "cxu.git.stashEntries" "Stash entries")
                           ~description:e.subject e.ref_)
                       entries
                    @ [ opt ~category:(actions_category ()) (tr "cxu.git.stashPush" "Push…");
                        opt ~category:(actions_category ())
                          (tr "cxu.git.stashPushUntracked" "Push incl. untracked…");
                        opt ~category:(actions_category ())
                          (back_label ()) ])
                with
                | Some i when i < List.length entries -> (
                    let e = List.nth entries i in
                    match
                      dialog_select ~title:e.ref_
                        [ opt (tr "cxu.git.apply" "Apply"); opt (tr "cxu.git.pop" "Pop"); opt (tr "cxu.git.drop" "Drop");
                          opt (back_label ()) ]
                    with
                    | Some action when action < 3 ->
                        let verb =
                          [| "apply"; "pop"; "drop" |].(action)
                        in
                        if
                          action < 2
                          || dialog_confirm ~danger:true
                               ~title:
                                 (tr "cxu.git.dropStash"
                                    "Drop stash")
                               ~message:
                                 (trv "cxu.git.dropStashConfirm"
                                    [ ("ref", e.ref_) ]
                                    ("Drop " ^ e.ref_
                                   ^ "? This cannot be undone."))
                               ()
                        then
                          show_result_async (tr "cxu.git.stashTitle" "Stash")
                            (fun () -> (match
                               Cxu_git_common.mutate dir
                                 [ "stash"; verb;
                                   Printf.sprintf "stash@{%d}"
                                     e.index ]
                             with
                             | Ok result ->
                                 Ok
                                   (Cxu_git_common.status_result
                                      result)
                             | Error _ as error -> error))
                          |> ignore;
                        stash_loop ()
                    | _ -> stash_loop ())
                | Some i when i < List.length entries + empty_offset ->
                    stash_loop ()
                | Some i
                  when i < List.length entries + empty_offset + 2 -> (
                    let include_untracked =
                      i = List.length entries + empty_offset + 1
                    in
                    match
                      dialog_prompt
                        ~title:(tr "cxu.git.stashMessage" "Stash message")
                        ~placeholder:
                          (tr "cxu.git.stashPlaceholder"
                             "wip (empty = no message)")
                        ()
                    with
                    | None -> stash_loop ()
                    | Some message ->
                        let message = String.trim message in
                        show_result_async (tr "cxu.git.stashTitle" "Stash")
                          (fun () -> (match
                             Cxu_git_common.mutate dir
                               ([ "stash"; "push" ]
                                @ (if include_untracked then [ "-u" ]
                                   else [])
                                @
                                if message = "" then []
                                else [ "-m"; message ])
                           with
                           | Ok result ->
                               Ok
                                 (Cxu_git_common.status_result
                                    result)
                           | Error _ as error -> error))
                        |> ignore;
                        stash_loop ())
                | _ -> loop ())
              in
              stash_loop ()
          | 6 ->
              show_result_async (tr "cxu.git.fetch" "Fetch")
                (fun () -> (git_exec_args "cxu-git-fetch" []))
              |> ignore;
              loop ()
          | 7 ->
              show_result_async (tr "cxu.git.pullTitle" "Pull")
                (fun () -> (git_exec_args "cxu-git-pull" []))
              |> ignore;
              loop ()
          | 9 -> loop ()
          | 8 -> (
              match
                dialog_select ~title:(tr "cxu.git.push" "Push")
                  [ opt (tr "cxu.git.push" "Push");
                    opt
                      (tr "cxu.git.pushUpstream"
                         "Push and set upstream (-u origin HEAD)");
                    opt (back_label ()) ]
              with
              | Some 0 ->
                  show_result_async (tr "cxu.git.push" "Push")
                    (fun () -> (git_exec_args "cxu-git-push" []))
                  |> ignore;
                  loop ()
              | Some 1 ->
                  show_result_async (tr "cxu.git.push" "Push")
                    (fun () -> (git_exec_args "cxu-git-push" [ "-u" ]))
                  |> ignore;
                  loop ()
              | _ -> loop ())
          | _ -> Ok [])
  in
  loop ()

(* ---------- /cxu-explorer: file panel ---------- *)

(* Hidden-files toggle survives the panel closing (module
   state, like the clipboard in Explorer_common). *)
let explorer_hidden = ref false

let explorer_panel () =
  let hidden = explorer_hidden in
  let result_of = function
    | Ok rel -> Ok [ rel ]
    | Error _ as error -> error
  in
  let rec edit_file rel =
    match
      dialog_loading ~title:rel
        (fun () -> Explorer_common.read_file rel)
    with
    | None -> ()
    | Some (Error message) -> dialog_alert ~title:rel ~message ()
    | Some (Ok content) ->
        let initial_lines =
          if content = "" then []
          else String.split_on_char '\n' content
        in
        (* a single gigantic line (minified JSON) cannot be
           edited line-wise; refuse with the reason instead of
           flooding the dialog *)
        let longest =
          List.fold_left
            (fun acc line -> max acc (String.length line))
            0 initial_lines
        in
        if longest > 10000 then
          dialog_alert ~title:rel
            ~message:
              (Printf.sprintf
                 "Line too long to edit here (%d chars, limit \
                  10000). Use Open (preview) to inspect it."
                 longest)
            ()
        else
          let lines = ref initial_lines in
          let original = ref content in
          let page = ref 0 in
          let page_size = 200 in
          (* dirty is a content comparison: editing back to the
             original text is clean again *)
          let dirty () = String.concat "\n" !lines <> !original in
          let rec loop () =
            let total = List.length !lines in
            let pages = max 1 ((total + page_size - 1) / page_size) in
            if !page >= pages then page := pages - 1;
            if !page < 0 then page := 0;
            let start = !page * page_size in
            let page_lines =
              List.filteri
                (fun i _ -> i >= start && i < start + page_size)
                !lines
            in
            let numbered =
              List.mapi
                (fun j line ->
                  opt ~category:"Lines"
                    ~description:(string_of_int (start + j + 1))
                    (if line = "" then " " else line))
                page_lines
            in
            let actions =
              [ opt ~category:(actions_category ()) "＋ Insert line at end…";
                opt ~category:(actions_category ())
                  (if dirty () then
                     tr "settings.workspace.files.save" "Save" ^ " ("
                     ^ tr "settings.workspace.files.unsavedChanges"
                         "Unsaved changes"
                     ^ ")"
                   else tr "settings.workspace.files.save" "Save") ]
              @ (if pages > 1 then
                   [ opt ~category:(actions_category ())
                       (Printf.sprintf "Next page (%d/%d)" (!page + 1)
                          pages);
                     opt ~category:(actions_category ())
                       (Printf.sprintf "Previous page (%d/%d)"
                          (!page + 1) pages) ]
                 else [])
              @ [ opt ~category:(actions_category ())
                    (tr "settings.close" "Close") ]
            in
            let close () =
              if
                (not (dirty ()))
                || dialog_confirm ~danger:true ~title:"Close"
                     ~message:"Unsaved changes. Close without saving?"
                     ()
              then ()
              else loop ()
            in
            match
              dialog_select
                ~title:
                  (Printf.sprintf "%s · %s · %d lines · %s%s" rel
                     (if dirty () then
                        tr "settings.workspace.files.unsavedChanges"
                          "Unsaved changes"
                      else tr "settings.workspace.files.saved" "Saved")
                     total
                     (Explorer_common.language_of_path rel)
                     (if pages > 1 then
                        Printf.sprintf " · page %d/%d" (!page + 1) pages
                      else ""))
                ~placeholder:"Search lines" (numbered @ actions)
            with
            | None -> close ()
            | Some i when i < List.length page_lines -> (
                let i = start + i in
                match
                  dialog_select
                    ~title:(Printf.sprintf "%s:%d" rel (i + 1))
                    [ opt "Edit line…"; opt "Insert line after…";
                      opt "Delete line"; opt (back_label ()) ]
                with
                | Some 0 -> (
                    match
                      dialog_prompt ~title:"Edit line"
                        ~value:(List.nth !lines i) ()
                    with
                    | None -> loop ()
                    | Some text ->
                        lines :=
                          List.mapi
                            (fun j line -> if j = i then text else line)
                            !lines;
                        loop ())
                | Some 1 -> (
                    match dialog_prompt ~title:"Insert line" () with
                    | None -> loop ()
                    | Some text ->
                        lines :=
                          List.concat
                            (List.mapi
                               (fun j line ->
                                 if j = i then [ line; text ]
                                 else [ line ])
                               !lines);
                        loop ())
                | Some 2 ->
                    lines := List.filteri (fun j _ -> j <> i) !lines;
                    loop ()
                | _ -> loop ())
            | Some i -> (
                let action = i - List.length page_lines in
                let paging = if pages > 1 then 2 else 0 in
                match action with
                | 0 -> (
                    match dialog_prompt ~title:"Insert line" () with
                    | None -> loop ()
                    | Some text ->
                        lines := !lines @ [ text ];
                        page :=
                          max 0
                            ((List.length !lines - 1) / page_size);
                        loop ())
                | 1 ->
                    if not (dirty ()) then begin
                      (* clean Save is a no-op: never rewrite the
                         file (mtime/watchers stay untouched) *)
                      dialog_alert ~title:rel
                        ~message:
                          (tr "settings.workspace.files.saved" "Saved"
                          ^ " (no changes)")
                        ();
                      loop ()
                    end
                    else
                      let content = String.concat "\n" !lines in
                      (match Explorer_common.write_file rel content with
                       | Ok () ->
                           original := content;
                           dialog_alert ~title:rel
                             ~message:
                               (tr "settings.workspace.files.saved"
                                  "Saved")
                             ();
                           loop ()
                       | Error message ->
                           dialog_alert ~title:"Save failed" ~message ();
                           loop ())
                | 2 when paging = 2 ->
                    page := min (pages - 1) (!page + 1);
                    loop ()
                | 3 when paging = 2 ->
                    page := max 0 (!page - 1);
                    loop ()
                | _ -> close ())
          in
          loop ()
  and entry_menu rel (e : Explorer_common.entry) =
    let menu =
      (if e.is_dir then [ opt "Open folder" ]
       else [ opt "Open (preview)"; opt (tr "settings.theme.edit" "Edit") ])
      @ [ opt (tr "history.rename" "Rename" ^ "…");
          opt (tr "splitView.copy" "Copy"); opt "Cut"; opt "Move to…";
          opt (tr "history.delete" "Delete"); opt (back_label ()) ]
    in
    let base = if e.is_dir then 1 else 2 in
    match dialog_select ~title:e.rel menu with
    | Some 0 when e.is_dir -> browse e.rel
    | Some 0 ->
        (* preview is exactly preview_lines: truncation note
           and binary hint included, never an error dialog *)
        show_result_async e.rel (fun () -> (Explorer_common.preview_lines e.rel))
        |> ignore;
        browse rel
    | Some 1 when not e.is_dir ->
        edit_file e.rel;
        browse rel
    | Some i when i = base -> (
        match prompt_required ~title:"Rename to" ~value:e.name () with
        | None -> browse rel
        | Some new_name ->
            show_result_async "Rename"
              (fun () -> (result_of (Explorer_common.rename_path e.rel new_name)))
            |> ignore;
            browse rel)
    | Some i when i = base + 1 ->
        Explorer_common.set_clipboard e.rel ~cut:false;
        dialog_alert ~title:"Copy"
          ~message:("Copied " ^ e.rel ^ ". Paste inside a folder.")
          ();
        browse rel
    | Some i when i = base + 2 ->
        Explorer_common.set_clipboard e.rel ~cut:true;
        dialog_alert ~title:"Cut"
          ~message:("Cut " ^ e.rel ^ ". Paste inside a folder.") ();
        browse rel
    | Some i when i = base + 3 -> (
        match
          dialog_prompt ~title:"Move to folder"
            ~description:
              "Destination directory, relative to the workspace \
               root (empty = root). It must already exist."
            ~value:rel ()
        with
        | None -> browse rel
        | Some dest ->
            (* move_into resolves the destination against the
               root: ../outside is refused, never escaped *)
            show_result_async "Move"
              (fun () -> (result_of
                 (Explorer_common.move_into e.rel (String.trim dest))))
            |> ignore;
            browse rel)
    | Some i when i = base + 4 ->
        if
          dialog_confirm ~title:"Delete"
            ~message:("Delete " ^ e.rel ^ "? This cannot be undone.")
            ()
        then
          show_result_async "Delete"
            (fun () -> (result_of
               (match Explorer_common.delete_path e.rel with
                | Ok () -> Ok e.rel
                | Error _ as error -> error)))
          |> ignore;
        browse rel
    | _ -> browse rel
  and browse rel =
    match
      dialog_loading ~title:"File explorer"
        (fun () -> Explorer_common.list_dir ~hidden:!hidden rel)
    with
    | None -> Ok []
    | Some (Error message) ->
        dialog_alert
          ~title:
            (tr "settings.workspace.files.explorer"
               "File explorer")
          ~message ();
        if rel = "" then Ok []
        else browse (Explorer_common.parent_rel rel)
    | Some (Ok entries) ->
        let clipboard = Explorer_common.clipboard_contents () in
        let entry_options =
          (if entries = [] then
             [ opt ~category:"Workspace" "This folder is empty." ]
           else [])
          @ List.map
              (fun (e : Explorer_common.entry) ->
                opt
                  ~category:
                    (if rel = "" then
                       tr "settings.nav.workspace" "Workspace"
                     else rel)
                  ~description:
                    ((if e.is_dir then "folder" else "file")
                    ^ if e.symlink then " · symlink" else "")
                  ((if e.is_dir then "▸ " else "  ") ^ e.name))
              entries
        in
        let empty_offset = if entries = [] then 1 else 0 in
        let actions =
          [ opt ~category:(actions_category ()) "＋ New file…";
            opt ~category:(actions_category ()) "＋ New folder…";
            opt ~category:(actions_category ())
              (tr "settings.codex.segment.search" "Search" ^ "…");
            opt ~category:(actions_category ())
              (if !hidden then "Hide hidden files"
               else "Show hidden files");
            opt ~category:(actions_category ()) (tr "app.refresh" "Refresh") ]
          @ (match clipboard with
             | Some (source, cut) ->
                 [ opt ~category:(actions_category ())
                     (tr "splitView.paste" "Paste" ^ " " ^ source
                     ^ if cut then " (cut)" else "");
                   opt ~category:(actions_category ()) "Clear clipboard" ]
             | None -> [])
          @ [ opt ~category:(actions_category ()) "Up" ]
        in
        (match
           dialog_select
             ~title:
               ("cxu " ^ tr "settings.workspace.files.explorer"
                  "File explorer"
               ^ " · "
               ^ if rel = "" then Explorer_common.root () else rel)
             ~placeholder:"Search files" (entry_options @ actions)
         with
         | None ->
             (* Esc = Up: parent folder, exit only at root *)
             if rel = "" then Ok []
             else browse (Explorer_common.parent_rel rel)
         | Some index when index < List.length entries + empty_offset ->
             if entries = [] then browse rel
             else entry_menu rel (List.nth entries index)
         | Some index -> (
             let action =
               index - List.length entries - empty_offset
             in
             let paste_offset =
               match clipboard with Some _ -> 2 | None -> 0
             in
             match action with
             | 0 -> (
                 (* web: new file here, in the current folder,
                    then open it; a nested name lands in its
                    parent folder afterwards *)
                 match prompt_required ~title:"New file name" () with
                 | None -> browse rel
                 | Some name -> (
                     match Explorer_common.create_file rel name with
                     | Ok created ->
                         edit_file created;
                         browse (Explorer_common.parent_rel created)
                     | Error message ->
                         dialog_alert ~title:"New file" ~message ();
                         browse rel))
             | 1 -> (
                 match prompt_required ~title:"New folder name" () with
                 | None -> browse rel
                 | Some name -> (
                     match Explorer_common.create_folder rel name with
                     | Ok created -> browse created
                     | Error message ->
                         dialog_alert ~title:"New folder" ~message ();
                         browse rel))
             | 2 -> (
                 match prompt_required ~title:"Search files" () with
                 | None -> browse rel
                 | Some query -> (
                     match
                       dialog_loading ~title:"Search"
                         (fun () ->
                           Explorer_common.search_with_status
                             ~hidden:!hidden query)
                     with
                     | None -> browse rel
                     | Some (Error message) ->
                         dialog_alert ~title:"Search" ~message ();
                         browse rel
                     | Some (Ok (hits, note)) -> (
                         (match note with
                          | Some n ->
                              dialog_alert ~title:"Search" ~message:n ()
                          | None -> ());
                         match
                           dialog_select ~title:"Search results"
                             ((if hits = [] then
                                 [ opt
                                     ("No matching files for: " ^ query) ]
                               else [])
                             @ List.map
                                 (fun (e : Explorer_common.entry) ->
                                   opt
                                     ~description:
                                       ((if e.is_dir then "folder"
                                         else "file")
                                       ^ if e.symlink then " · symlink"
                                         else "")
                                     e.rel)
                                 hits
                             @ [ opt (back_label ()) ])
                         with
                         | Some i when i < List.length hits ->
                             let hit = List.nth hits i in
                             if hit.is_dir then browse hit.rel
                             else
                               (* opening from search goes through
                                  the same preview as the tree *)
                               (match
                                  dialog_select ~title:hit.rel
                                    [ opt "Open (preview)";
                                      opt (tr "settings.theme.edit" "Edit");
                                      opt (back_label ()) ]
                                with
                                | Some 0 ->
                                    show_result_async hit.rel
                                      (fun () -> (Explorer_common.preview_lines
                                         hit.rel))
                                    |> ignore;
                                    browse rel
                                | Some 1 ->
                                    edit_file hit.rel;
                                    browse rel
                                | _ -> browse rel)
                         | _ -> browse rel)))
             | 3 ->
                 hidden := not !hidden;
                 browse rel
             | 4 -> browse rel
             | 5 when paste_offset = 2 -> (
                 match Explorer_common.paste_into rel with
                 | Ok _ as ok ->
                     show_result_async "Paste" (fun () -> (result_of ok)) |> ignore;
                     browse rel
                 | Error _ as err ->
                     show_result_async "Paste" (fun () -> (result_of err)) |> ignore;
                     browse rel)
             | 6 when paste_offset = 2 ->
                 Explorer_common.clear_clipboard ();
                 browse rel
             | _ ->
                 if rel = "" then Ok []
                 else browse (Explorer_common.parent_rel rel)))
  in
  browse ""

(* ---------- /cxu-theme: theme panel ---------- *)

let pending_theme_request : Json.t option ref = ref None

let theme_panel () =
  let keep_current = ref None in
  let keep_filter = ref "" in
  let rec loop () =
    match
      dialog_loading ~title:"cxu theme"
        (fun () ->
          ( Cxu_theme_common.load_store (),
            Cxu_theme_common.all_themes (),
            (* Current follows cli.json theme.name, the shared
               host entry: a later /theme pick means no cxu
               theme is current here (last selection wins). *)
            Cxu_theme_common.active_theme_id () ))
    with
    | None -> Ok []
    | Some (store, themes, active_id) ->
    let current_index =
      let rec go i = function
        | [] -> None
        | (t : Cxu_theme_common.theme) :: _
          when active_id = Some t.id ->
            Some i
        | _ :: rest -> go (i + 1) rest
      in
      go 0 themes
    in
    let theme_option (t : Cxu_theme_common.theme) =
      let active = active_id = Some t.id in
      let installed = Cxu_theme_common.is_installed store t in
      let marks =
        (if active then
           "✓ " ^ tr "themeQuickSwitcher.current" "Current"
         else if installed then
           tr "settings.plugins.installed" "installed"
         else tr "settings.theme.notInstalled" "not installed")
        ^ Printf.sprintf " · ●%s ●%s ●%s" t.preview_primary
            t.preview_secondary t.preview_background
      in
      opt ~category:t.source
        ~description:(marks ^ " — " ^ t.description) t.name
    in
    let options =
      List.map theme_option themes
      @ [
          opt ~category:(actions_category ())
            (tr "settings.theme.showPalette" "Show palette" ^ "…");
          opt ~category:(actions_category ())
            (tr "settings.appearance.system" "System"
             ^ " · "
             ^ tr "settings.appearance.theme" "Theme"
             ^ (if
                  active_id <> None
                  && store.theme_mode = Some "system"
                then
                  " ("
                  ^ tr "themeQuickSwitcher.current" "Current"
                  ^ ": "
                  ^ Option.value active_id ~default:"?"
                  ^ ")"
                else ""));
          opt ~category:(actions_category ())
            (tr "themeQuickSwitcher.terminal" "Terminal"
             ^ ": "
             ^ (if store.terminal_mode = "web" then
                  tr "themeQuickSwitcher.followWeb" "Follow WEB"
                else tr "themeQuickSwitcher.cliDefault" "CLI default")
             ^ "…");
          opt ~category:(actions_category ())
            (tr "settings.theme.importTheme" "Import theme" ^ "…");
          opt ~category:(actions_category ())
            (tr "settings.theme.exportThemes" "Export themes" ^ "…");
          opt ~category:(actions_category ())
            (tr "settings.theme.deleteCustomTheme"
               "Delete custom theme"
             ^ "…");
          opt ~category:(actions_category ())
            (tr "settings.theme.restorePrevious"
               "Restore previous theme");
          opt ~category:(actions_category ())
            (tr "settings.theme.install" "Install" ^ "…");
          opt ~category:(actions_category ())
            (tr "settings.theme.remove" "Remove" ^ "…");
          opt ~category:(actions_category ())
            ~description:
              (match active_id with
               | Some id -> "cxu: " ^ id
               | None ->
                   "/theme: "
                   ^ Option.value
                       (Cxu_theme_common.cli_theme_name ())
                       ~default:"(unset)")
            (tr "settings.theme.themeStatus" "Theme status");
        ]
    in
    (* Every theme action goes through here: the host theme
       request is computed from the pre-exec state (restore
       target, delete/remove-current fallback, import's last
       theme), exec runs, and only on success is the pending
       request set -- screen and cli.json can no longer
       diverge, and a failed exec never repaints. *)
    let apply_theme name arg =
      let request = Cxu_theme_common.theme_request name arg in
      match
        dialog_loading
          ~title:(tr "settings.appearance.theme" "Theme")
          (fun () -> theme_exec_args name [ arg ])
      with
      | None -> loop ()
      | Some (Ok lines) ->
          pending_theme_request := request;
          (* Ok lines each become a host toast (only the
             last was visible); show_result dialogs them *)
          show_result
            (tr "settings.appearance.theme" "Theme")
            (Ok lines)
      | Some (Error message) ->
          dialog_alert
            ~title:(tr "settings.appearance.theme" "Theme")
            ~message ();
          loop ()
    in
    let apply_theme_args name args =
      let request =
        Cxu_theme_common.theme_request name
          (String.concat " " args)
      in
      match
        dialog_loading
          ~title:(tr "settings.appearance.theme" "Theme")
          (fun () -> theme_exec_args name args)
      with
      | None -> loop ()
      | Some (Ok lines) ->
          pending_theme_request := request;
          show_result_async (tr "settings.appearance.theme" "Theme")
            (fun () -> (Ok lines))
          |> ignore;
          loop ()
      | Some (Error message) ->
          dialog_alert
            ~title:(tr "settings.appearance.theme" "Theme")
            ~message ();
          loop ()
    in
    let choice, typed =
      dialog_select_full
        ~title:("cxu " ^ tr "settings.appearance.theme" "Theme")
        ~placeholder:(tr "settings.theme.searchThemes" "Search themes")
        ?current:
          (match !keep_current with
           | Some _ as kept -> kept
           | None -> current_index)
        ~filter:!keep_filter options
    in
    keep_filter := typed;
    (match choice with
     | Some index -> keep_current := Some index
     | None -> ());
    match choice with
    | None -> Ok []
    | Some index when index < List.length themes ->
        let theme = List.nth themes index in
        apply_theme "cxu-theme" theme.id
    | Some index -> (
        let pick_theme title candidates =
          let current =
            let rec go i = function
              | [] -> None
              | (t : Cxu_theme_common.theme) :: _
                when active_id = Some t.id ->
                  Some i
              | _ :: rest -> go (i + 1) rest
            in
            go 0 candidates
          in
          match
            dialog_select ~title ?current
              (List.map theme_option candidates)
          with
          | Some i -> Some (List.nth candidates i)
          | None -> None
        in
        match index - List.length themes with
        | 0 -> (
            match
              pick_theme
                (tr "settings.theme.showPalette" "Show palette")
                themes
            with
            | None -> loop ()
            | Some theme ->
                show_result_async theme.name
                  (fun () -> (theme_exec_args "cxu-theme-show" [ theme.id ]))
                |> ignore;
                loop ())
        | 1 -> (
            (* system sub-panel marks the current mode/value *)
            let resolved =
              Option.value store.current
                ~default:"official-light"
            in
            let options =
              [
                opt
                  ~description:
                    (tr "settings.appearance.systemDescription"
                       "Follow OS light/dark preference."
                     ^ if
                         active_id <> None
                         && store.theme_mode = Some "system"
                       then
                         " · "
                         ^ tr "themeQuickSwitcher.current" "Current"
                         ^ ": " ^ resolved
                       else "")
                  (tr "settings.appearance.system" "System");
                opt
                  ~description:
                    (if active_id = Some "official-black" then
                       tr "themeQuickSwitcher.current" "Current"
                     else "")
                  (tr "settings.appearance.dark" "Dark");
                opt
                  ~description:
                    (if active_id = Some "official-light" then
                       tr "themeQuickSwitcher.current" "Current"
                     else "")
                  (tr "settings.appearance.light" "Light");
              ]
            in
            match
              dialog_select
                ~title:
                  (tr "settings.appearance.system" "System"
                   ^ " · "
                   ^ tr "settings.appearance.theme" "Theme")
                ?current:
                  (if
                     active_id <> None
                     && store.theme_mode = Some "system"
                   then Some 0
                   else current_index |> Option.map (fun _ -> 0)
                        |> fun _ -> None)
                options
            with
            | None -> loop ()
            | Some 0 -> apply_theme "cxu-theme-system" ""
            | Some 1 -> apply_theme "cxu-theme-system" "dark"
            | Some _ -> apply_theme "cxu-theme-system" "light")
        | 2 -> (
            match
              dialog_select
                ~title:
                  (tr "themeQuickSwitcher.terminal" "Terminal")
                ?current:
                  (Some
                     (if store.terminal_mode = "web" then 1 else 0))
                [
                  opt
                    ~description:
                      (tr "settings.theme.terminalCliHint"
                         "embedded terminal keeps fixed CLI colours"
                       ^ if store.terminal_mode = "cli" then
                           " · "
                           ^ tr "themeQuickSwitcher.current"
                               "Current"
                         else "")
                    (tr "themeQuickSwitcher.cliDefault"
                       "CLI default");
                  opt
                    ~description:
                      (tr "settings.theme.terminalWebHint"
                         "embedded terminal follows the cxu theme"
                       ^ if store.terminal_mode = "web" then
                           " · "
                           ^ tr "themeQuickSwitcher.current"
                               "Current"
                         else "")
                    (tr "themeQuickSwitcher.followWeb"
                       "Follow WEB");
                ]
            with
            | None -> loop ()
            | Some mode ->
                let mode = [| "cli"; "web" |].(mode) in
                apply_theme "cxu-theme-mode" mode)
        | 3 -> (
            match
              prompt_required
                ~title:
                  (tr "settings.theme.importTheme" "Import theme")
                ~description:
                  (tr "settings.theme.importSwitchHint"
                     "The imported theme is installed and \
                      switched to immediately.")
                ~placeholder:"~/my-theme.json" ()
            with
            | None -> loop ()
            | Some path ->
                if
                  dialog_confirm
                    ~title:
                      (tr "settings.theme.importTheme"
                         "Import theme")
                    ~message:
                      (tr "settings.theme.importSwitchHint"
                         "The imported theme is installed and \
                          switched to immediately.")
                    ()
                then
                  apply_theme_args "cxu-theme-import" [ path ]
                else loop ())
        | 4 -> (
            (* export: pick one theme or all, confirm overwrite *)
            let candidates = themes in
            match
              dialog_select
                ~title:
                  (tr "settings.theme.exportThemes"
                     "Export themes")
                (opt ~category:(actions_category ())
                   (tr "settings.theme.exportAll" "Export all themes")
                 :: List.map theme_option candidates)
            with
            | None -> loop ()
            | Some choice -> (
                let id =
                  if choice = 0 then "all"
                  else (List.nth candidates (choice - 1)).id
                in
                match
                  prompt_required
                    ~title:
                      (tr "settings.theme.exportThemes"
                         "Export themes")
                    ~placeholder:"~/cxu-themes.json" ()
                with
                | None -> loop ()
                | Some path ->
                    let expanded =
                      Cxu_theme_common.expand_home path
                    in
                    if
                      (not (Sys.file_exists expanded))
                      || dialog_confirm ~danger:true
                           ~title:
                             (tr "settings.theme.exportThemes"
                                "Export themes")
                           ~message:
                             (Printf.sprintf "%s %s?"
                                (tr "settings.theme.overwrite"
                                   "Overwrite")
                                expanded)
                           ()
                    then
                      apply_theme_args "cxu-theme-export"
                        [ id; path; "--force" ]
                    else loop ()))
        | 5 -> (
            (* delete lists custom themes only *)
            match
              pick_theme
                (tr "settings.theme.deleteCustomTheme"
                   "Delete custom theme")
                store.custom
            with
            | None -> loop ()
            | Some theme ->
                if
                  dialog_confirm ~danger:true
                    ~title:
                      (tr "settings.theme.deleteCustomTheme"
                         "Delete custom theme")
                    ~message:
                      (trv "settings.theme.deleteAria"
                         [ ("name", theme.name) ]
                         ("Delete " ^ theme.name ^ "?"))
                    ()
                then
                  apply_theme_args "cxu-theme-delete" [ theme.id ]
                else loop ())
        | 6 -> apply_theme "cxu-theme-restore" ""
        | 7 -> (
            (* install: one not-yet-installed theme at a time *)
            let candidates =
              List.filter
                (fun t ->
                  not (Cxu_theme_common.is_installed store t))
                themes
            in
            match
              pick_theme
                (tr "settings.theme.install" "Install")
                candidates
            with
            | None -> loop ()
            | Some theme ->
                apply_theme_args "cxu-theme-install" [ theme.id ])
        | 8 -> (
            (* remove: one removable (non-default, installed)
               theme at a time *)
            let candidates =
              List.filter
                (fun t ->
                  Cxu_theme_common.is_installed store t
                  && not
                       (List.mem t.id
                          Cxu_theme_common.default_installed_ids))
                themes
            in
            match
              pick_theme (tr "settings.theme.remove" "Remove")
                candidates
            with
            | None -> loop ()
            | Some theme ->
                if
                  dialog_confirm ~danger:true
                    ~title:(tr "settings.theme.remove" "Remove")
                    ~message:
                      (Printf.sprintf "%s %s?"
                         (tr "settings.theme.remove" "Remove")
                         theme.name)
                    ()
                then
                  apply_theme_args "cxu-theme-remove" [ theme.id ]
                else loop ())
        | _ ->
            show_result_async
              (tr "settings.theme.themeStatus" "Theme status")
              (fun () -> (theme_exec_args "cxu-theme-status" []))
            |> ignore;
            loop ())
  in
  loop ()

(* ---------- /cxu-lang: language panel ---------- *)

let lang_panel () =
  let current = Cxu_lang_common.current_locale () in
  let pinned = Cxu_lang_common.env_locale () in
  let options =
    List.map
      (fun (code, label) ->
        opt
          ~description:
            (code
             ^ (if code = current then
                  " · " ^ tr "settings.relay.active" "Active"
                else "")
             ^ match pinned with
               | Some pinned when pinned = code ->
                   " · OPENCODE_LOCALE"
               | _ -> "")
          label)
      Cxu_lang_common.locale_options
  in
  let current_index =
    let rec go i = function
      | [] -> None
      | (code, _) :: _ when code = current -> Some i
      | _ :: rest -> go (i + 1) rest
    in
    go 0 Cxu_lang_common.locale_options
  in
  match
    dialog_select
      ~title:("cxu lang · " ^ tr "app.language" "Language")
      ?current:current_index options
  with
  | None -> Ok []
  | Some index ->
      let code, _label =
        List.nth Cxu_lang_common.locale_options index
      in
      (* exec reports the OPENCODE_LOCALE pin itself; the
         panel must not claim a live switch it cannot make *)
      (match
         dialog_loading ~title:"cxu lang"
           (fun () -> lang_exec_args "cxu-lang" [ code ])
       with
       (* Ok lines each become a host toast; show_result
          keeps multi-line results readable in one dialog *)
       | Some result -> show_result "cxu lang" result
       | None -> Ok [])

(* ---------- /cxu-splitview: split panel (cxu builtin) ---------- *)

let pending_layout_request : Json.t option ref = ref None

(* No state pre-write: the host applies the layout request
   and writes split-view.json back from the layout it
   actually reached (stateFile), so a no-op (preset with no
   peer, pick cancelled, focus with no split) never leaves
   the stored state claiming a split that is not on screen.
   The label rides along so the host toasts only when the
   layout really changed. *)
let split_layout ?label value =
  pending_layout_request :=
    Some
      (Json.Object
         ([
            ("split", Json.String value);
            ( "frontendRenderer",
              Json.String
                (Filename.concat
                   (Filename.dirname Sys.executable_name)
                   "frontend") );
            ("stateFile", Json.String (Split_common.state_path ()));
          ]
         @
         match label with
         | Some label -> [ ("label", Json.String label) ]
         | None -> []))

let split_actions () =
  let state = Split_common.read_state () in
  let on = state.on in
  let rows_layout =
    state.direction = "up" || state.direction = "down"
  in
  [
    ( tr "splitView.splitRight" "Split right"
      ^ " · "
      ^ tr "splitView.chooseConversation" "choose conversation",
      "pick-right", false );
    ( tr "splitView.splitLeft" "Split left"
      ^ " · "
      ^ tr "splitView.chooseConversation" "choose conversation",
      "pick-left", false );
    ( tr "splitView.splitUp" "Split up"
      ^ " · "
      ^ tr "splitView.chooseConversation" "choose conversation",
      "pick-up", false );
    ( tr "splitView.splitDown" "Split down"
      ^ " · "
      ^ tr "splitView.chooseConversation" "choose conversation",
      "pick-down", false );
    (tr "splitView.toggle" "Toggle split", "toggle", false);
    ( tr "splitView.focusOther" "Focus other pane",
      "focus", not on );
    ( tr "splitView.maximizePane" "Maximize pane",
      "maximize", (not on) || state.maximized );
    ( tr "splitView.restorePane" "Restore pane",
      "restore", (not on) || not state.maximized );
    (tr "splitView.reverse" "Reverse Views", "reverse", not on);
    ( tr "splitView.presetColumns" "Two columns",
      "preset-columns", false );
    ( tr "splitView.presetRows" "Two rows",
      "preset-rows", false );
    ( tr "splitView.growMain" "Grow main pane",
      "resize-grow", not on );
    ( tr "splitView.shrinkMain" "Shrink main pane",
      "resize-shrink", not on );
    ( tr "splitView.scrollUp" "Scroll other pane up",
      "scroll-up", not on );
    ( tr "splitView.scrollDown" "Scroll other pane down",
      "scroll-down", not on );
    ( tr "splitView.closeLeft" "Close Left View",
      "close-left", (not on) || rows_layout );
    ( tr "splitView.closeRight" "Close Right View",
      "close-right", (not on) || rows_layout );
    (tr "splitView.closePane" "Close pane", "close-live", not on);
    ( tr "splitView.separate" "Separate View"
      ^ " ("
      ^ tr "splitView.closeSplit" "close split"
      ^ ")",
      "close", not on );
  ]

let splitview_panel () =
  match
    dialog_loading ~title:"cxu splitview"
      (fun () -> (Split_common.read_state (), split_actions ()))
  with
  | None -> Ok []
  | Some (state, actions) ->
  let status =
    Printf.sprintf "%s: %s · %s · %s %d%% · %s%s"
      (tr "splitView.status" "Split view")
      (if state.on then tr "splitView.on" "on"
       else tr "splitView.off" "off")
      state.direction
      (tr "splitView.ratio" "ratio") state.ratio
      (if state.session = "" then
         tr "splitView.noSession" "no other session"
       else state.session)
      (if state.maximized then
         " · " ^ tr "splitView.maximizePane" "Maximize pane"
       else "")
  in
  match
    dialog_select ~title:("cxu " ^ tr "splitView.status" "Split view")
      (* status row stays visible (host dialog-select drops
         disabled rows, original semantics); selecting it
         is a no-op. Disabled actions below are dropped by
         the host the same way. *)
      (opt ~description:status status
       :: List.map
            (fun (label, _, disabled) -> opt ~disabled label)
            actions)
  with
  | None -> Ok []
  | Some 0 -> Ok []
  | Some index ->
      let label, value, disabled =
        List.nth actions (index - 1)
      in
      if disabled then Ok []
      else begin
        split_layout ~label value;
        (* host toasts [label] only if the layout changed *)
        Ok []
      end

(* ---------- cxu-access (user 2026-12-25) ----------
   Permission presets copied from cxu web (shared
   permissionPresets): readonlyAsk / workspaceAsk (default)
   / fullAsk / dangerBypass (confirm word BYPASS).
   Mapping onto opencode's own permission system, no new
   engine: preset rules go into opencode.json "permission"
   (config hot-reload picks them up same session), the
   prompt/autoaccept mode goes to cli.json
   session.permissions and live via the host run_permission
   hook; the chosen preset id persists in cli.json
   cxu.access for the panel marker + footer indicator.
   Only the managed action keys below are touched; other
   user permission rules are preserved. Explicit deny rules
   still win in dangerBypass (safeguards remain active). *)
let pending_permission_request : string option ref = ref None

(* Plugin tools that subsume native categories must follow the
   same preset, or the preset is a lie when they are installed:
   sa_vm_run covers read/write/patch/shell/webfetch in one tool
   and swarm spawns worker sessions that write. The host
   asserts the sub-action as the permission resource, so the
   risky sub-actions ask exactly where their native twins ask
   (run_host like shell, http_fetch like webfetch, deletes and
   worker spawn/land like shell), reads/writes keep the preset's
   edit/read level, and readonly denies both tools outright
   (they also leave the model surface). savm-safe is separate:
   its checked categories block in every preset, including
   dangerBypass, as the bypass description already states. *)
let access_ask_actions actions =
  Json.Object
    (List.map (fun action -> (action, Json.String "ask")) actions)

let access_sa_vm_ask =
  access_ask_actions
    [ "run_host"; "http_fetch"; "delete_file"; "safe_delete" ]

let access_sa_vm_full_ask =
  access_ask_actions
    [
      "run_host"; "http_fetch"; "delete_file"; "safe_delete";
      "write_file"; "edit_file"; "apply_patch"; "copy_file";
      "move_file"; "move_file_with_imports"; "extract_to_file";
      "add_import"; "organize_imports"; "rename_symbol";
    ]

let access_swarm_ask =
  access_ask_actions
    [
      "workflow.agent"; "workflow.parallel"; "pool.land"; "land";
      "pool.kill"; "pool.retire"; "config.set";
    ]

let access_presets =
  [
    ( "readonlyAsk", "🔒 Read-only + ask",
      "Analyze and inspect files. Writes and risky actions \
       require changing permissions.",
      "prompt",
      [
        ("*", Json.String "ask"); ("read", Json.String "allow");
        ("grep", Json.String "allow");
        ("glob", Json.String "allow");
        ("edit", Json.String "deny"); ("shell", Json.String "deny");
        ("external_directory", Json.String "deny");
        ("sa_vm_run", Json.String "deny");
        ("swarm", Json.String "deny");
      ] );
    ( "workspaceAsk", "📁 Workspace write + ask",
      "Default. Allows workspace edits while commands, \
       network, and extra paths request approval.",
      "prompt",
      [
        ("edit", Json.String "allow"); ("shell", Json.String "ask");
        ("external_directory", Json.String "ask");
        ("webfetch", Json.String "ask");
        ("sa_vm_run", access_sa_vm_ask);
        ("swarm", access_swarm_ask);
      ] );
    ( "fullAsk", "🔓 Full access + ask",
      "Allows broad filesystem access, while still asking \
       before sensitive actions.",
      "prompt",
      [
        ("edit", Json.String "ask"); ("shell", Json.String "ask");
        ("external_directory", Json.String "allow");
        ("webfetch", Json.String "ask");
        ("sa_vm_run", access_sa_vm_full_ask);
        ("swarm", access_swarm_ask);
      ] );
    ( "dangerBypass", "⚠ Safe bypass with full access",
      "Full local access without per-action approval \
       prompts; configured command safeguards remain active.",
      "autoaccept", [] );
  ]

let access_managed_keys =
  [ "*"; "read"; "grep"; "glob"; "edit"; "shell";
    "external_directory"; "webfetch"; "sa_vm_run"; "swarm" ]

let access_cli_path () =
  Filename.concat (Cxu_common.config_dir ()) "cli.json"

let access_current () =
  match Cxu_common.read_json_file (access_cli_path ()) with
  | Some json -> (
      match Json.find "cxu" json with
      | Some cxu -> (
          match Json.find "access" cxu with
          | Some (Json.String id)
            when List.exists
                   (fun (preset, _, _, _, _) -> preset = id)
                   access_presets ->
              id
          | _ -> "workspaceAsk")
      | None -> "workspaceAsk")
  | None -> "workspaceAsk"

(* relay client icons (user 2026-12-26): each external CLI
   turned on via /cxu-relay-<cli> on shows its icon in the
   info bar, like savmtool/memory. State file is small and
   stat-cached so the slot poll stays cheap. *)
let relay_indicator_cache = ref (0.0, "")

let relay_indicator () =
  let path = Cxu_common.relay_clients_state_path () in
  let mtime =
    try (Unix.stat path).Unix.st_mtime with Unix.Unix_error _ -> 0.0
  in
  let cached_mtime, cached = !relay_indicator_cache in
  if mtime = cached_mtime then cached
  else begin
    let icons = Cxu_common.relay_clients_indicator () in
    relay_indicator_cache := (mtime, icons);
    icons
  end

let access_indicator () =
  let access =
    match access_current () with
    | "readonlyAsk" -> "🔒"
    | "fullAsk" -> "🔓"
    | "dangerBypass" -> "⚠"
    (* workspace tier: single-width muted symbol instead of
       the saturated yellow folder block, which dominated
       the info-bar status group (user 2026-12-28) *)
    | _ -> "⌂"
  in
  match relay_indicator () with
  | "" -> access
  | icons -> access ^ " " ^ icons

let access_write_json path json =
  Cxu_common.mkdir_p (Filename.dirname path);
  let oc = open_out_bin path in
  output_string oc (Json.to_string_pretty json ^ "\n");
  close_out oc

let access_apply (id, _label, _desc, mode, rules) =
  (* opencode.json permission rules (hot-reloaded) *)
  let config_path = Cxu_common.opencode_config_path () in
  let config =
    Option.value (Cxu_common.read_json_file config_path)
      ~default:(Json.Object [])
  in
  let existing =
    match Json.find "permission" config with
    | Some (Json.Object fields) ->
        List.filter
          (fun (key, _) -> not (List.mem key access_managed_keys))
          fields
    | _ -> []
  in
  let permission = Json.Object (existing @ rules) in
  access_write_json config_path
    (Cxu_common.set_field "permission" permission config);
  (* cli.json: session.permissions mode + cxu.access preset *)
  let cli_path = access_cli_path () in
  let cli =
    Option.value (Cxu_common.read_json_file cli_path)
      ~default:(Json.Object [])
  in
  let session =
    match Json.find "session" cli with
    | Some (Json.Object _ as s) -> s
    | _ -> Json.Object []
  in
  let cxu =
    match Json.find "cxu" cli with
    | Some (Json.Object _ as c) -> c
    | _ -> Json.Object []
  in
  let cli =
    Cxu_common.set_field "session"
      (Cxu_common.set_field "permissions" (Json.String mode)
         session)
      cli
  in
  let cli =
    Cxu_common.set_field "cxu"
      (Cxu_common.set_field "access" (Json.String id) cxu)
      cli
  in
  access_write_json cli_path cli;
  pending_permission_request := Some mode

let access_panel () =
  let current = access_current () in
  let options =
    List.map
      (fun (id, label, desc, _mode, _rules) ->
        (* current marker first: appended to the long
           description it was truncated off-screen and the
           panel showed no current preset (pty 2026-12-26) *)
        opt
          ~description:
            ((if id = current then "✓ current · " else "")
            ^ desc)
          ((if id = current then "✓ " else "") ^ label))
      access_presets
  in
  let current_index =
    let rec go i = function
      | [] -> None
      | (id, _, _, _, _) :: _ when id = current -> Some i
      | _ :: rest -> go (i + 1) rest
    in
    go 0 access_presets
  in
  match
    dialog_select ~title:"cxu access · permission preset"
      ?current:current_index options
  with
  | None -> Ok []
  | Some index -> (
      let preset = List.nth access_presets index in
      let id, label, _desc, _mode, _rules = preset in
      if id = "dangerBypass" && id <> current then
        match
          dialog_prompt ~title:"Safe bypass with full access"
            ~description:
              "Type BYPASS to confirm: full local access \
               without per-action approval prompts. \
               Configured command safeguards (explicit deny \
               rules) remain active."
            ~placeholder:"BYPASS" ()
        with
        | Some text when String.trim text = "BYPASS" ->
            access_apply preset;
            Ok [ "cxu access: " ^ label ]
        | _ -> Ok [ "cxu access: cancelled" ]
      else begin
        access_apply preset;
        Ok [ "cxu access: " ^ label ]
      end)

(* ---------- cxu-save (user 2026-12-29) ----------
   Save mode: compaction (auto/manual/overflow, the existing
   triggers -- no new threshold) summarizes with a cheap
   model the user picks, instead of the chat model. Default
   off, per session, never persisted: the choice lives in
   this plugin process (mirror below, for the $ indicator)
   and in the host's in-memory registry (dispatch_result
   compactionModel), keyed by session id. Restart or a new
   session starts off. The chat model never changes.

   Custom provider/model typed by hand is a first-class
   entry, any model name allowed (never a whitelist): the
   provider must resolve somewhere -- cxu relay entry,
   opencode.json provider, or the host catalog/config
   (provider.exists) -- and enabling is gated on a real
   minimal probe call through host routing (model.probe,
   dialog_loading, Esc cancels). A failed probe refuses to
   enable, error verbatim: a save model that cannot answer
   would otherwise refuse compaction mid-session. A model
   that vanishes after enabling hits the host's visible
   compaction refusal asking to re-pick here. *)
let pending_compaction_request : string option ref = ref None

(* Call limit （对话次数上限） + rotate switch （到达上限新开
   session id), user 2026-12-29: the provider caps cumulative
   calls per model per session (100 measured; switching
   model continues). Default off, default value 80. At
   limit-2 (turn boundary) the host compacts in place with
   the cheap save model (current model when none set) and
   continues the same UI session; rotate off (default) keeps
   the same upstream session id, rotate on mints a fresh
   upstream session id internally. Host state is truth
   (save.status); the tables below mirror it for the
   indicator/panel. *)
let pending_call_limit_request : string option ref = ref None
let pending_rotate_request : string option ref = ref None

let save_by_session : (string, string) Hashtbl.t = Hashtbl.create 8
let save_limit_by_session : (string, int) Hashtbl.t = Hashtbl.create 8
let save_rotate_by_session : (string, bool) Hashtbl.t = Hashtbl.create 8
let save_count_by_session : (string, int) Hashtbl.t = Hashtbl.create 8
let save_sync_at : (string, float) Hashtbl.t = Hashtbl.create 8

let save_current () =
  Hashtbl.find_opt save_by_session (current_session_id ())

let save_limit_current () =
  Hashtbl.find_opt save_limit_by_session (current_session_id ())

let save_rotate_current () =
  Option.value
    (Hashtbl.find_opt save_rotate_by_session (current_session_id ()))
    ~default:false

let save_count_current () =
  Option.value
    (Hashtbl.find_opt save_count_by_session (current_session_id ()))
    ~default:0

(* Refresh the mirror from host truth (throttled: the slot
   poll renders the indicator several times a second). *)
let save_sync ?(force = false) () =
  let session_id = current_session_id () in
  if session_id <> "" then
    let now = Unix.gettimeofday () in
    let stale =
      force
      ||
      match Hashtbl.find_opt save_sync_at session_id with
      | Some at -> now -. at >= 0.5
      | None -> true
    in
    if stale then begin
      Hashtbl.replace save_sync_at session_id now;
      match save_status ~session_id () with
      | Ok json ->
          (match Json.find "saveModel" json with
           | Some (Json.String model) ->
               Hashtbl.replace save_by_session session_id model
           | _ -> Hashtbl.remove save_by_session session_id);
          (match Json.find "limit" json with
           | Some (Json.Number raw) -> (
               match int_of_string_opt raw with
               | Some n ->
                   Hashtbl.replace save_limit_by_session session_id n
               | None -> Hashtbl.remove save_limit_by_session session_id)
           | _ -> Hashtbl.remove save_limit_by_session session_id);
          (match Json.find "rotate" json with
           | Some (Json.Bool rotate) ->
               Hashtbl.replace save_rotate_by_session session_id rotate
           | _ -> ());
          (match Json.find "count" json with
           | Some (Json.Number raw) -> (
               match int_of_string_opt raw with
               | Some n ->
                   Hashtbl.replace save_count_by_session session_id n
               | None -> ())
           | _ -> ())
      | Error _ -> ()
    end

let save_indicator () =
  save_sync ();
  let count_limit =
    match save_limit_current () with
    | Some limit ->
        Some (Printf.sprintf "%d/%d" (save_count_current ()) limit)
    | None -> None
  in
  match (save_current (), count_limit) with
  | Some _, Some text -> "$ " ^ text
  | Some _, None -> "$"
  | None, Some text -> text
  | None, None -> ""

let save_limit_status_text () =
  match save_limit_current () with
  | Some limit ->
      Printf.sprintf
        "call limit on · %d/%d (per model, this session; \
         rotate upstream session id %s)"
        (save_count_current ()) limit
        (if save_rotate_current () then "on" else "off")
  | None -> "call limit off"

let save_status_text () =
  save_sync ~force:true ();
  (match save_current () with
   | Some model ->
       "cxu save: on · $ " ^ model
       ^ " (compaction only, this session; /cxu-save off to disable)"
   | None ->
       "cxu save: off (compaction uses the chat/compaction-agent \
        model; /cxu-save on to pick a cheap summary model)")
  ^ " · " ^ save_limit_status_text ()

let save_parse text =
  let text = String.trim text in
  match String.index_opt text '/' with
  | Some at when at > 0 && at < String.length text - 1 ->
      let provider = String.sub text 0 at in
      let model =
        String.sub text (at + 1) (String.length text - at - 1)
      in
      if String.trim provider = "" || String.trim model = "" then None
      else Some (provider, model)
  | _ -> None

let save_relay_entries () =
  try
    Cxu_common.active_providers (Cxu_common.load_store ())
    |> List.concat_map (fun provider ->
           Cxu_common.groups_of provider
           |> List.map (fun group ->
                  ( Cxu_common.entry_id provider group,
                    provider,
                    group )))
  with _ -> []

let save_config_providers () =
  match
    Cxu_common.read_json_file (Cxu_common.opencode_config_path ())
  with
  | Some config -> (
      match Cxu_common.get "provider" config with
      | Some (Json.Object fields) -> fields
      | _ -> [])
  | None -> []

(* Where does this provider resolve? Relay entries sync into
   opencode.json first so the host route exists; config and
   host catalog/config are checked as-is. The model name is
   never checked against a list. *)
let save_provider_source provider =
  if
    List.exists
      (fun (entry, _, _) -> entry = provider)
      (save_relay_entries ())
  then begin
    ignore (Cxu_common.exec_args "cxu-sync" []);
    Some "cxu relay"
  end
  else if List.mem_assoc provider (save_config_providers ()) then
    Some "opencode.json"
  else
    match provider_exists ~provider_id:provider () with
    | Ok json -> (
        match Json.find "exists" json with
        | Some (Json.Bool true) ->
            Some
              (match Json.find "source" json with
               | Some (Json.String source) -> source
               | _ -> "host")
        | _ -> None)
    | Error _ -> None

type save_probe_result =
  | Save_probe_ok of int (* latency ms *)
  | Save_probe_failed of string

(* Validate + probe. Runs inside dialog_loading: sync, the
   provider.exists round-trip and the probe call are all
   slow-path work that must not freeze the panel. *)
let save_probe model_text =
  match save_parse model_text with
  | None ->
      Save_probe_failed
        ("expected provider/model (got '" ^ model_text ^ "')")
  | Some (provider, model) -> (
      match save_provider_source provider with
      | None ->
          Save_probe_failed
            (Printf.sprintf
               "provider '%s' not found in cxu relay, \
                opencode.json, or the host catalog/config; \
                refusing to enable save mode with %s. Check \
                the provider id (the model name itself is \
                unrestricted)."
               provider model_text)
      | Some _source -> (
          match
            model_probe ~provider_id:provider ~model_id:model
              ~session_id:(current_session_id ()) ()
          with
          | Error message ->
              Save_probe_failed ("probe failed: " ^ message)
          | Ok json -> (
              let latency =
                match Json.find "latencyMs" json with
                | Some (Json.Number raw) ->
                    Option.value (int_of_string_opt raw) ~default:0
                | _ -> 0
              in
              match Json.find "ok" json with
              | Some (Json.Bool true) -> Save_probe_ok latency
              | _ ->
                  let error =
                    match Json.find "error" json with
                    | Some (Json.String message) -> message
                    | _ -> "probe failed without an error message"
                  in
                  Save_probe_failed
                    (Printf.sprintf
                       "probe to %s failed after %dms:\n%s"
                       model_text latency error))))

let save_probe_loading model_text =
  dialog_loading ~title:"cxu save · testing model"
    ~message:
      ("Probing " ^ model_text
       ^ " with a minimal real call…\nEsc to cancel")
    (fun () -> save_probe model_text)

(* Test-only: report 通/不通 + latency + verbatim error,
   change nothing. *)
let save_test_only model_text =
  match save_probe_loading model_text with
  | None -> Ok [ "cxu save: test cancelled" ]
  | Some (Save_probe_ok latency) ->
      dialog_alert ~title:"cxu save · test passed"
        ~message:
          (Printf.sprintf
             "%s answered the probe in %dms. Enabling will \
              use it for compaction summaries only (chat \
              model unchanged, this session only)."
             model_text latency)
        ();
      Ok []
  | Some (Save_probe_failed message) ->
      dialog_alert ~title:"cxu save · test failed" ~message ();
      Ok []

(* Enable is probe-gated: failure refuses, verbatim. *)
let save_enable model_text =
  if current_session_id () = "" then begin
    dialog_alert ~title:"cxu save"
      ~message:
        "Open a session first: save mode is set per session \
         and is never persisted."
      ();
    Ok []
  end
  else
    match save_probe_loading model_text with
    | None -> Ok [ "cxu save: cancelled (not enabled)" ]
    | Some (Save_probe_failed message) ->
        dialog_alert ~title:"cxu save · not enabled"
          ~message:
            (message
             ^ "\n\nSave mode stays off: a summary model that \
                cannot answer would refuse compaction \
                mid-session. Fix the model/provider and test \
                again.")
          ();
        Ok []
    | Some (Save_probe_ok latency) ->
        Hashtbl.replace save_by_session (current_session_id ())
          model_text;
        pending_compaction_request := Some model_text;
        Ok
          [
            Printf.sprintf
              "cxu save: on · $ %s (probe %dms; compaction \
               only, this session, not persisted)"
              model_text latency;
          ]

let save_disable () =
  Hashtbl.remove save_by_session (current_session_id ());
  pending_compaction_request := Some "off";
  Ok [ "cxu save: off (compaction back to the chat model)" ]

let save_limit_default = 80

let save_limit_set n =
  if current_session_id () = "" then begin
    dialog_alert ~title:"cxu save"
      ~message:
        "Open a session first: the call limit is set per \
         session and is never persisted."
      ();
    Ok []
  end
  else if n < 3 || n > 10000 then
    Error
      (Printf.sprintf
         "call limit must be between 3 and 10000 (got %d); \
          the provider cap measured is 100 per model"
         n)
  else begin
    Hashtbl.replace save_limit_by_session (current_session_id ()) n;
    pending_call_limit_request := Some (string_of_int n);
    Ok
      [
        Printf.sprintf
          "cxu save: call limit on · %d/%d (per model, this \
           session; at %d the %s compacts in place%s)"
          (save_count_current ()) n (n - 2)
          (match save_current () with
           | Some model -> "cheap model " ^ model
           | None -> "current model (no save model set)")
          (if save_rotate_current () then
             ", then a fresh upstream session id"
           else ", same upstream session id");
      ]
  end

let save_limit_off () =
  Hashtbl.remove save_limit_by_session (current_session_id ());
  pending_call_limit_request := Some "off";
  Ok [ "cxu save: call limit off" ]

let save_rotate_set on =
  Hashtbl.replace save_rotate_by_session (current_session_id ()) on;
  pending_rotate_request := Some (if on then "on" else "off");
  (* Turning rotate off also clears any upstream session id
     override already installed, through the generic SDK
     hook: requests go back to the real session id. Turning
     it on does not rotate immediately -- the host rotates
     through the same registry right after the limit
     compaction, before the turn's next model call. *)
  if not on then
    ignore
      (clear_upstream_session_id ~session_id:(current_session_id ()) ());
  Ok
    [
      (if on then
         "cxu save: 到达上限新开 session id on (after the \
          limit compaction a fresh upstream session id is \
          used internally; same UI session and conversation, \
          count resets)"
       else
         "cxu save: 到达上限新开 session id off (limit \
          compaction stays in place under the same upstream \
          session id; if the main model still reports the \
          per-model limit, switch model to continue)");
    ]

(* Model picker candidates: cxu relay groups, opencode.json
   models, then the host catalog's available enabled models
   (model.list, /model caliber). Each row carries its
   provider as the dialog category so the list groups by
   provider and the filter searches provider/model/name. *)
let save_candidates () =
  let relay =
    save_relay_entries ()
    |> List.concat_map (fun (entry, provider, group) ->
           Cxu_common.get_strings "models" group
           |> List.map (fun model ->
                  ( entry ^ "/" ^ model,
                    "cxu relay",
                    "cxu relay · "
                    ^ Cxu_common.provider_id provider ^ "/"
                    ^ Cxu_common.group_id group )))
  in
  let config =
    save_config_providers ()
    |> List.concat_map (fun (provider, entry) ->
           match Cxu_common.get "models" entry with
           | Some (Json.Object models) ->
               List.map
                 (fun (model, _) ->
                   (provider ^ "/" ^ model, "opencode.json", provider))
                 models
           | _ -> [])
  in
  let catalog =
    match model_list () with
    | Ok json -> (
        match Json.find "models" json with
        | Some (Json.Array models) ->
            List.filter_map
              (fun entry ->
                match
                  ( Json.find "providerID" entry,
                    Json.find "modelID" entry )
                with
                | Some (Json.String provider), Some (Json.String model)
                  ->
                    let provider_name =
                      match Json.find "providerName" entry with
                      | Some (Json.String name) when name <> "" -> name
                      | _ -> provider
                    in
                    let name =
                      match Json.find "name" entry with
                      | Some (Json.String name) when name <> "" ->
                          name ^ " · catalog"
                      | _ -> "catalog"
                    in
                    Some (provider ^ "/" ^ model, name, provider_name)
                | _ -> None)
              models
        | _ -> [])
    | Error _ -> []
  in
  let seen = Hashtbl.create 256 in
  List.filter
    (fun (model, _, _) ->
      if Hashtbl.mem seen model then false
      else begin
        Hashtbl.replace seen model ();
        true
      end)
    (relay @ config @ catalog)

let save_about () =
  dialog_alert ~title:"cxu save · about"
    ~message:
      "Save mode sends compaction summaries (auto, manual \
       /compact, and overflow -- the existing triggers, no \
       new threshold) to a cheap model you pick, instead of \
       the chat model. The chat model never changes.\n\n\
       Default off, per session, never persisted: set it \
       again in each session you want it in; a restart \
       clears it. The $ indicator shows while it is on, and \
       the compaction divider names the model that \
       summarized.\n\n\
       Custom provider/model is unrestricted -- any model \
       name, no whitelist -- as long as the provider \
       resolves in cxu relay, opencode.json, or the host \
       catalog/config. Enabling first probes the model with \
       a minimal real call; a failed probe refuses to \
       enable, error verbatim.\n\n\
       Notes: a small-window cheap model shrinks the \
       summary request by flattening older exchanges (the \
       omission is marked in the request, history is not \
       silently dropped). Free models judge prompt shape: \
       the probe and the summary use the compaction shape, \
       which a free gateway may reject -- that error is \
       shown verbatim, never swallowed. If the model later \
       disappears, compaction refuses visibly and asks you \
       to re-pick here instead of silently billing the \
       chat model.\n\n\
       Call limit （对话次数上限， default off, default 80): \
       the provider caps cumulative calls per model in one \
       session (100 measured; switching model continues, \
       in-place compaction does not reset the provider \
       tally). Counting is per session per model, one per \
       chat step plus summary calls. At limit-2, before the \
       next turn, the cheap save model (the current model \
       when no save model is set -- shown in the panel) \
       compacts in place and the same conversation \
       continues; the count resets. Rotate switch \
       （到达上限新开 session id， default off): off keeps the \
       same upstream session id -- if the main model still \
       reports the per-model limit after compaction, switch \
       model to continue; on mints a fresh upstream session \
       id internally after compaction (same UI session, \
       count resets). A failed summary is shown in the \
       transcript and stays in this session, history \
       intact."
    ();
  Ok []

(* After picking/typing a model: test button + enable gate. *)
let rec save_model_actions model_text =
  match
    dialog_select
      ~title:("cxu save · " ^ model_text)
      [
        opt ~description:"probe first; a failed probe refuses"
          "▶ Test & enable";
        opt ~description:"probe only, change nothing" "Test only";
        opt (back_label ());
      ]
  with
  | Some 0 -> save_enable model_text
  | Some 1 ->
      ignore (save_test_only model_text);
      save_model_actions model_text
  | _ -> save_panel ()

and save_limit_panel () =
  save_sync ~force:true ();
  let current = save_limit_current () in
  match
    dialog_select ~current:1 ~title:"cxu save · 对话次数上限 call limit"
      [
        opt ~disabled:true
          ~description:
            "provider cap 100 per model per session (measured); \
             switching model continues"
          (match current with
           | Some limit ->
               Printf.sprintf "Status: on · %d/%d" (save_count_current ())
                 limit
           | None -> "Status: off");
        opt
          ~description:
            (Printf.sprintf
               "at limit-2 compact in place with %s, same session"
               (match save_current () with
                | Some model -> "cheap model " ^ model
                | None -> "the current model (no save model set)"))
          (match current with
           | Some limit -> Printf.sprintf "Turn on / change value (now %d)…" limit
           | None ->
               Printf.sprintf "Turn on (default %d)…" save_limit_default);
        opt ~disabled:(current = None)
          ~description:"no automatic limit compaction" "Turn off";
        opt
          ~description:
            (if save_rotate_current () then
               "on: fresh upstream session id after compaction, \
                same UI session, count resets"
             else
               "off: same upstream session id; if the main model \
                still reports the limit, switch model")
          (trv "cxu.save.rotate"
             [
               ( "state",
                 if save_rotate_current () then
                   tr "cxu.save.on" "on"
                 else tr "cxu.save.off" "off" );
             ]
             (Printf.sprintf
                "New upstream session id at limit: %s"
                (if save_rotate_current () then "on" else "off")));
        opt (back_label ());
      ]
  with
  | Some 1 -> (
      match
        dialog_prompt ~title:"对话次数上限 call limit"
          ~description:
            "Calls per model in this session before automatic \
             in-place compaction at limit-2 (provider cap \
             measured: 100 per model). Default 80."
          ~placeholder:(string_of_int save_limit_default)
          ?value:(Option.map string_of_int current) ()
        |> Option.map String.trim
      with
      | Some "" -> (
          match save_limit_set save_limit_default with
          | Ok _ as ok -> ok
          | Error _ -> save_limit_panel ())
      | Some text -> (
          match int_of_string_opt text with
          | Some n -> (
              match save_limit_set n with
              | Ok _ as ok -> ok
              | Error message ->
                  dialog_alert ~title:"cxu save" ~message ();
                  save_limit_panel ())
          | None ->
              dialog_alert ~title:"cxu save"
                ~message:("expected a number (got '" ^ text ^ "')") ();
              save_limit_panel ())
      | None -> save_limit_panel ())
  | Some 2 -> save_limit_off ()
  | Some 3 ->
      ignore (save_rotate_set (not (save_rotate_current ())));
      save_limit_panel ()
  | _ -> save_panel ()

and save_panel () =
  (* Host truth first (user 2026-12-29): explicit status rows
     always render -- save on/off + compaction model, call
     limit on/off + value + count, rotate on/off. Status and
     Turn off rows are never disabled: disabled rows can be
     hidden by the dialog, which once left an enabled save
     mode with no visible way to turn it off. *)
  save_sync ~force:true ();
  let current = save_current () in
  let status =
    match current with
    | Some model ->
        trv "cxu.save.statusOn" [ ("model", model) ]
          ("Status: on · $ " ^ model)
    | None -> tr "cxu.save.statusOff" "Status: off"
  in
  let limit_status =
    match save_limit_current () with
    | Some limit ->
        Printf.sprintf "call limit on · %d/%d · rotate %s"
          (save_count_current ()) limit
          (if save_rotate_current () then "on" else "off")
    | None ->
        Printf.sprintf "call limit off · count %d · rotate %s"
          (save_count_current ())
          (if save_rotate_current () then "on" else "off")
  in
  match
    dialog_select ~current:2
      ~title:(tr "cxu.save.title" "cxu save · cheap compaction model")
      [
        opt
          ~description:
            (match current with
             | Some _ ->
                 tr "cxu.save.scope"
                   "compaction only · this session · not persisted"
             | None ->
                 "未开启：选下方 Choose model 设置省钱模型，再 Test & enable · not on: choose a model below")
          status;
        opt
          ~description:
            "host status · /cxu-save off always works"
          limit_status;
        opt
          ~description:
            (tr "cxu.save.chooseDesc"
               "catalog enabled + cxu relay + opencode.json, \
                or custom provider/model")
          (tr "cxu.save.chooseModel" "Choose model…");
        opt
          ~description:
            (match current with
             | Some model -> "probe " ^ model ^ " again"
             | None -> "未设置模型：先 Choose model · no model set yet")
          (tr "cxu.save.testCurrent" "Test current model");
        opt
          ~description:
            (tr "cxu.save.turnOffDesc"
               "compaction back to the chat model")
          (tr "cxu.save.turnOff" "Turn off save mode");
        opt
          ~description:
            (match save_limit_current () with
             | Some limit ->
                 Printf.sprintf
                   "on · %d/%d per model; at %d compact in place%s"
                   (save_count_current ()) limit (limit - 2)
                   (if save_rotate_current () then
                      " + new upstream session id"
                    else ", same upstream session id")
             | None ->
                 Printf.sprintf
                   "off · provider cap 100/model/session; default %d"
                   save_limit_default)
          (tr "cxu.save.callLimit" "Call limit…");
        opt
          ~description:
            (if save_rotate_current () then
               "on: fresh upstream session id after limit \
                compaction, same UI session"
             else
               "off: same upstream session id after limit \
                compaction (default)")
          (trv "cxu.save.rotate"
             [
               ( "state",
                 if save_rotate_current () then
                   tr "cxu.save.on" "on"
                 else tr "cxu.save.off" "off" );
             ]
             (Printf.sprintf "New upstream session id at limit: %s"
                (if save_rotate_current () then "on" else "off")));
        opt (tr "cxu.save.about" "About save mode");
      ]
  with
  | Some 1 -> save_limit_panel ()
  | Some 0 | Some 2 -> (
      (* List first (user 2026-12-29): existing models grouped
         by provider with filter search; the custom
         provider/model entry is the first row, not a bare
         input box. *)
      let candidates = save_candidates () in
      match
        dialog_select
          ~title:(tr "cxu.save.chooseTitle" "cxu save · choose model")
          ~placeholder:(tr "cxu.save.filter" "filter models")
          (opt
             ~category:(tr "cxu.save.customCategory" "Custom")
             ~description:
               (tr "cxu.save.customDesc"
                  "any provider/model, unrestricted name")
             (tr "cxu.save.custom" "✎ Custom provider/model…")
           :: List.map
                (fun (model, source, category) ->
                  opt ~category ~description:source model)
                candidates)
      with
      | Some 0 -> (
          match
            dialog_prompt ~title:"Custom provider/model"
              ~description:
                "Any provider/model. The provider must exist in \
                 cxu relay, opencode.json, or the host \
                 catalog/config; the model name is unrestricted. \
                 Enabling probes it first."
              ~placeholder:"provider/model"
              ?value:current ()
            |> Option.map String.trim
          with
          | Some text when text <> "" -> (
              match save_parse text with
              | Some _ -> save_model_actions text
              | None ->
                  dialog_alert ~title:"cxu save"
                    ~message:
                      ("expected provider/model (got '" ^ text ^ "')")
                    ();
                  save_panel ())
          | _ -> save_panel ())
      | Some index ->
          save_model_actions
            (let model, _, _ = List.nth candidates (index - 1) in
             model)
      | None -> save_panel ())
  | Some 3 -> (
      match current with
      | Some model ->
          ignore (save_test_only model);
          save_panel ()
      | None -> save_panel ())
  | Some 4 -> save_disable ()
  | Some 5 -> save_limit_panel ()
  | Some 6 ->
      ignore (save_rotate_set (not (save_rotate_current ())));
      save_panel ()
  | Some 7 ->
      ignore (save_about ());
      save_panel ()
  | _ -> Ok []

(* /cxu-save [on [provider/model]|off|status|provider/model] *)
let save_command input =
  let raw = String.trim (Option.value input ~default:"") in
  let word, rest =
    match String.index_opt raw ' ' with
    | Some at ->
        ( String.lowercase_ascii (String.sub raw 0 at),
          String.trim
            (String.sub raw (at + 1) (String.length raw - at - 1)) )
    | None -> (String.lowercase_ascii raw, "")
  in
  match word with
  | "on" when rest = "" ->
      save_sync ~force:true ();
      (match save_current () with
       | Some _ -> ()
       | None ->
           dialog_toast ~title:"cxu save" ~variant:"warning"
             "未开启：先设置省钱模型，再 Test & enable (not on yet: choose a model first)");
      save_panel ()
  | "" -> save_panel ()
  | "on" -> (
      match save_parse rest with
      | Some _ -> save_enable rest
      | None ->
          Error
            ("usage: /cxu-save on provider/model (got '" ^ rest
             ^ "')"))
  | "off" -> save_disable ()
  | "status" -> Ok [ save_status_text () ]
  | "limit" -> (
      save_sync ~force:true ();
      match String.lowercase_ascii rest with
      | "" | "status" -> Ok [ "cxu save: " ^ save_limit_status_text () ]
      | "off" -> save_limit_off ()
      | "on" -> save_limit_set save_limit_default
      | text -> (
          let text =
            if String.starts_with ~prefix:"on " text then
              String.trim (String.sub text 3 (String.length text - 3))
            else text
          in
          match int_of_string_opt text with
          | Some n -> save_limit_set n
          | None ->
              Error
                ("usage: /cxu-save limit on [n]|off|status (got '"
                 ^ rest ^ "')")))
  | "rotate" -> (
      save_sync ~force:true ();
      match String.lowercase_ascii rest with
      | "on" -> save_rotate_set true
      | "off" -> save_rotate_set false
      | "" | "status" ->
          Ok
            [
              "cxu save: 到达上限新开 session id "
              ^ (if save_rotate_current () then "on" else "off");
            ]
      | _ -> Error ("usage: /cxu-save rotate on|off (got '" ^ rest ^ "')"))
  | _ -> (
      match save_parse raw with
      | Some _ -> save_enable raw
      | None ->
          Error
            ("usage: /cxu-save on [provider/model]|off|status|\
              limit on [n]|limit off|rotate on|off (got '" ^ raw
             ^ "')"))

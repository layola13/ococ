(* cxu panels: the whole cxu plugin surface is six slash
   commands, each opening a real in-TUI panel flow (host
   ui.dialog select/prompt/confirm over the session). No
   per-action slash commands, no exit/re-enter, no help-text
   stubs. Data semantics follow the cxu web UI
   (codex-react-ui): provider -> groups -> keys/models,
   protocol/key-mode/ratio per group. *)
open Plugin_sdk

let opt ?description ?category title =
  dialog_option ?description ?category title

(* Errors must be visible in-panel: returning Error here was
   swallowed by every [|> ignore] call site, making failures
   look like success. Alert and settle Ok. *)
let show_result title = function
  | Ok lines ->
      dialog_alert ~title ~message:(String.concat "\n" lines) ();
      Ok []
  | Error message ->
      dialog_alert ~title:(title ^ " failed") ~message ();
      Ok []

let prompt_required ~title ?description ?placeholder ?value
    ?(secret = false) () =
  match
    dialog_prompt ~title ?description ?placeholder ?value ~secret ()
  with
  | Some text when String.trim text <> "" -> Some (String.trim text)
  | _ -> None

(* ---------- /cxu-replay: relay provider panel ---------- *)

(* Field-by-field edit form: every web-UI field listed with
   its current value; enums/bools picked, others prompted.
   No key=value shorthand, no hidden fields. *)
let field_value_text json field =
  match Json.find field json with
  | None | Some Json.Null -> "(empty)"
  | Some (Json.String value) ->
      if field = "apiKey" then Cxu_common.mask_key value
      else if value = "" then "(empty)"
      else value
  | Some (Json.Bool b) -> string_of_bool b
  | Some (Json.Number n) -> n
  | Some (Json.Array items) ->
      let strings =
        List.filter_map
          (function Json.String s -> Some s | _ -> None)
          items
      in
      if field = "keys" then
        String.concat ", " (List.map Cxu_common.mask_key strings)
      else String.concat ", " strings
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

let edit_fields_panel ~title ~fields ~bools ~provider
    ~get_json ~apply =
  let rec loop () =
    let json = get_json () in
    match json with
    | None -> Ok []
    | Some json -> (
        let options =
          List.map
            (fun field ->
              opt ~description:(field_value_text json field) field)
            fields
          @ [ opt "Done" ]
        in
        match dialog_select ~title options with
        | None -> Ok []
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
                  dialog_select ~title:field
                    ?current:
                      (index_of current [ "true"; "false" ])
                    [ opt "true"; opt "false" ]
                with
                | Some 0 -> Some "true"
                | Some 1 -> Some "false"
                | _ -> None
              else
                match enum_options enum_field with
                | Some choices -> (
                    match
                      dialog_select ~title:field
                        ?current:(index_of current choices)
                        (List.map opt choices)
                    with
                    | Some i -> Some (List.nth choices i)
                    | None -> None)
                | None ->
                    (* secret fields: never prefill (masked text
                       would be written back as a real key);
                       empty submit keeps the current value *)
                    dialog_prompt ~title:field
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
                 | Ok _ -> ()
                 | Error message ->
                     dialog_alert ~title:"Edit failed"
                       ~message ());
                loop ()))
  in
  loop ()

let group_fields =
  Cxu_common.group_string_fields @ Cxu_common.group_numeric_fields
  @ Cxu_common.group_bool_fields @ Cxu_common.group_list_fields

let provider_fields =
  Cxu_common.provider_string_fields
  @ Cxu_common.provider_numeric_fields
  @ Cxu_common.provider_bool_fields
  @ Cxu_common.provider_list_fields

let replay_add () =
  match
    prompt_required ~title:"Add relay · name"
      ~description:"Provider instance name (web UI: 名称)"
      ~placeholder:"myrelay" ()
  with
  | None -> Ok []
  | Some name -> (
      match
        prompt_required ~title:"Add relay · base URL"
          ~description:"Upstream base URL (web UI: 接口地址)"
          ~placeholder:"https://relay.example/v1" ()
      with
      | None -> Ok []
      | Some base_url -> (
          match
            dialog_prompt ~secret:true
              ~title:"Add relay · API key"
              ~description:
                "Stored in ~/.config/opencode/cxu.json (0600), \
                 shown masked only. Empty = add keys later. \
                 Esc cancels."
              ~placeholder:"sk-..." ()
          with
          | None -> Ok []
          | Some api_key ->
          let api_key = String.trim api_key in
          match
            dialog_select ~title:"Add relay · protocol"
              (List.map
                 (fun p ->
                   opt
                     ~description:
                       (match p with
                        | "openai-response" -> "OpenAI Responses"
                        | "openai" -> "OpenAI compatible"
                        | "anthropic" -> "Anthropic Messages"
                        | _ -> "Google Gemini")
                     p)
                 Cxu_common.protocols)
          with
          | None -> Ok []
          | Some index ->
              let protocol = List.nth Cxu_common.protocols index in
              show_result "Relay created"
                (Cxu_common.exec_args "cxu-add"
                   (name :: base_url
                    ::
                    if api_key = "" then [ protocol ]
                    else [ api_key; protocol ]))))

(* Web fetched-models panel: fetch, then toggle selection
   (search via dialog filter), apply only on confirm.
   Empty group defaults to all selected, otherwise the
   current models stay selected. *)
let fetch_models_panel pid gid =
  let store = Cxu_common.load_store () in
  match Cxu_common.find_provider store pid with
  | None -> show_result "Fetch models" (Error "no provider")
  | Some provider -> (
      match Cxu_common.find_group provider gid with
      | None -> show_result "Fetch models" (Error "no group")
      | Some group -> (
          match Cxu_common.fetch_models provider group with
          | Error message ->
              show_result "Fetch models" (Error message)
          | Ok fetched ->
              let current =
                Cxu_common.get_strings "models" group
              in
              let selected = ref fetched in
              if current <> [] then
                selected :=
                  List.filter
                    (fun model -> List.mem model current)
                    fetched;
              let rec loop () =
                let options =
                  List.map
                    (fun model ->
                      opt ~category:"Fetched models"
                        ~description:
                          (if List.mem model !selected then
                             "selected"
                           else "not selected")
                        ((if List.mem model !selected then
                            "✓ "
                          else "  ")
                         ^ model))
                    fetched
                  @ [
                      opt ~category:"Actions" "Select all";
                      opt ~category:"Actions" "Select none";
                      opt ~category:"Actions"
                        (Printf.sprintf "Apply (%d selected)"
                           (List.length !selected));
                      opt ~category:"Actions" "Cancel";
                    ]
                in
                match
                  dialog_select
                    ~title:"Fetch models · toggle selection"
                    ~placeholder:"Search fetched models" options
                with
                | None -> Ok []
                | Some i when i < List.length fetched ->
                    let model = List.nth fetched i in
                    selected :=
                      (if List.mem model !selected then
                         List.filter
                           (fun item -> item <> model)
                           !selected
                       else !selected @ [ model ]);
                    loop ()
                | Some i -> (
                    match i - List.length fetched with
                    | 0 ->
                        selected := fetched;
                        loop ()
                    | 1 ->
                        selected := [];
                        loop ()
                    | 2 ->
                        show_result "Fetch models"
                          (Cxu_common.exec_args "cxu-group-set"
                             [
                               pid;
                               gid;
                               "models="
                               ^ String.concat "," !selected;
                             ])
                    | _ -> Ok [])
              in
              loop ()))

let replay_group_menu provider group =
  let pid = Cxu_common.provider_id provider in
  let gid = Cxu_common.group_id group in
  let rec loop () =
    (* refresh each round: edits must show without re-entering *)
    let store = Cxu_common.load_store () in
    let group =
      match Cxu_common.find_provider store pid with
      | Some provider ->
          Option.value (Cxu_common.find_group provider gid)
            ~default:group
      | None -> group
    in
    let models = Cxu_common.get_strings "models" group in
    let keys = Cxu_common.get_strings "keys" group in
    match
      dialog_select
        ~title:(Printf.sprintf "Group %s / %s" pid gid)
        [
          opt
            ~description:
              (Printf.sprintf "%d models: %s" (List.length models)
                 (String.concat ", " models))
            "Models";
          opt
            ~description:
              (Printf.sprintf "%d keys · mode %s · %s"
                 (List.length keys)
                 (Cxu_common.get_string_default "keyMode" "polling"
                    group)
                 (String.concat ", "
                    (List.map Cxu_common.mask_key keys)))
            "Key rotation pool";
          opt "Fetch models from upstream";
          opt "Edit group fields";
          opt "Model mapping";
          opt "Command blacklist";
          opt "Clone group";
          opt "Remove group";
          opt "Back";
        ]
    with
    | None | Some 8 -> Ok []
    | Some 0 -> (
        match
          dialog_select ~title:"Models"
            (List.map opt models
            @ [ opt "＋ Add model…"; opt "Back" ])
        with
        | None -> loop ()
        | Some i when i < List.length models ->
            if
              dialog_confirm ~title:"Remove model"
                ~message:("Remove " ^ List.nth models i ^ "?")
                ()
            then
              show_result "Models"
                (Cxu_common.exec_args "cxu-models"
                   [ pid; gid; "remove"; List.nth models i ])
              |> ignore;
            loop ()
        | Some i when i = List.length models -> (
            match
              prompt_required ~title:"Add model"
                ~placeholder:"model-id" ()
            with
            | None -> loop ()
            | Some model ->
                show_result "Models"
                  (Cxu_common.exec_args "cxu-models"
                     [ pid; gid; "add"; model ])
                |> ignore;
                loop ())
        | Some _ -> loop ())
    | Some 1 -> (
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
            @ [ opt ~category:"Actions" "＋ Add key…";
                opt ~category:"Actions" "Key mode…";
                opt ~category:"Actions" "Next key (rotate)";
                opt ~category:"Actions" "Test all keys";
                opt ~category:"Actions" "Clear pool";
                opt ~category:"Actions" "Back" ])
        with
        | Some i when i < List.length keys ->
            if
              dialog_confirm ~title:"Remove key"
                ~message:
                  ("Remove "
                  ^ Cxu_common.mask_key (List.nth keys i)
                  ^ " from the pool?")
                ()
            then
              show_result "Keys"
                (Cxu_common.exec "cxu-keys"
                   (Printf.sprintf "%s %s remove %d" pid gid
                      (i + 1)))
              |> ignore;
            loop ()
        | Some i -> (
            match i - List.length keys with
            | 0 -> (
                match
                  prompt_required ~secret:true
                    ~title:"Add key to rotation pool"
                    ~description:
                      "One key; polling rotates per request,                        single key is used as-is"
                    ~placeholder:"sk-..." ()
                with
                | None -> loop ()
                | Some key ->
                    show_result "Keys"
                      (Cxu_common.exec_args "cxu-keys"
                         [ pid; gid; "add"; key ])
                    |> ignore;
                    loop ())
            | 1 -> (
                match
                  dialog_select ~title:"Key mode"
                    [ opt ~description:"rotate per request"
                        "polling";
                      opt ~description:"random per request"
                        "random";
                      opt ~description:"first key only" "single" ]
                with
                | None -> loop ()
                | Some mode ->
                    show_result "Key mode"
                      (Cxu_common.exec "cxu-group-set"
                         (Printf.sprintf "%s %s keyMode=%s" pid
                            gid
                            [| "polling"; "random"; "single" |]
                              .(mode)))
                    |> ignore;
                    loop ())
            | 2 ->
                show_result "Next key"
                  (Cxu_common.exec "cxu-keys"
                     (Printf.sprintf "%s %s rotate" pid gid))
                |> ignore;
                loop ()
            | 3 ->
                show_result "Test keys"
                  (Cxu_common.exec "cxu-keys"
                     (Printf.sprintf "%s %s test" pid gid))
                |> ignore;
                loop ()
            | 4 ->
                if
                  dialog_confirm ~title:"Clear key pool"
                    ~message:"Remove all keys from this group?"
                    ()
                then
                  show_result "Keys"
                    (Cxu_common.exec "cxu-keys"
                       (Printf.sprintf "%s %s clear" pid gid))
                  |> ignore;
                loop ()
            | _ -> loop ())
        | None -> loop ())
    | Some 2 ->
        ignore (fetch_models_panel pid gid);
        loop ()
    | Some 3 ->
        ignore
          (edit_fields_panel ~provider:false
             ~title:(Printf.sprintf "Edit group %s / %s" pid gid)
             ~fields:group_fields
             ~bools:Cxu_common.group_bool_fields
             ~get_json:(fun () ->
               let store = Cxu_common.load_store () in
               match Cxu_common.find_provider store pid with
               | None -> None
               | Some provider ->
                   Cxu_common.find_group provider gid)
             ~apply:(fun field value ->
               Cxu_common.exec_args "cxu-group-set"
                 [ pid; gid; field ^ "=" ^ value ]));
        loop ()
    | Some 4 -> (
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
          Cxu_common.exec "cxu-group-set"
            (Printf.sprintf "%s %s modelMapping=%s" pid gid
               (String.concat ","
                  (List.map
                     (fun (a, b) -> a ^ ":" ^ b)
                     rules)))
        in
        match
          dialog_select ~title:"Model mapping"
            (List.map
               (fun (a, b) ->
                 opt ~description:("→ " ^ b) a)
               rules
            @ [ opt "＋ Add mapping…"; opt "Back" ])
        with
        | Some i when i < List.length rules ->
            if
              dialog_confirm ~title:"Remove mapping"
                ~message:
                  (let a, b = List.nth rules i in
                   a ^ " → " ^ b ^ "?")
                ()
            then
              show_result "Model mapping"
                (save
                   (List.filteri (fun j _ -> j <> i) rules))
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
                    show_result "Model mapping"
                      (save (rules @ [ (from_, to_) ]))
                    |> ignore;
                    loop ()))
        | _ -> loop ())
    | Some 5 -> (
        match
          dialog_select ~title:"Command blacklist"
            [ opt "Rules"; opt "Check a command…"; opt "Back" ]
        with
        | Some 0 ->
            show_result "Blacklist rules"
              (Cxu_common.exec "cxu-blacklist"
                 (Printf.sprintf "%s %s rules" pid gid))
            |> ignore;
            loop ()
        | Some 1 -> (
            match
              prompt_required ~title:"Check command" ()
            with
            | None -> loop ()
            | Some command ->
                show_result "Blacklist check"
                  (Cxu_common.exec_args "cxu-blacklist"
                     [ pid; gid; "check"; command ])
                |> ignore;
                loop ())
        | _ -> loop ())
    | Some 6 -> (
        match
          prompt_required ~title:"Clone group as"
            ~placeholder:(gid ^ "-copy") ()
        with
        | None -> loop ()
        | Some new_name ->
            show_result "Group cloned"
              (Cxu_common.exec_args "cxu-group-clone"
                 [ pid; gid; new_name ])
            |> ignore;
            loop ())
    | Some 7 ->
        if
          dialog_confirm ~title:"Remove group"
            ~message:(Printf.sprintf "Remove %s / %s?" pid gid)
            ()
        then
          show_result "Group removed"
            (Cxu_common.exec "cxu-group-remove"
               (Printf.sprintf "%s %s" pid gid))
        else loop ()
    | Some _ -> loop ()
  in
  loop ()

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
              opt ~category:"Groups"
                ~description:
                  (Printf.sprintf "%s · %d models · %d keys"
                     (Cxu_common.get_string_default
                        "responseProtocol" "openai-response" group)
                     (List.length
                        (Cxu_common.get_strings "models" group))
                     (List.length
                        (Cxu_common.get_strings "keys" group)))
                (Cxu_common.group_id group))
            groups
        in
        let actions =
          [
            opt ~category:"Provider" "Add group";
            opt ~category:"Provider" "Edit provider fields";
            opt ~category:"Provider" "Sync to opencode config";
            opt ~category:"Provider" "Use a model from this relay";
            opt ~category:"Provider" "Import catalog (new-api)";
            opt ~category:"Provider" "Remove provider";
            opt ~category:"Provider" "Back";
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
             | 0 -> (
                 match
                   prompt_required ~title:"Add group · name"
                     ~placeholder:"default" ()
                 with
                 | None -> loop ()
                 | Some group_name ->
                     show_result "Group added"
                       (Cxu_common.exec_args "cxu-group-add"
                          [ pid; group_name ])
                     |> ignore;
                     loop ())
             | 1 ->
                 ignore
                   (edit_fields_panel ~provider:true
                      ~title:("Edit provider " ^ pid)
                      ~fields:provider_fields
                      ~bools:Cxu_common.provider_bool_fields
                      ~get_json:(fun () ->
                        let store = Cxu_common.load_store () in
                        Cxu_common.find_provider store pid)
                      ~apply:(fun field value ->
                        Cxu_common.exec_args "cxu-set"
                          [ pid; field ^ "=" ^ value ]));
                 loop ()
             | 2 ->
                 show_result "Sync"
                   (Cxu_common.exec "cxu-sync" "")
                 |> ignore;
                 loop ()
             | 3 -> (
                 let choices =
                   List.concat_map
                     (fun group ->
                       List.map
                         (fun model ->
                           ( Cxu_common.group_id group,
                             model ))
                         (Cxu_common.get_strings "models" group))
                     groups
                 in
                 match
                   dialog_select ~title:"Use model"
                     (List.map
                        (fun (gid, model) ->
                          opt ~description:gid model)
                        choices)
                 with
                 | None -> loop ()
                 | Some i ->
                     let gid, model = List.nth choices i in
                     show_result "Active model"
                       (Cxu_common.exec_args "cxu-use"
                          [ pid; gid; model ])
                     |> ignore;
                     loop ())
             | 4 ->
                 show_result "Catalog"
                   (Cxu_common.exec "cxu-catalog" pid)
                 |> ignore;
                 loop ()
             | 5 ->
                 if
                   dialog_confirm ~title:"Remove provider"
                     ~message:("Remove relay " ^ pid ^ "?")
                     ()
                 then
                   show_result "Provider removed"
                     (Cxu_common.exec "cxu-remove" pid)
                 else loop ()
             | _ -> Ok []))
  in
  loop ()

let replay_panel () =
  let rec loop () =
    let store = Cxu_common.load_store () in
    let providers = Cxu_common.active_providers store in
    let provider_options =
      List.map
        (fun provider ->
          opt ~category:"Relays"
            ~description:
              (Printf.sprintf "%s · %d groups"
                 (Cxu_common.get_string_default "baseUrl" ""
                    provider)
                 (List.length (Cxu_common.groups_of provider)))
            (Cxu_common.provider_id provider))
        providers
    in
    let actions =
      [
        opt ~category:"Actions" "＋ Add relay";
        opt ~category:"Actions" "Sync all to opencode config";
        opt ~category:"Actions" "Gateway…";
        opt ~category:"Actions" "Request stats…";
        opt ~category:"Actions" "Trash…";
        opt ~category:"Actions" "Export profile…";
        opt ~category:"Actions" "Import profile…";
        opt ~category:"Actions" "Remove synced cxu-* entries";
      ]
    in
    match
      dialog_select ~title:"cxu replay · 中转站"
        ~placeholder:"Search relays"
        (provider_options @ actions)
    with
    | None -> Ok []
    | Some index when index < List.length providers ->
        ignore
          (replay_provider_menu (List.nth providers index));
        loop ()
    | Some index -> (
        match index - List.length providers with
        | 0 ->
            ignore (replay_add ());
            loop ()
        | 1 ->
            show_result "Sync" (Cxu_common.exec "cxu-sync" "")
            |> ignore;
            loop ()
        | 2 -> (
            match
              dialog_select ~title:"Gateway"
                [
                  opt "Status"; opt "Start"; opt "Stop";
                  opt "Enable (on)"; opt "Disable (off)";
                  opt "Back";
                ]
            with
            | Some i when i < 5 ->
                show_result "Gateway"
                  (Cxu_common.exec_args "cxu-gateway"
                     [ [| "status"; "start"; "stop"; "on"; "off" |]
                         .(i) ])
                |> ignore;
                loop ()
            | _ -> loop ())
        | 3 -> (
            match
              dialog_select ~title:"Request stats"
                [ opt "Show stats"; opt "Reset stats…"; opt "Back" ]
            with
            | Some 0 ->
                show_result "Stats"
                  (Cxu_common.exec "cxu-stats" "")
                |> ignore;
                loop ()
            | Some 1 ->
                if
                  dialog_confirm ~title:"Reset stats"
                    ~message:"Delete the request log?" ()
                then
                  show_result "Stats"
                    (Cxu_common.exec "cxu-stats-reset" "")
                  |> ignore;
                loop ()
            | _ -> loop ())
        | 4 -> (
            let trashed =
              List.filter Cxu_common.provider_trashed
                (Cxu_common.providers_of
                   (Cxu_common.load_store ()))
            in
            match
              dialog_select ~title:"Trash"
                (List.map
                   (fun provider ->
                     opt ~category:"Trashed relays"
                       (Cxu_common.provider_id provider))
                   trashed
                 @ [ opt "Back" ])
            with
            | Some i when i < List.length trashed -> (
                let pid =
                  Cxu_common.provider_id (List.nth trashed i)
                in
                match
                  dialog_select ~title:pid
                    [ opt "Restore"; opt "Delete forever…";
                      opt "Back" ]
                with
                | Some 0 ->
                    show_result "Trash"
                      (Cxu_common.exec_args "cxu-restore" [ pid ])
                    |> ignore;
                    loop ()
                | Some 1 ->
                    if
                      dialog_confirm ~title:"Delete forever"
                        ~message:
                          ("Permanently delete " ^ pid
                           ^ "? This cannot be undone.")
                        ()
                    then
                      show_result "Trash"
                        (Cxu_common.exec_args "cxu-purge" [ pid ])
                      |> ignore;
                    loop ()
                | _ -> loop ())
            | _ -> loop ())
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
                  opt "Back";
                ]
            with
            | Some kind when kind < 2 -> (
                match
                  prompt_required ~title:"Export to"
                    ~placeholder:"cxu-profile.json" ()
                with
                | None -> loop ()
                | Some path ->
                    if
                      kind = 0
                      || dialog_confirm ~title:"Export with keys"
                           ~message:
                             "This file will contain plaintext                               API keys. Continue?"
                           ()
                    then
                      show_result "Export"
                        (Cxu_common.exec_args
                           (if kind = 0 then "cxu-export"
                            else "cxu-export-keys")
                           [ path ])
                      |> ignore;
                    loop ())
            | _ -> loop ())
        | 6 -> (
            match
              prompt_required ~title:"Import profile from" ()
            with
            | None -> loop ()
            | Some path ->
                show_result "Import"
                  (Cxu_common.exec_args "cxu-import" [ path ])
                |> ignore;
                loop ())
        | 7 ->
            if
              dialog_confirm ~title:"Unsync"
                ~message:
                  "Remove all cxu-* entries from opencode config?"
                ()
            then
              show_result "Unsync"
                (Cxu_common.exec "cxu-unsync" "")
              |> ignore;
            loop ()
        | _ -> Ok [])
  in
  loop ()

(* ---------- /cxu-git: git panel ---------- *)

let git_panel () =
  let rec loop () =
    let status =
      Cxu_git_common.read_status (Cxu_git_common.cwd ())
    in
    if not status.is_repository then
      show_result "cxu git"
        (Error "The selected workspace is not a Git repository")
    else
      (* web GitReviewPanel: Staged and Changes are separate
         sections; a file in both appears in both, each row
         acting on its own section. *)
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
      let entries = rows in
      let entry_options =
        List.map
          (fun ((e : Cxu_git_common.entry), staged_row) ->
            opt
              ~category:
                (if staged_row then
                   Printf.sprintf "Staged (%d)"
                     (List.length
                        (List.filter
                           (fun (x : Cxu_git_common.entry) ->
                             x.staged)
                           status.entries))
                 else
                   Printf.sprintf "Changes (%d)"
                     (List.length
                        (List.filter
                           (fun (x : Cxu_git_common.entry) ->
                             x.unstaged || x.untracked)
                           status.entries)))
              ~description:
                (Printf.sprintf "%c%c %s" e.index_status
                   e.worktree_status
                   (if staged_row then "staged"
                    else if e.untracked then "untracked"
                    else "modified"))
              e.path)
          rows
      in
      let actions =
        [
          opt ~category:"Actions" "Commit staged…";
          opt ~category:"Actions" "Stage all";
          opt ~category:"Actions" "Unstage all";
          opt ~category:"Actions" "Branches…";
          opt ~category:"Actions" "History";
          opt ~category:"Actions" "Stash…";
          opt ~category:"Actions" "Fetch";
          opt ~category:"Actions" "Pull (ff-only)";
          opt ~category:"Actions" "Push";
        ]
      in
      match
        dialog_select
          ~title:
            ("cxu git · " ^ Cxu_git_common.branch_label status)
          ~placeholder:"Search changes"
          (entry_options @ actions)
      with
      | None -> Ok []
      | Some index when index < List.length entries -> (
          let e, staged_row = List.nth entries index in
          let dir = Cxu_git_common.cwd () in
          (* direct calls, not exec strings: paths with spaces
             must not be word-split *)
          let menu =
            [ opt "Diff";
              opt (if staged_row then "Unstage" else "Stage") ]
            @ (if staged_row then []
               else [ opt "Discard changes" ])
            @ [ opt "Back" ]
          in
          match dialog_select ~title:e.path menu with
          | Some 0 ->
              show_result ("Diff · " ^ e.path)
                (match
                   Cxu_git_common.read_diff dir (Some e.path)
                     staged_row
                 with
                 | Ok patch ->
                     Ok
                       (Cxu_git_common.patch_lines patch
                          "No textual diff for this file.")
                 | Error _ as error -> error)
              |> ignore;
              loop ()
          | Some 1 ->
              show_result "Git"
                (match
                   Cxu_git_common.mutate_paths dir
                     (if staged_row then
                        [ "restore"; "--staged"; "--" ]
                      else [ "add"; "--" ])
                     [ e.path ]
                 with
                 | Ok result ->
                     Ok (Cxu_git_common.status_result result)
                 | Error _ as error -> error)
              |> ignore;
              loop ()
          | Some 2 when not staged_row ->
              if
                dialog_confirm ~title:"Discard changes"
                  ~message:
                    (Printf.sprintf
                       "Discard changes in %s? This cannot be \
                        undone."
                       e.path)
                  ()
              then
                show_result "Git"
                  (if e.untracked then
                     match
                       ( Cxu_git_common.repo_root dir,
                         Cxu_git_common.normalize_relative e.path )
                     with
                     | Ok root, Ok relative ->
                         let target =
                           Filename.concat root relative
                         in
                         (try
                            if
                              (Unix.lstat target).Unix.st_kind
                              = Unix.S_DIR
                            then
                              ignore
                                (Sys.command
                                   (Printf.sprintf "rm -rf -- %s"
                                      (Filename.quote target)))
                            else Sys.remove target
                          with _ -> ());
                         Ok
                           (Cxu_git_common.changes_lines
                              (Cxu_git_common.read_status dir))
                     | Error _ as error, _ -> error
                     | _, (Error _ as error) -> error
                   else
                     match
                       Cxu_git_common.mutate_paths dir
                         [ "restore"; "--worktree"; "--" ]
                         [ e.path ]
                     with
                     | Ok result ->
                         Ok (Cxu_git_common.status_result result)
                     | Error _ as error -> error)
                |> ignore;
              loop ()
          | _ -> loop ())
      | Some index -> (
          match index - List.length entries with
          | 0 -> (
              (* web: message + Amend checkbox; disabled with
                 nothing staged unless amend *)
              match
                dialog_select ~title:"Commit"
                  [ opt "Commit staged…"; opt "Amend last commit…";
                    opt "Back" ]
              with
              | Some amend_index when amend_index < 2 -> (
                  let amend = amend_index = 1 in
                  let has_staged =
                    List.exists
                      (fun (e : Cxu_git_common.entry) -> e.staged)
                      status.entries
                  in
                  if (not has_staged) && not amend then begin
                    dialog_alert ~title:"Commit"
                      ~message:"Nothing staged to commit" ();
                    loop ()
                  end
                  else
                    match
                      prompt_required ~title:"Commit message"
                        ~placeholder:"feat: …" ()
                    with
                    | None -> loop ()
                    | Some message ->
                        show_result "Commit"
                          (match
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
                           | Error _ as error -> error)
                        |> ignore;
                        loop ())
              | _ -> loop ())
          | 1 ->
              show_result "Git"
                (Cxu_git_common.exec "cxu-git-stage-all" "")
              |> ignore;
              loop ()
          | 2 ->
              show_result "Git"
                (Cxu_git_common.exec "cxu-git-unstage-all" "")
              |> ignore;
              loop ()
          | 3 -> (
              (* web: local+remote list, current marked,
                 checkout/delete only where allowed *)
              let dir = Cxu_git_common.cwd () in
              let branches =
                match Cxu_git_common.read_branches dir with
                | Ok (_, branches) -> branches
                | Error _ -> []
              in
              match
                dialog_select ~title:"Branches"
                  ~placeholder:"Search branches"
                  (List.map
                     (fun (b : Cxu_git_common.branch) ->
                       opt
                         ~category:
                           (if b.remote then "Remote" else "Local")
                         ~description:
                           (Printf.sprintf "%s%s%s" b.short_sha
                              (if b.current then " · current"
                               else "")
                              (if b.upstream <> "" then
                                 " → " ^ b.upstream
                               else ""))
                         ((if b.current then "● " else "  ")
                         ^ b.name))
                     branches
                  @ [ opt ~category:"Actions" "＋ Create branch…";
                      opt ~category:"Actions" "Back" ])
              with
              | Some i when i < List.length branches -> (
                  let b = List.nth branches i in
                  let menu =
                    (if b.current || b.remote then []
                     else [ opt "Checkout" ])
                    @ (if b.current || b.remote then []
                       else [ opt "Delete"; opt "Force delete" ])
                    @ [ opt "Back" ]
                  in
                  match dialog_select ~title:b.name menu with
                  | Some 0 when not (b.current || b.remote) ->
                      show_result "Checkout"
                        (Cxu_git_common.exec "cxu-git-checkout"
                           b.name)
                      |> ignore;
                      loop ()
                  | Some action
                    when (not (b.current || b.remote))
                         && action < 3 ->
                      let force = action = 2 in
                      if
                        dialog_confirm ~title:"Delete branch"
                          ~message:
                            (Printf.sprintf "Delete %s%s?" b.name
                               (if force then " (force)" else ""))
                          ()
                      then
                        show_result "Branch"
                          (match
                             Cxu_git_common.mutate dir
                               [ "branch";
                                 (if force then "-D" else "-d");
                                 b.name ]
                           with
                           | Ok result ->
                               Ok
                                 (Cxu_git_common.status_result
                                    result)
                           | Error _ as error -> error)
                        |> ignore;
                      loop ()
                  | _ -> loop ())
              | Some i when i = List.length branches -> (
                  match
                    prompt_required ~title:"New branch name" ()
                  with
                  | None -> loop ()
                  | Some branch ->
                      show_result "Branch"
                        (Cxu_git_common.exec
                           "cxu-git-branch-create" branch)
                      |> ignore;
                      loop ())
              | _ -> loop ())
          | 4 -> (
              (* web: limit 80, select commit to view its diff *)
              match
                Cxu_git_common.read_history
                  (Cxu_git_common.cwd ()) 80
              with
              | Error message ->
                  dialog_alert ~title:"History" ~message ();
                  loop ()
              | Ok commits -> (
                  match
                    dialog_select ~title:"History"
                      ~placeholder:"Search commits"
                      (List.map
                         (fun (c : Cxu_git_common.commit) ->
                           opt
                             ~description:
                               (Printf.sprintf "%s · %s · %s"
                                  c.short_sha c.author
                                  (Cxu_git_common.format_time
                                     c.timestamp))
                             c.subject)
                         commits
                      @ [ opt "Back" ])
                  with
                  | Some i when i < List.length commits ->
                      let c = List.nth commits i in
                      show_result
                        (c.short_sha ^ " · " ^ c.subject)
                        (match
                           Cxu_git_common.read_show
                             (Cxu_git_common.cwd ()) c.sha
                         with
                         | Ok patch ->
                             Ok
                               (Cxu_git_common.patch_lines patch
                                  "No commit diff available.")
                         | Error _ as error -> error)
                      |> ignore;
                      loop ()
                  | _ -> loop ()))
          | 5 -> (
              (* web: per-entry Apply/Pop/Drop by index;
                 cancelling the push prompt must not stash *)
              let dir = Cxu_git_common.cwd () in
              let entries =
                match Cxu_git_common.read_stash dir with
                | Ok entries -> entries
                | Error _ -> []
              in
              match
                dialog_select ~title:"Stash"
                  (List.map
                     (fun (e : Cxu_git_common.stash_entry) ->
                       opt ~category:"Stash entries"
                         ~description:e.subject e.ref_)
                     entries
                  @ [ opt ~category:"Actions" "Push…";
                      opt ~category:"Actions"
                        "Push incl. untracked…";
                      opt ~category:"Actions" "Back" ])
              with
              | Some i when i < List.length entries -> (
                  let e = List.nth entries i in
                  match
                    dialog_select ~title:e.ref_
                      [ opt "Apply"; opt "Pop"; opt "Drop";
                        opt "Back" ]
                  with
                  | Some action when action < 3 ->
                      let verb =
                        [| "apply"; "pop"; "drop" |].(action)
                      in
                      if
                        action < 2
                        || dialog_confirm ~title:"Drop stash"
                             ~message:
                               (Printf.sprintf
                                  "Drop %s? This cannot be undone."
                                  e.ref_)
                             ()
                      then
                        show_result "Stash"
                          (match
                             Cxu_git_common.mutate dir
                               [ "stash"; verb;
                                 Printf.sprintf "stash@{%d}"
                                   e.index ]
                           with
                           | Ok result ->
                               Ok
                                 (Cxu_git_common.status_result
                                    result)
                           | Error _ as error -> error)
                        |> ignore;
                      loop ()
                  | _ -> loop ())
              | Some i when i < List.length entries + 2 -> (
                  let include_untracked =
                    i = List.length entries + 1
                  in
                  match
                    dialog_prompt ~title:"Stash message"
                      ~placeholder:"wip (empty = no message)" ()
                  with
                  | None -> loop ()
                  | Some message ->
                      let message = String.trim message in
                      show_result "Stash"
                        (match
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
                         | Error _ as error -> error)
                      |> ignore;
                      loop ())
              | _ -> loop ())
          | 6 ->
              show_result "Fetch"
                (Cxu_git_common.exec "cxu-git-fetch" "")
              |> ignore;
              loop ()
          | 7 ->
              show_result "Pull"
                (Cxu_git_common.exec "cxu-git-pull" "")
              |> ignore;
              loop ()
          | 8 -> (
              match
                dialog_select ~title:"Push"
                  [ opt "Push";
                    opt "Push and set upstream (-u origin HEAD)";
                    opt "Back" ]
              with
              | Some 0 ->
                  show_result "Push"
                    (Cxu_git_common.exec "cxu-git-push" "")
                  |> ignore;
                  loop ()
              | Some 1 ->
                  show_result "Push"
                    (Cxu_git_common.exec "cxu-git-push" "-u")
                  |> ignore;
                  loop ()
              | _ -> loop ())
          | _ -> Ok [])
  in
  loop ()

(* ---------- /cxu-explorer: file panel ---------- *)

let explorer_panel () =
  let hidden = ref false in
  let clipboard : (string * bool) option ref = ref None in
  let result_of = function
    | Ok rel -> Ok [ rel ]
    | Error _ as error -> error
  in
  let rec edit_file rel =
    match Explorer_common.read_file rel with
    | Error message -> dialog_alert ~title:rel ~message ()
    | Ok content ->
        let lines =
          ref
            (if content = "" then []
             else String.split_on_char '\n' content)
        in
        let dirty = ref false in
        let rec loop () =
          let numbered =
            List.mapi
              (fun i line ->
                opt ~category:"Lines"
                  ~description:(string_of_int (i + 1))
                  (if line = "" then " " else line))
              !lines
          in
          let actions =
            [ opt ~category:"Actions" "＋ Insert line at end…";
              opt ~category:"Actions"
                (if !dirty then "Save (unsaved changes)"
                 else "Save");
              opt ~category:"Actions" "Close" ]
          in
          match
            dialog_select
              ~title:
                (rel ^ if !dirty then " · unsaved" else " · saved")
              ~placeholder:"Search lines" (numbered @ actions)
          with
          | None ->
              (* Esc on a dirty buffer must not silently drop
                 edits: confirm (Cancel default) first *)
              if
                (not !dirty)
                || dialog_confirm ~danger:true ~title:"Close"
                     ~message:
                       "Unsaved changes. Close without saving?"
                     ()
              then ()
              else loop ()
          | Some i when i < List.length !lines -> (
              match
                dialog_select
                  ~title:
                    (Printf.sprintf "%s:%d" rel (i + 1))
                  [ opt "Edit line…"; opt "Insert line after…";
                    opt "Delete line"; opt "Back" ]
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
                      dirty := true;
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
                      dirty := true;
                      loop ())
              | Some 2 ->
                  lines :=
                    List.filteri (fun j _ -> j <> i) !lines;
                  dirty := true;
                  loop ()
              | _ -> loop ())
          | Some i -> (
              match i - List.length !lines with
              | 0 -> (
                  match dialog_prompt ~title:"Insert line" () with
                  | None -> loop ()
                  | Some text ->
                      lines := !lines @ [ text ];
                      dirty := true;
                      loop ())
              | 1 -> (
                  match
                    Explorer_common.write_file rel
                      (String.concat "\n" !lines)
                  with
                  | Ok () ->
                      dirty := false;
                      dialog_alert ~title:rel
                        ~message:"Saved" ();
                      loop ()
                  | Error message ->
                      dialog_alert ~title:"Save failed" ~message ();
                      loop ())
              | _ ->
                  if
                    (not !dirty)
                    || dialog_confirm ~danger:true ~title:"Close"
                         ~message:
                           "Unsaved changes. Close without saving?"
                         ()
                  then ()
                  else loop ())
        in
        loop ()
  and entry_menu rel (e : Explorer_common.entry) =
    let menu =
      (if e.is_dir then [ opt "Open folder" ]
       else [ opt "Open (preview)"; opt "Edit" ])
      @ [ opt "Rename…"; opt "Copy"; opt "Move to…";
          opt "Delete"; opt "Back" ]
    in
    let base = if e.is_dir then 1 else 2 in
    match dialog_select ~title:e.rel menu with
    | Some 0 when e.is_dir -> browse e.rel
    | Some 0 ->
        show_result e.rel
          (Explorer_common.exec "cxu-explorer-open" e.rel)
        |> ignore;
        browse rel
    | Some 1 when not e.is_dir ->
        edit_file e.rel;
        browse rel
    | Some i when i = base -> (
        match prompt_required ~title:"Rename to" ~value:e.name () with
        | None -> browse rel
        | Some new_name ->
            show_result "Rename"
              (result_of (Explorer_common.rename_path e.rel new_name))
            |> ignore;
            browse rel)
    | Some i when i = base + 1 ->
        clipboard := Some (e.rel, false);
        dialog_alert ~title:"Copy"
          ~message:
            ("Copied " ^ e.rel ^ ". Paste inside a folder.") ();
        browse rel
    | Some i when i = base + 2 -> (
        match
          dialog_prompt ~title:"Move to folder"
            ~description:"Destination directory (empty = root)"
            ~value:rel ()
        with
        | None -> browse rel
        | Some dest ->
            show_result "Move"
              (result_of
                 (Explorer_common.move_into e.rel
                    (String.trim dest)))
            |> ignore;
            browse rel)
    | Some i when i = base + 3 ->
        if
          dialog_confirm ~title:"Delete"
            ~message:
              ("Delete " ^ e.rel ^ "? This cannot be undone.") ()
        then
          show_result "Delete"
            (result_of
               (match Explorer_common.delete_path e.rel with
                | Ok () -> Ok e.rel
                | Error _ as error -> error))
          |> ignore;
        browse rel
    | _ -> browse rel
  and browse rel =
    match Explorer_common.list_dir ~hidden:!hidden rel with
    | Error message -> Error message
    | Ok entries ->
        let entry_options =
          List.map
            (fun (e : Explorer_common.entry) ->
              opt
                ~category:(if rel = "" then "Workspace" else rel)
                ~description:(if e.is_dir then "folder" else "file")
                ((if e.is_dir then "▸ " else "  ") ^ e.name))
            entries
        in
        let actions =
          [ opt ~category:"Actions" "＋ New file…";
            opt ~category:"Actions" "＋ New folder…";
            opt ~category:"Actions" "Search…";
            opt ~category:"Actions"
              (if !hidden then "Hide hidden files"
               else "Show hidden files");
            opt ~category:"Actions" "Refresh" ]
          @ (match !clipboard with
             | Some (source, _) ->
                 [ opt ~category:"Actions"
                     ("Paste " ^ source ^ " here") ]
             | None -> [])
          @ [ opt ~category:"Actions" "Up" ]
        in
        (match
           dialog_select
             ~title:
               ("cxu explorer · "
               ^ if rel = "" then Explorer_common.root () else rel)
             ~placeholder:"Search files" (entry_options @ actions)
         with
         | None -> Ok []
         | Some index when index < List.length entries ->
             entry_menu rel (List.nth entries index)
         | Some index -> (
             let action = index - List.length entries in
             let paste_offset =
               match !clipboard with Some _ -> 1 | None -> 0
             in
             match action with
             | 0 -> (
                 (* web: new file here, in the current folder,
                    then open it *)
                 match prompt_required ~title:"New file name" () with
                 | None -> browse rel
                 | Some name -> (
                     match Explorer_common.create_file rel name with
                     | Ok created ->
                         edit_file created;
                         browse rel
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
                       Explorer_common.search ~hidden:!hidden query
                     with
                     | Error message ->
                         dialog_alert ~title:"Search" ~message ();
                         browse rel
                     | Ok hits -> (
                         match
                           dialog_select ~title:"Search results"
                             (List.map
                                (fun (e : Explorer_common.entry) ->
                                  opt
                                    ~description:
                                      (if e.is_dir then "folder"
                                       else "file")
                                    e.rel)
                                hits
                             @ [ opt "Back" ])
                         with
                         | Some i when i < List.length hits ->
                             let hit = List.nth hits i in
                             if hit.is_dir then browse hit.rel
                             else begin
                               edit_file hit.rel;
                               browse rel
                             end
                         | _ -> browse rel)))
             | 3 ->
                 hidden := not !hidden;
                 browse rel
             | 4 -> browse rel
             | 5 when paste_offset = 1 -> (
                 match !clipboard with
                 | Some (source, _) ->
                     show_result "Paste"
                       (result_of
                          (Explorer_common.copy_into source rel))
                     |> ignore;
                     browse rel
                 | None -> browse rel)
             | _ ->
                 if rel = "" then Ok []
                 else
                   let parent =
                     match String.rindex_opt rel '/' with
                     | Some i -> String.sub rel 0 i
                     | None -> ""
                   in
                   browse parent))
  in
  browse ""

(* ---------- /cxu-theme: theme panel ---------- *)

let pending_theme_request : Json.t option ref = ref None

let theme_panel () =
  let rec loop () =
    let themes = Cxu_theme_common.all_themes () in
    let options =
      List.map
        (fun (t : Cxu_theme_common.theme) ->
          opt ~category:t.source ~description:t.description
            t.name)
        themes
      @ [ opt ~category:"Actions" "Show palette…";
          opt ~category:"Actions" "System theme (dark/light)";
          opt ~category:"Actions" "Mode: cli / web…";
          opt ~category:"Actions" "Import themes…";
          opt ~category:"Actions" "Export themes…";
          opt ~category:"Actions" "Delete custom theme…";
          opt ~category:"Actions" "Restore previous theme";
          opt ~category:"Actions" "Install theme files";
          opt ~category:"Actions" "Remove installed theme files";
          opt ~category:"Actions" "Theme status" ]
    in
    match
      dialog_select ~title:"cxu theme"
        ~placeholder:"Search themes" options
    with
    | None -> Ok []
    | Some index when index < List.length themes ->
        let theme = List.nth themes index in
        pending_theme_request :=
          Cxu_theme_common.theme_request "cxu-theme" theme.id;
        Cxu_theme_common.exec "cxu-theme" theme.id
    | Some index -> (
        let pick_theme title =
          match
            dialog_select ~title
              (List.map
                 (fun (t : Cxu_theme_common.theme) ->
                   opt ~description:t.source t.name)
                 themes)
          with
          | Some i -> Some (List.nth themes i)
          | None -> None
        in
        match index - List.length themes with
        | 0 -> (
            match pick_theme "Show palette" with
            | None -> loop ()
            | Some theme ->
                show_result theme.name
                  (Cxu_theme_common.exec "cxu-theme-show"
                     theme.id)
                |> ignore;
                loop ())
        | 1 ->
            pending_theme_request :=
              Cxu_theme_common.theme_request "cxu-theme-system"
                "";
            Cxu_theme_common.exec "cxu-theme-system" ""
        | 2 -> (
            match
              dialog_select ~title:"Theme mode"
                [ opt ~description:"host CLI theme" "cli";
                  opt ~description:"cxu web theme" "web" ]
            with
            | None -> loop ()
            | Some mode ->
                let mode = [| "cli"; "web" |].(mode) in
                pending_theme_request :=
                  Cxu_theme_common.theme_request "cxu-theme-mode"
                    mode;
                Cxu_theme_common.exec "cxu-theme-mode" mode)
        | 3 -> (
            match prompt_required ~title:"Import themes from" () with
            | None -> loop ()
            | Some path ->
                show_result "Import themes"
                  (Cxu_theme_common.exec "cxu-theme-import" path)
                |> ignore;
                loop ())
        | 4 -> (
            match
              prompt_required ~title:"Export all themes to"
                ~placeholder:"cxu-themes.json" ()
            with
            | None -> loop ()
            | Some path ->
                show_result "Export themes"
                  (Cxu_theme_common.exec "cxu-theme-export"
                     ("all " ^ path))
                |> ignore;
                loop ())
        | 5 -> (
            match pick_theme "Delete custom theme" with
            | None -> loop ()
            | Some theme ->
                if
                  dialog_confirm ~title:"Delete theme"
                    ~message:("Delete " ^ theme.name ^ "?") ()
                then
                  show_result "Delete theme"
                    (Cxu_theme_common.exec "cxu-theme-delete"
                       theme.id)
                  |> ignore;
                loop ())
        | 6 ->
            pending_theme_request :=
              Cxu_theme_common.theme_request "cxu-theme-restore"
                "";
            Cxu_theme_common.exec "cxu-theme-restore" ""
        | 7 ->
            show_result "Install themes"
              (Cxu_theme_common.exec "cxu-theme-install" "")
            |> ignore;
            loop ()
        | 8 ->
            if
              dialog_confirm ~title:"Remove theme files"
                ~message:"Remove installed cxu theme files?" ()
            then
              show_result "Remove themes"
                (Cxu_theme_common.exec "cxu-theme-remove" "")
              |> ignore;
            loop ()
        | _ ->
            show_result "Theme status"
              (Cxu_theme_common.exec "cxu-theme-status" "")
            |> ignore;
            loop ())
  in
  loop ()

(* ---------- /cxu-lang: language panel ---------- *)

let lang_panel () =
  let current = Cxu_lang_common.current_locale () in
  let options =
    List.map
      (fun (code, label) ->
        opt
          ~description:
            (code ^ if code = current then " · current" else "")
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
    dialog_select ~title:"cxu lang · UI language" ?current:current_index
      options
  with
  | None -> Ok []
  | Some index ->
      let code, _label =
        List.nth Cxu_lang_common.locale_options index
      in
      Cxu_lang_common.exec "cxu-lang" code

(* ---------- /cxu-splitview: split panel (cxu builtin) ---------- *)

let pending_layout_request : Json.t option ref = ref None

let split_layout value =
  Split_common.record_action value;
  pending_layout_request :=
    Some
      (Json.Object
         [
           ("split", Json.String value);
           ( "frontendRenderer",
             Json.String
               (Filename.concat
                  (Filename.dirname Sys.executable_name)
                  "frontend") );
         ])

let split_actions =
  [
    ("Split right · choose conversation", "pick-right");
    ("Split left · choose conversation", "pick-left");
    ("Split up · choose conversation", "pick-up");
    ("Split down · choose conversation", "pick-down");
    ("Toggle split", "toggle");
    ("Focus other pane", "focus");
    ("Maximize pane", "maximize");
    ("Restore pane", "restore");
    ("Reverse views", "reverse");
    ("Two columns", "preset-columns");
    ("Two rows", "preset-rows");
    ("Grow main pane", "resize-grow");
    ("Shrink main pane", "resize-shrink");
    ("Close pane", "close-live");
    ("Separate view (close split)", "close");
  ]

let splitview_panel () =
  match
    dialog_select ~title:"cxu splitview"
      (List.map (fun (label, _) -> opt label) split_actions)
  with
  | None -> Ok []
  | Some index ->
      let label, value = List.nth split_actions index in
      split_layout value;
      Ok [ label ]

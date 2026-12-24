(* cxu panels: the whole cxu plugin surface is five slash
   commands, each opening a real in-TUI panel flow (host
   ui.dialog select/prompt/confirm over the session). No
   per-action slash commands, no exit/re-enter, no help-text
   stubs. Data semantics follow the cxu web UI
   (codex-react-ui): provider -> groups -> keys/models,
   protocol/key-mode/ratio per group. *)
open Plugin_sdk

let opt ?description ?category title =
  dialog_option ?description ?category title

let show_result title = function
  | Ok lines ->
      dialog_alert ~title ~message:(String.concat "\n" lines) ();
      Ok []
  | Error message -> Error message

let prompt_required ~title ?description ?placeholder ?value () =
  match dialog_prompt ~title ?description ?placeholder ?value () with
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
  | "promptCacheRouting" -> Some [ "auto"; "off"; "on" ]
  | "channelMode" -> Some [ "fast"; "advanced" ]
  | "stationType" ->
      Some [ "third_party"; "rich"; "charity"; "official" ]
  | _ -> None

let edit_fields_panel ~title ~fields ~bools ~get_json ~apply =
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
            let value =
              if List.mem field bools then
                match
                  dialog_select ~title:field
                    [ opt "true"; opt "false" ]
                with
                | Some 0 -> Some "true"
                | Some 1 -> Some "false"
                | _ -> None
              else
                match enum_options field with
                | Some choices -> (
                    match
                      dialog_select ~title:field
                        (List.map opt choices)
                    with
                    | Some i -> Some (List.nth choices i)
                    | None -> None)
                | None ->
                    dialog_prompt ~title:field
                      ~description:("current: " ^ current)
                      ~value:
                        (if current = "(empty)" then ""
                         else if field = "apiKey" then ""
                         else current)
                      ()
            in
            match value with
            | None -> loop ()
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
          let api_key =
            dialog_prompt ~title:"Add relay · API key"
              ~description:
                "Stored in ~/.config/opencode/cxu.json (0600), \
                 shown masked only. Empty = add keys later."
              ~placeholder:"sk-..." ()
            |> Option.value ~default:"" |> String.trim
          in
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
              let input =
                String.concat " "
                  (name :: base_url
                  ::
                  (if api_key = "" then [ protocol ]
                   else [ api_key; protocol ]))
              in
              show_result "Relay created"
                (Cxu_common.exec "cxu-add" input)))

let replay_group_menu provider group =
  let pid = Cxu_common.provider_id provider in
  let gid = Cxu_common.group_id group in
  let models = Cxu_common.get_strings "models" group in
  let keys = Cxu_common.get_strings "keys" group in
  let rec loop () =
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
          opt "Clone group";
          opt "Remove group";
          opt "Back";
        ]
    with
    | None | Some 6 -> Ok []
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
                (Cxu_common.exec "cxu-models"
                   (Printf.sprintf "%s %s remove %s" pid gid
                      (List.nth models i)))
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
                  (Cxu_common.exec "cxu-models"
                     (Printf.sprintf "%s %s add %s" pid gid
                        model))
                |> ignore;
                loop ())
        | Some _ -> loop ())
    | Some 1 -> (
        match
          prompt_required ~title:"Add key to rotation pool"
            ~description:"One key; polling/random/single per keyMode"
            ~placeholder:"sk-..." ()
        with
        | None -> loop ()
        | Some key ->
            show_result "Keys"
              (Cxu_common.exec "cxu-keys"
                 (Printf.sprintf "%s %s add %s" pid gid key))
            |> ignore;
            loop ())
    | Some 2 ->
        show_result "Fetch models"
          (Cxu_common.exec "cxu-fetch"
             (Printf.sprintf "%s %s" pid gid))
        |> ignore;
        loop ()
    | Some 3 ->
        ignore
          (edit_fields_panel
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
               Cxu_common.exec "cxu-group-set"
                 (Printf.sprintf "%s %s %s=%s" pid gid field
                    value)));
        loop ()
    | Some 4 -> (
        match
          prompt_required ~title:"Clone group as"
            ~placeholder:(gid ^ "-copy") ()
        with
        | None -> loop ()
        | Some new_name ->
            show_result "Group cloned"
              (Cxu_common.exec "cxu-group-clone"
                 (Printf.sprintf "%s %s %s" pid gid new_name))
            |> ignore;
            loop ())
    | Some 5 ->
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
                       (Cxu_common.exec "cxu-group-add"
                          (Printf.sprintf "%s %s" pid group_name))
                     |> ignore;
                     loop ())
             | 1 ->
                 ignore
                   (edit_fields_panel
                      ~title:("Edit provider " ^ pid)
                      ~fields:provider_fields
                      ~bools:Cxu_common.provider_bool_fields
                      ~get_json:(fun () ->
                        let store = Cxu_common.load_store () in
                        Cxu_common.find_provider store pid)
                      ~apply:(fun field value ->
                        Cxu_common.exec "cxu-set"
                          (Printf.sprintf "%s %s=%s" pid field
                             value)));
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
                       (Cxu_common.exec "cxu-use"
                          (Printf.sprintf "%s %s %s" pid gid
                             model))
                     |> ignore;
                     loop ())
             | 4 ->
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
    let providers = Cxu_common.providers_of store in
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
        opt ~category:"Actions" "Gateway status";
        opt ~category:"Actions" "Request stats";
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
        | 2 ->
            show_result "Gateway"
              (Cxu_common.exec "cxu-gateway" "status")
            |> ignore;
            loop ()
        | 3 ->
            show_result "Stats" (Cxu_common.exec "cxu-stats" "")
            |> ignore;
            loop ()
        | 4 ->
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
      let entries = status.entries in
      let entry_options =
        List.map
          (fun (e : Cxu_git_common.entry) ->
            opt ~category:"Changes"
              ~description:
                (Printf.sprintf "%c%c %s" e.index_status
                   e.worktree_status
                   (if e.staged then "staged"
                    else if e.untracked then "untracked"
                    else "modified"))
              e.path)
          entries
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
            (Printf.sprintf "cxu git · %s%s" status.branch
               (if status.upstream = "" then ""
                else
                  Printf.sprintf " ↑%d ↓%d" status.ahead
                    status.behind))
          ~placeholder:"Search changes"
          (entry_options @ actions)
      with
      | None -> Ok []
      | Some index when index < List.length entries -> (
          let e = List.nth entries index in
          match
            dialog_select ~title:e.path
              [
                opt "Diff";
                opt (if e.staged then "Unstage" else "Stage");
                opt "Discard changes";
                opt "Back";
              ]
          with
          | Some 0 ->
              show_result ("Diff · " ^ e.path)
                (Cxu_git_common.exec "cxu-git-diff" e.path)
              |> ignore;
              loop ()
          | Some 1 ->
              show_result "Git"
                (Cxu_git_common.exec
                   (if e.staged then "cxu-git-unstage"
                    else "cxu-git-stage")
                   e.path)
              |> ignore;
              loop ()
          | Some 2 ->
              if
                dialog_confirm ~title:"Discard changes"
                  ~message:("Discard changes to " ^ e.path ^ "?")
                  ()
              then
                show_result "Git"
                  (Cxu_git_common.exec "cxu-git-discard"
                     (e.path ^ " confirm"))
                |> ignore;
              loop ()
          | _ -> loop ())
      | Some index -> (
          match index - List.length entries with
          | 0 -> (
              match
                prompt_required ~title:"Commit message"
                  ~placeholder:"feat: …" ()
              with
              | None -> loop ()
              | Some message ->
                  show_result "Commit"
                    (Cxu_git_common.exec "cxu-git-commit"
                       message)
                  |> ignore;
                  loop ())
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
              match
                dialog_select ~title:"Branches"
                  [
                    opt "List / checkout…";
                    opt "Create branch…";
                    opt "Delete branch…";
                    opt "Back";
                  ]
              with
              | Some 0 -> (
                  match
                    prompt_required ~title:"Checkout branch"
                      ~description:
                        (String.concat "\n"
                           (match
                              Cxu_git_common.exec
                                "cxu-git-branches" ""
                            with
                            | Ok lines -> lines
                            | Error m -> [ m ]))
                      ()
                  with
                  | None -> loop ()
                  | Some branch ->
                      show_result "Checkout"
                        (Cxu_git_common.exec "cxu-git-checkout"
                           branch)
                      |> ignore;
                      loop ())
              | Some 1 -> (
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
              | Some 2 -> (
                  match
                    prompt_required ~title:"Delete branch" ()
                  with
                  | None -> loop ()
                  | Some branch ->
                      if
                        dialog_confirm ~title:"Delete branch"
                          ~message:("Delete " ^ branch ^ "?") ()
                      then
                        show_result "Branch"
                          (Cxu_git_common.exec
                             "cxu-git-branch-delete"
                             (branch ^ " confirm"))
                        |> ignore;
                      loop ())
              | _ -> loop ())
          | 4 ->
              show_result "History"
                (Cxu_git_common.exec "cxu-git-history" "30")
              |> ignore;
              loop ()
          | 5 -> (
              match
                dialog_select ~title:"Stash"
                  [
                    opt "List";
                    opt "Push…";
                    opt "Apply latest";
                    opt "Pop latest";
                    opt "Drop latest";
                    opt "Back";
                  ]
              with
              | Some 0 ->
                  show_result "Stash"
                    (Cxu_git_common.exec "cxu-git-stash" "")
                  |> ignore;
                  loop ()
              | Some 1 -> (
                  let message =
                    dialog_prompt ~title:"Stash message"
                      ~placeholder:"wip" ()
                    |> Option.value ~default:""
                  in
                  show_result "Stash"
                    (Cxu_git_common.exec "cxu-git-stash-push"
                       message)
                  |> ignore;
                  loop ())
              | Some 2 ->
                  show_result "Stash"
                    (Cxu_git_common.exec "cxu-git-stash-apply"
                       "")
                  |> ignore;
                  loop ()
              | Some 3 ->
                  show_result "Stash"
                    (Cxu_git_common.exec "cxu-git-stash-pop" "")
                  |> ignore;
                  loop ()
              | Some 4 ->
                  if
                    dialog_confirm ~title:"Drop stash"
                      ~message:"Drop the latest stash?" ()
                  then
                    show_result "Stash"
                      (Cxu_git_common.exec
                         "cxu-git-stash-drop" "confirm")
                    |> ignore;
                  loop ()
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
          | 8 ->
              show_result "Push"
                (Cxu_git_common.exec "cxu-git-push" "")
              |> ignore;
              loop ()
          | _ -> Ok [])
  in
  loop ()

(* ---------- /cxu-explorer: file panel ---------- *)

let explorer_panel () =
  let rec browse rel =
    match Explorer_common.list_dir ~hidden:false rel with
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
          [
            opt ~category:"Actions" "＋ New file…";
            opt ~category:"Actions" "＋ New folder…";
            opt ~category:"Actions" "Search…";
            opt ~category:"Actions" "Up";
          ]
        in
        (match
           dialog_select
             ~title:
               ("cxu explorer · "
               ^ if rel = "" then Explorer_common.root ()
                 else rel)
             ~placeholder:"Search files"
             (entry_options @ actions)
         with
         | None -> Ok []
         | Some index when index < List.length entries -> (
             let e = List.nth entries index in
             if e.is_dir then browse e.rel
             else
               match
                 dialog_select ~title:e.rel
                   [
                     opt "Open (preview)";
                     opt "Rename…";
                     opt "Delete";
                     opt "Back";
                   ]
               with
               | Some 0 ->
                   show_result e.rel
                     (Explorer_common.exec "cxu-explorer-open"
                        e.rel)
                   |> ignore;
                   browse rel
               | Some 1 -> (
                   match
                     prompt_required ~title:"Rename to"
                       ~value:e.name ()
                   with
                   | None -> browse rel
                   | Some new_name ->
                       show_result "Rename"
                         (Explorer_common.exec
                            "cxu-explorer-rename"
                            (e.rel ^ " " ^ new_name))
                       |> ignore;
                       browse rel)
               | Some 2 ->
                   if
                     dialog_confirm ~title:"Delete"
                       ~message:
                         ("Delete " ^ e.rel
                        ^ "? This cannot be undone.")
                       ()
                   then
                     show_result "Delete"
                       (Explorer_common.exec
                          "cxu-explorer-delete"
                          (e.rel ^ " --yes"))
                     |> ignore;
                   browse rel
               | _ -> browse rel)
         | Some index -> (
             match index - List.length entries with
             | 0 -> (
                 match
                   prompt_required ~title:"New file path"
                     ~placeholder:
                       (if rel = "" then "name.txt"
                        else rel ^ "/name.txt")
                     ()
                 with
                 | None -> browse rel
                 | Some path ->
                     show_result "New file"
                       (Explorer_common.exec
                          "cxu-explorer-new-file" path)
                     |> ignore;
                     browse rel)
             | 1 -> (
                 match
                   prompt_required ~title:"New folder path" ()
                 with
                 | None -> browse rel
                 | Some path ->
                     show_result "New folder"
                       (Explorer_common.exec
                          "cxu-explorer-new-folder" path)
                     |> ignore;
                     browse rel)
             | 2 -> (
                 match
                   prompt_required ~title:"Search files" ()
                 with
                 | None -> browse rel
                 | Some query ->
                     show_result "Search"
                       (Explorer_common.exec
                          "cxu-explorer-search" query)
                     |> ignore;
                     browse rel)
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
  let themes = Cxu_theme_common.all_themes () in
  let options =
    List.map
      (fun (t : Cxu_theme_common.theme) ->
        opt ~category:t.source ~description:t.description t.name)
      themes
    @ [
        opt ~category:"Actions" "Restore previous theme";
        opt ~category:"Actions" "Install theme files";
        opt ~category:"Actions" "Theme status";
      ]
  in
  match dialog_select ~title:"cxu theme" ~placeholder:"Search themes" options with
  | None -> Ok []
  | Some index when index < List.length themes ->
      let theme = List.nth themes index in
      pending_theme_request :=
        Cxu_theme_common.theme_request "cxu-theme" theme.id;
      Cxu_theme_common.exec "cxu-theme" theme.id
  | Some index -> (
      match index - List.length themes with
      | 0 ->
          pending_theme_request :=
            Cxu_theme_common.theme_request "cxu-theme-restore" "";
          Cxu_theme_common.exec "cxu-theme-restore" ""
      | 1 ->
          show_result "Install themes"
            (Cxu_theme_common.exec "cxu-theme-install" "")
      | _ ->
          show_result "Theme status"
            (Cxu_theme_common.exec "cxu-theme-status" ""))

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

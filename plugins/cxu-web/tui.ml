(* /cxu-web on|off|status|url [port] (user 2026-12-28). *)
open Plugin_sdk

let show_status () =
  dialog_alert ~title:"cxu-web status"
    ~message:(String.concat "\n" (Cxu_web_common.status_lines ()))
    ();
  Ok []

let turn_on port =
  let previous = Cxu_web_common.load () in
  let state =
    { Cxu_web_common.enabled = true; port;
      token = Some (Cxu_web_common.fresh_token ()) }
  in
  match Cxu_web_common.save state with
  | Error message -> Error message
  | Ok () -> (
      match Cxu_web_common.ensure_serve port with
      | Error message ->
          (* never a fake on: roll the state file back so
             status/indicator do not claim on with no serve *)
          ignore
            (Cxu_web_common.save
               { previous with
                 Cxu_web_common.enabled = false });
          dialog_toast ~title:"cxu-web" ~variant:"warning"
            "未开启：serve 启动失败，见提示修复后重试 (not on: serve failed, see details)";
          Error
            ("cxu-web NOT turned on: serve failed to start\n"
            ^ message
            ^ "\nfix the above, then /cxu-web on again")
      | Ok note ->
          (* Auto-open with token: user never copies a token
             (2026-12-30). Dialog rows are clickable: URL row
             reopens browser, copy row copies the full URL. *)
          let url = Cxu_web_common.url port in
          let opened = Cxu_web_common.open_browser url in
          let rec show () =
            match
              dialog_select ~title:"cxu-web"
                [ dialog_option
                    ~description:
                      (note
                      ^ if opened then
                          " · browser open attempted"
                        else " · click to open browser")
                    url;
                  dialog_option
                    ~description:"copy the full URL (with token)"
                    "Copy URL" ]
            with
            | Some 0 ->
                ignore (Cxu_web_common.open_browser url);
                show ()
            | Some 1 ->
                if Cxu_web_common.copy_to_clipboard url then
                  dialog_toast ~title:"cxu-web" "URL copied"
                else
                  dialog_toast ~title:"cxu-web"
                    ~variant:"warning"
                    "no clipboard tool (wl-copy/xclip/pbcopy)";
                show ()
            | _ -> ()
          in
          show ();
          Ok [])

let command args =
  let args = String.trim args in
  let lower = String.lowercase_ascii args in
  let state = Cxu_web_common.load () in
  if lower = "" || lower = "status" then show_status ()
  else if lower = "url" then
    if not state.enabled then
      Error "cxu-web is off; turn on first: /cxu-web on"
    else
      (* same self-heal as status: a dead or stale-build URL
         is not an answer *)
      match Cxu_web_common.ensure_serve state.port with
      | Ok _ -> Ok [ Cxu_web_common.url state.port ]
      | Error message ->
          Error
            ("serve is down and restart failed: " ^ message
           ^ "\nrecover: /cxu-web on (retry) or /cxu-web off")
  else if lower = "off" then
    match
      Cxu_web_common.save { state with enabled = false }
    with
    | Ok () -> Ok [ "cxu-web: off (route 404, zero presence)" ]
    | Error message -> Error message
  else if lower = "on" then turn_on state.port
  else if
    String.length lower > 3 && String.sub lower 0 3 = "on "
  then
    match
      int_of_string_opt
        (String.trim (String.sub args 3 (String.length args - 3)))
    with
    | Some port when port > 0 && port < 65536 -> turn_on port
    | _ -> Error "usage: /cxu-web on [port]"
  else Error "usage: /cxu-web on [port]|off|status|url"

let () =
  set_indicator_meta_provider (fun () ->
      [ { icon = "🌐";
          name = "cxu-web";
          meaning = "cxu web front-end on ococ serve (/cxu-web)";
          command = "/cxu-web on|off|status|url";
          state =
            (if (Cxu_web_common.load ()).enabled then "on"
             else "off") } ]);
  serve_tui
    { id = "cxu-web";
      commands =
        [ { (default_tui_command ~key:"cxu-web") with
            id = Some "cxu-web";
            title = Some "cxu-web";
            description =
              Some
                "cxu web UI on ococ serve: on [port]|off|status|url";
            slash_name = Some "cxu-web";
            slash_arguments = true;
            run =
              (fun input ->
                try
                  match input with
                  | None | Some "" -> show_status ()
                  | Some args -> command args
                with exn -> Error (Printexc.to_string exn)) } ];
      toasts = [];
      slots = [];
      slot_texts = [];
      on_cleanup = (fun () -> ()) }

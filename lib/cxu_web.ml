(* /cxu-web plugin backend surface (user 2026-12-28): cxu web
   front-end moved into ococ as an independent plugin; the
   backend is ococ itself (session/model/agent/fs/pty/event/
   config APIs already exist), no Bun/Node, no copied cxu
   server. This module is only the true-gap surface the web
   front-end needs that /api does not carry: relay store view
   (keys stripped), git status/diff, cxu-web settings, and
   serving the plugin's self-made front-end asset on the same
   serve port under /cxu-web. Gated by the plugin state file
   written by /cxu-web on|off; absent/off means 404, zero
   presence. Auth is the serve auth (checked by caller for
   /cxu-web/api/*; the shell itself follows the original
   web-ui shape and is served before auth). *)

let config_dir () =
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None -> (
          match env "HOME" with
          | Some home ->
              Filename.concat (Filename.concat home ".config") "opencode"
          | None -> ".config/opencode"))

let state_path () = Filename.concat (config_dir ()) "cxu-web.json"

let read_file path =
  try
    let ic = open_in_bin path in
    let len = in_channel_length ic in
    let buf = Bytes.create len in
    really_input ic buf 0 len;
    close_in ic;
    Some (Bytes.to_string buf)
  with _ -> None

let state () =
  match read_file (state_path ()) with
  | Some text -> (
      match Json.parse text with
      | Ok json -> json
      | Error _ -> Json.Object [])
  | None -> Json.Object []

let enabled () =
  match Json.find "enabled" (state ()) with
  | Some (Json.Bool true) -> true
  | _ -> false

let port () =
  match Json.find "port" (state ()) with
  | Some value -> Option.value (Json.as_int value) ~default:4096
  | None -> 4096

let asset_path () =
  match Sys.getenv_opt "CXU_WEB_ASSET" with
  | Some path when path <> "" -> path
  | _ ->
      Filename.concat (config_dir ())
        "plugins/cxu-web/assets/index.html"

(* Strip secret-bearing fields recursively before the relay
   store leaves the process. *)
let rec sanitize = function
  | Json.Object fields ->
      let has_key =
        List.exists
          (fun (name, value) ->
            List.mem (String.lowercase_ascii name)
              [ "apikey"; "api_key"; "key"; "keys" ]
            && value <> Json.Null && value <> Json.String ""
            && value <> Json.Array [])
          fields
      in
      Json.Object
        ((if has_key then [ ("hasKey", Json.Bool true) ] else [])
        @ List.filter_map
           (fun (name, value) ->
             let lower = String.lowercase_ascii name in
             if
               List.mem lower
                 [ "apikey"; "api_key"; "key"; "keys"; "secret";
                   "token"; "password"; "authorization" ]
             then None
             else Some (name, sanitize value))
           fields)
  | Json.Array items -> Json.Array (List.map sanitize items)
  | other -> other

let relay_json () =
  let path =
    match Sys.getenv_opt "CXU_STORE" with
    | Some p when p <> "" -> p
    | _ -> Filename.concat (config_dir ()) "cxu.json"
  in
  match read_file path with
  | Some text -> (
      match Json.parse text with
      | Ok json -> sanitize json
      | Error _ ->
          Json.Object [ ("error", Json.String "cxu store unreadable") ])
  | None ->
      Json.Object
        [ ("providers", Json.Array []);
          ("note", Json.String "no cxu relay store yet") ]

let run_capture argv =
  try
    let ic =
      Unix.open_process_args_in argv.(0) argv
    in
    let buf = Buffer.create 4096 in
    (try
       while true do
         Buffer.add_channel buf ic 4096
       done
     with End_of_file -> ());
    ignore (Unix.close_process_in ic);
    Buffer.contents buf
  with _ -> ""

let git_json () =
  let status =
    run_capture [| "git"; "status"; "--porcelain=v1"; "-b" |]
  in
  let diff_stat = run_capture [| "git"; "diff"; "--stat" |] in
  let log =
    run_capture
      [| "git"; "log"; "--oneline"; "-20" |]
  in
  let lines = String.split_on_char '\n' status in
  let branch, files =
    List.fold_left
      (fun (branch, files) line ->
        if String.length line >= 3 && String.sub line 0 3 = "## " then
          (String.sub line 3 (String.length line - 3), files)
        else if String.length line >= 4 then
          ( branch,
            Json.Object
              [ ("status", Json.String (String.sub line 0 2));
                ( "path",
                  Json.String
                    (String.sub line 3 (String.length line - 3)) ) ]
            :: files )
        else (branch, files))
      ("", []) lines
  in
  Json.Object
    [ ("status", Json.String status);
      ("branch", Json.String branch);
      ("files", Json.Array (List.rev files));
      ("diffStat", Json.String diff_stat);
      ("log", Json.String log);
      ("cwd", Json.String (Sys.getcwd ())) ]

let git_diff () = run_capture [| "git"; "diff" |]

let settings_json () = state ()

let save_settings body =
  try
    let incoming =
      match Json.parse body with Ok json -> json | Error _ -> Json.Null
    in
    let current =
      match state () with Json.Object f -> f | _ -> []
    in
    let merged =
      match incoming with
      | Json.Object fields ->
          let allowed =
            List.filter
              (fun (name, _) ->
                List.mem name
                  [ "theme"; "lang"; "splitview"; "enabled"; "port";
                    "rightPanel"; "tab" ])
              fields
          in
          Json.Object
            (List.filter
               (fun (name, _) ->
                 not (List.mem_assoc name allowed))
               current
            @ allowed)
      | _ -> Json.Object current
    in
    let dir = config_dir () in
    (try Unix.mkdir dir 0o755 with _ -> ());
    let oc = open_out_bin (state_path ()) in
    output_string oc (Json.to_string merged);
    close_out oc;
    merged
  with exn ->
    Json.Object [ ("error", Json.String (Printexc.to_string exn)) ]

(* Returns (status, content_type, body). Caller checks serve
   auth for api paths before calling. *)
let handle ~method_ ~path ~body =
  if not (enabled ()) then None
  else if path = "/cxu-web" || path = "/cxu-web/" then
    match read_file (asset_path ()) with
    | Some html -> Some (200, "text/html; charset=utf-8", html)
    | None ->
        Some
          ( 404,
            "text/plain; charset=utf-8",
            "cxu-web front-end asset not installed: install \
             cxu-web-plugin-*.tgz into \
             ~/.config/opencode/plugins/cxu-web" )
  else if path = "/cxu-web/api/relay" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (relay_json ()))
  else if path = "/cxu-web/api/git/status" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (git_json ()))
  else if path = "/cxu-web/api/git/diff" && method_ = "GET" then
    Some (200, "text/plain; charset=utf-8", git_diff ())
  else if path = "/cxu-web/api/settings" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (settings_json ()))
  else if path = "/cxu-web/api/settings" && method_ = "POST" then
    Some
      (200, "application/json", Json.to_string (save_settings body))
  else if path = "/cxu-web/api/status" && method_ = "GET" then
    Some
      ( 200,
        "application/json",
        Json.to_string
          (Json.Object
             [ ("enabled", Json.Bool true);
               ("port", Json.Number (string_of_int (port ())));
               ( "webContainer",
                 Json.Bool (Image_web_preview.is_web_container ()) ) ])
      )
  else None

let is_api_path path =
  let prefix = "/cxu-web/api/" in
  String.length path >= String.length prefix
  && String.sub path 0 (String.length prefix) = prefix

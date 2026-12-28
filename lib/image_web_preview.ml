(* Web-container image preview layer (user addition, not in the
   original v2.6.6: no web command, no Cloud Shell detection
   there). Terminals that live in a browser (Google Cloud Shell)
   cannot do Kitty/Sixel and halfblock is poor; when detected,
   preview reuses the existing serve/Web UI port (web-ui.ts
   shape: non-/api paths serve the shell) with a gallery route
   instead of starting a second service. The Cloud Shell proxy
   URL is https://<port>-<WEB_HOST> per Google's web preview
   docs; ports must be 2000-65000. *)

type container = Cloud_shell of { web_host : string } | Codespaces of { domain : string } | Gitpod | No_container

let container_of_env getenv =
  let get name = Option.value (getenv name) ~default:"" in
  let web_host = get "WEB_HOST" in
  if
    (get "CLOUD_SHELL" = "true" || get "GOOGLE_CLOUD_SHELL" <> ""
    || get "DEVSHELL_PROJECT_ID" <> "")
    && web_host <> ""
  then Cloud_shell { web_host }
  else if get "CODESPACES" = "true" && get "GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN" <> ""
  then Codespaces { domain = get "GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN" }
  else if get "GITPOD_WORKSPACE_ID" <> "" then Gitpod
  else No_container

let container () = container_of_env Sys.getenv_opt

let is_web_container () = container () <> No_container

(* Public URL for a serve port in this container, if any. *)
let preview_url ~port ~path =
  match container () with
  | Cloud_shell { web_host } ->
      if port < 2000 || port > 65000 then None
      else Some (Printf.sprintf "https://%d-%s%s" port web_host path)
  | Codespaces { domain } ->
      let name = Option.value (Sys.getenv_opt "CODESPACE_NAME") ~default:"" in
      if name = "" then None
      else Some (Printf.sprintf "https://%s-%d.%s%s" name port domain path)
  | Gitpod | No_container -> None

(* ---------- gallery registry ----------
   Only explicitly registered files are served, under a random
   per-preview token; registration is dropped when the preview
   closes. Paths are never taken from the request. *)

type entry = { token : string; files : string list }

let registry : (string, entry) Hashtbl.t = Hashtbl.create 4
let counter = ref 0

let random_token () =
  let state = Random.State.make_self_init () in
  String.init 24 (fun _ ->
      "abcdefghijklmnopqrstuvwxyz0123456789".[Random.State.int state 36])

let register files =
  incr counter;
  let id = Printf.sprintf "p%d" !counter in
  let token = random_token () in
  Hashtbl.replace registry id { token; files };
  (id, token)

let unregister id = Hashtbl.remove registry id

let gallery_path id token =
  Printf.sprintf "/image-preview/%s?token=%s" id token

let mime_of path =
  let lower = String.lowercase_ascii path in
  let ends suffix =
    let n = String.length lower and m = String.length suffix in
    n >= m && String.sub lower (n - m) m = suffix
  in
  if ends ".png" then "image/png"
  else if ends ".jpg" || ends ".jpeg" then "image/jpeg"
  else if ends ".gif" then "image/gif"
  else if ends ".webp" then "image/webp"
  else if ends ".bmp" then "image/bmp"
  else if ends ".svg" then "image/svg+xml"
  else "application/octet-stream"

let html_escape s =
  let buffer = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string buffer "&amp;"
      | '<' -> Buffer.add_string buffer "&lt;"
      | '>' -> Buffer.add_string buffer "&gt;"
      | '"' -> Buffer.add_string buffer "&quot;"
      | c -> Buffer.add_char buffer c)
    s;
  Buffer.contents buffer

let gallery_html id entry =
  let items =
    List.mapi
      (fun i path ->
        Printf.sprintf
          "<figure><img src=\"/image-preview/%s/%d?token=%s\" \
           alt=\"%s\"><figcaption>%s</figcaption></figure>"
          id i entry.token
          (html_escape (Filename.basename path))
          (html_escape (Filename.basename path)))
      entry.files
  in
  "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta \
   name=\"viewport\" content=\"width=device-width,initial-scale=1\">\
   <title>Image preview</title><style>body{background:#111;color:#ddd;\
   font-family:sans-serif;margin:16px}figure{margin:0 0 24px}img{\
   max-width:100%;height:auto;cursor:zoom-in}img.zoom{max-width:none;\
   cursor:zoom-out}figcaption{margin-top:6px;font-size:13px;color:#999}\
   </style></head><body>"
  ^ String.concat "\n" items
  ^ "<script>document.querySelectorAll('img').forEach(i=>i.onclick=\
     ()=>i.classList.toggle('zoom'))</script></body></html>"

(* Route handler for the serve Web UI port. [path] is the
   normalized pathname, [query] the raw query string. Returns
   (status, content_type, body) or None when not our route. *)
let handle ~path ~query =
  let prefix = "/image-preview/" in
  if
    String.length path <= String.length prefix
    || String.sub path 0 (String.length prefix) <> prefix
  then None
  else
    let rest =
      String.sub path (String.length prefix)
        (String.length path - String.length prefix)
    in
    let parts = String.split_on_char '/' rest in
    let token =
      query
      |> String.split_on_char '&'
      |> List.find_map (fun pair ->
             match String.split_on_char '=' pair with
             | [ "token"; value ] -> Some value
             | _ -> None)
    in
    match parts with
    | [ id ] -> (
        match (Hashtbl.find_opt registry id, token) with
        | Some entry, Some t when t = entry.token ->
            Some (200, "text/html; charset=utf-8", gallery_html id entry)
        | _ -> Some (403, "text/plain", "forbidden"))
    | [ id; index ] -> (
        match (Hashtbl.find_opt registry id, token, int_of_string_opt index) with
        | Some entry, Some t, Some i
          when t = entry.token && i >= 0 && i < List.length entry.files ->
            let file = List.nth entry.files i in
            (try
               let ic = open_in_bin file in
               let body = really_input_string ic (in_channel_length ic) in
               close_in ic;
               Some (200, mime_of file, body)
             with _ -> Some (404, "text/plain", "not found"))
        | _ -> Some (403, "text/plain", "forbidden"))
    | _ -> Some (404, "text/plain", "not found")

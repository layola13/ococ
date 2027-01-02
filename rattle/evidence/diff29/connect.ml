(* Verbatim subset of cat-sla lib/connect.ml: console_default_server
   (line 895) and console_server/console_headers (lines 959-985),
   the only Connect surface usage_limits uses. *)
let console_default_server = "https://opencode.ai/console"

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


(* Connect console face used by lib/oauth_exec.ml: verbatim
   console section of lib/connect.ml (the rest of connect.ml
   pulls Tui/Auth_models faces oauth_exec never touches). *)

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

(* normalizeServer: http(s) only, origin + path without trailing
   slashes; error wording verbatim. *)
let normalize_server input =
  let fail message =
    Error (Printf.sprintf "Invalid OpenCode server URL: %s" message)
  in
  let scheme_end =
    let rec find i =
      if i + 2 >= String.length input then None
      else if String.sub input i 3 = "://" then Some i
      else find (i + 1)
    in
    find 0
  in
  match scheme_end with
  | None -> fail "Invalid URL"
  | Some index ->
      let scheme = String.sub input 0 index in
      if scheme <> "http" && scheme <> "https" then
        fail "expected HTTP(S)"
      else
        let rest =
          String.sub input (index + 3) (String.length input - index - 3)
        in
        let authority, path =
          match String.index_opt rest '/' with
          | Some slash ->
              ( String.sub rest 0 slash,
                String.sub rest slash (String.length rest - slash) )
          | None -> (rest, "")
        in
        if authority = "" then fail "Invalid URL"
        else
          let path =
            let len = ref (String.length path) in
            while !len > 0 && path.[!len - 1] = '/' do
              decr len
            done;
            String.sub path 0 !len
          in
          Ok (scheme ^ "://" ^ authority ^ path)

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

(* Verification URL resolves against the server and must be http(s). *)
let console_verification_url ~server verification_uri_complete =
  let absolute =
    if
      String.length verification_uri_complete >= 7
      && (String.sub verification_uri_complete 0 7 = "http://"
         || (String.length verification_uri_complete >= 8
            && String.sub verification_uri_complete 0 8 = "https://"))
    then verification_uri_complete
    else server ^ "/" ^ verification_uri_complete
  in
  match normalize_server absolute with
  | Ok _ -> Ok absolute
  | Error _ ->
      Error
        (Printf.sprintf "Invalid device verification URL: %s"
           "expected HTTP(S)")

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
            match String.compare a_name b_name with
            | 0 -> String.compare a_id b_id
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

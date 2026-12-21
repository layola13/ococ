(* Oracle face for Mcp_remote: verbatim auth/error helpers from
   lib/mcp_remote.ml; the HTTP transport is replaced by scripted
   queues keyed by server name. Every operation first probes the
   provider token (logged), mirroring the real per-request token
   read. server_metadata is reduced to its issuer field (the only
   field the wiring path can observe through discovery). *)

type challenge = {
  resource_metadata_url : string option;
  scope : string option;
}

type error =
  | Needs_auth of { server : string; message : string; challenge : challenge }
  | Session_expired of { server : string }
  | Request_interrupted of { server : string }
  | Reply_lost of { server : string }
  | Http of { status : int; message : string }
  | Rpc of string
  | Rpc_code of { code : int; message : string }
  | Transport of string

type connect_error = { error : error; refusal : Mcp.connect_refusal option }

let error_to_string = function
  | Needs_auth { message; _ } -> message
  | Session_expired { server } ->
      Printf.sprintf "MCP server session expired: %s" server
  | Request_interrupted { server } ->
      Printf.sprintf
        "MCP request to %s was interrupted when the connection was replaced"
        server
  | Reply_lost { server } ->
      Printf.sprintf
        "MCP request to %s lost its reply: the response stream ended and \
         could not be resumed"
        server
  | Http { status; message } -> Printf.sprintf "HTTP %d: %s" status message
  | Rpc message -> message
  | Rpc_code { message; _ } -> message
  | Transport message -> message

let status_of_error = function
  | Needs_auth { message; _ } -> Mcp.Needs_auth message
  | error -> Mcp.Failed (error_to_string error)

let requires_authorization url =
  Printf.sprintf "MCP server \"%s\" requires user authorization" url

let refresh_ahead_ms = 30_000

type server_metadata = { issuer : string option }

let string_field fields key =
  match List.assoc_opt key fields with
  | Some (Json.String text) -> Some text
  | _ -> None

let string_list_field fields key =
  match List.assoc_opt key fields with
  | Some (Json.Array items) ->
      List.filter_map (function Json.String text -> Some text | _ -> None) items
  | _ -> []

type discovery = {
  authorization_server : string;
  metadata : server_metadata option;
  resource : string option;
}

type client_information = {
  client_id : string;
  client_secret : string option;
  redirect_uris : string list option;
  raw : Json.t;
}

let decode_client_information = function
  | Json.Object fields as raw -> (
      match string_field fields "client_id" with
      | Some client_id ->
          Some
            {
              client_id;
              client_secret = string_field fields "client_secret";
              redirect_uris =
                (match List.assoc_opt "redirect_uris" fields with
                 | Some (Json.Array _) ->
                     Some (string_list_field fields "redirect_uris")
                 | _ -> None);
              raw;
            }
      | None -> None)
  | _ -> None

let metadata_field credential key =
  match credential with
  | Credential.OAuth { metadata = Some fields; _ } ->
      List.assoc_opt key fields
  | _ -> None

let client_from_credential credential =
  match metadata_field credential "client" with
  | Some raw -> decode_client_information raw
  | None -> None

let discovery_from_credential credential =
  match metadata_field credential "discovery" with
  | Some (Json.Object fields) -> (
      match string_field fields "authorizationServer" with
      | Some authorization_server ->
          Some
            {
              authorization_server;
              metadata = None;
              resource = string_field fields "resource";
            }
      | None -> None)
  | _ -> None

(* Refresh rejections: only a new login helps. *)
let refresh_rejected code =
  List.mem code [ "invalid_grant"; "invalid_client"; "unauthorized_client" ]

type refresh_decision =
  | Present of string option
  | Refresh_ahead
  | Needs_login

(* connectProvider token(): refresh ahead only when a refresh token
   exists, it is not spent, discovery was saved, and expiry is due
   within REFRESH_AHEAD. *)
let token_decision ~now_ms ~spent credential =
  match credential with
  | Some
      (Credential.OAuth { access; refresh; _ } as value) ->
      if
        refresh <> "" && Some refresh <> spent
        && discovery_from_credential value <> None
        && Credential.expiring ~margin_ms:refresh_ahead_ms ~now_ms value
      then Refresh_ahead
      else Present (Some access)
  | _ -> Present None

(* onUnauthorized: no refresh token ends in needs_auth; a rejected
   refresh after a 401 signs out, a transient failure keeps the
   credential. *)
type unauthorized_outcome =
  | Retry_with_new_token
  | Sign_out_and_needs_auth
  | Keep_and_fail of string

let unauthorized_outcome ~has_refresh ~refresh_result =
  if not has_refresh then Sign_out_and_needs_auth
  else
    match refresh_result with
    | Ok () -> Retry_with_new_token
    | Error code when refresh_rejected code -> Sign_out_and_needs_auth
    | Error code ->
        Keep_and_fail
          (Printf.sprintf "Could not refresh the OAuth token: %s" code)

let auth_intro = "Authenticate an MCP server"
let auth_no_servers = "No OAuth-capable MCP servers configured"

let auth_example_info =
  "Remote MCP servers support OAuth by default. Add one with `opencode mcp add` or in opencode.json:\n\n  \"mcp\": {\n    \"servers\": {\n      \"my-server\": {\n        \"type\": \"remote\",\n        \"url\": \"https://example.com/mcp\"\n      }\n    }\n  }"

let auth_not_found name = Printf.sprintf "MCP server not found: %s" name

let auth_not_oauth_capable name =
  Printf.sprintf "MCP server \"%s\" is not an OAuth-capable remote server" name

let auth_expired name =
  Printf.sprintf "%s has expired credentials. Re-authenticating..." name

let auth_already_valid name =
  Printf.sprintf "%s already has valid credentials. Re-authenticate?" name

let auth_pass_name =
  "Pass an MCP server name when running without an interactive terminal"

let status_hint = function
  | Mcp.Needs_auth _ -> Some "needs authentication"
  | Mcp.Failed _ -> Some "failed"
  | Mcp.Disabled -> Some "disabled"
  | Mcp.Connected | Mcp.Pending -> None

type auth_choice = {
  integration_id : string;
  label : string;
  connected : bool;
  hint : string option;
}

(* mcpAuthChoices: only servers whose integration offers an oauth
   method, sorted by label then id. *)
let auth_choices servers =
  servers
  |> List.filter (fun (_, _, oauth_capable, _) -> oauth_capable)
  |> List.map (fun (name, integration_id, _, (status, connected)) ->
         { integration_id; label = name; connected; hint = status_hint status })
  |> List.sort (fun a b ->
         match String.compare a.label b.label with
         | 0 -> String.compare a.integration_id b.integration_id
         | order -> order)

let logout_no_credentials name =
  Printf.sprintf "No stored credentials for %s" name

let logout_removed name =
  Printf.sprintf "Removed OAuth credentials for %s" name

(* identityProvider refusal text *)
let identity_refused ~server ~identity =
  Printf.sprintf
    "MCP server \"%s\" refused the %s token. Sign in to %s again in /connect."
    server identity identity

(* ---------- streamable HTTP transport ---------- *)

type auth_provider = {
  token : unit -> string option;
  on_unauthorized : challenge -> (unit, string) result;
}

let anonymous_provider =
  { token = (fun () -> None); on_unauthorized = (fun _ -> Error "no credential") }


(* ---------- scripted transport ---------- *)

type client = {
  name : string;
  mutable modern : bool;
  mutable title : string option;
  mutable instructions : string option;
  mutable closed : bool;
  provider : auth_provider;
  config : Mcp.remote;
  mutable elicitation : Mcp.elicitation_handler option;
  mutable on_tools_changed : (unit -> unit) option;
  mutable on_prompts_changed : (unit -> unit) option;
  mutable on_resources_changed : (unit -> unit) option;
  mutable on_session_expired : (unit -> unit) option;
  mutable caps : string list;
  mutable declare_events : bool;
  mutable declare_skills : bool;
  mutable declare_apps : bool;
}

let server_title client = client.title

let instructions client = client.instructions

let advertised client capability = List.mem capability client.caps

let events_offered client =
  client.declare_events && client.modern
  && List.mem "io.modelcontextprotocol/events" client.caps

let skills_offered client =
  client.declare_skills && advertised client "resources"

type script_call =
  | RCall_ok of Mcp.call_result
  | RCall_err of error
  | RCall_elicit of Mcp.form_request * script_call

type script_prompt_get =
  | RPrompt_ok of Mcp.prompt_result
  | RPrompt_err of error
  | RPrompt_elicit of Mcp.form_request * script_prompt_get

type script_read =
  | RRead_ok of Mcp.resource_content option
  | RRead_err of error
  | RRead_elicit of Mcp.form_request * script_read

type script_connect =
  | RConnect_ok of {
      modern : bool;
      title : string option;
      instructions : string option;
      caps : string list;
    }
  | RConnect_fail of connect_error
  | RConnect_unauthorized of {
      challenge : challenge;
      modern : bool;
      title : string option;
      instructions : string option;
      caps : string list;
    }

type script_stream =
  | RStream_ok of Mcp.event_message list
  | RStream_err of Mcp.event_stream_error

let connect_q : (string, script_connect list ref) Hashtbl.t = Hashtbl.create 8
let tools_q : (string, (Mcp.tool list, error) result list ref) Hashtbl.t = Hashtbl.create 8
let prompts_q : (string, (Mcp.prompt list, error) result list ref) Hashtbl.t = Hashtbl.create 8
let skills_q : (string, (Mcp.skill list, error) result list ref) Hashtbl.t = Hashtbl.create 8
let prompt_get_q : (string, script_prompt_get list ref) Hashtbl.t = Hashtbl.create 8
let resources_q : (string, (Mcp.resource list, error) result list ref) Hashtbl.t = Hashtbl.create 8
let templates_q : (string, (Mcp.resource_template list, error) result list ref) Hashtbl.t = Hashtbl.create 8
let read_q : (string, script_read list ref) Hashtbl.t = Hashtbl.create 8
let call_q : (string, script_call list ref) Hashtbl.t = Hashtbl.create 8
let events_list_q : (string, (Mcp.event_type list, error) result list ref) Hashtbl.t = Hashtbl.create 8
let events_stream_q : (string, script_stream list ref) Hashtbl.t = Hashtbl.create 8
let skills_get_q : (string, (Mcp.skill, error) result list ref) Hashtbl.t = Hashtbl.create 8
let skills_read_q :
    (string, (Mcp.skill_file, [ `Failed of string | `Mismatch of Mcp.skill_mismatch ]) result list ref)
    Hashtbl.t =
  Hashtbl.create 8

let latest : (string, client) Hashtbl.t = Hashtbl.create 8
let close_counts : (string, int) Hashtbl.t = Hashtbl.create 8
let connect_log :
    (string * string * bool * bool * bool * bool * string * string) list ref =
  ref []

let op_log : string list ref = ref []

let record_op line = op_log := !op_log @ [ line ]

let script_connect_log () = !connect_log

let script_op_log () = !op_log

let script_close_count name =
  Option.value (Hashtbl.find_opt close_counts name) ~default:0

let script_reset_all () =
  Hashtbl.clear connect_q;
  Hashtbl.clear tools_q;
  Hashtbl.clear prompts_q;
  Hashtbl.clear skills_q;
  Hashtbl.clear prompt_get_q;
  Hashtbl.clear resources_q;
  Hashtbl.clear templates_q;
  Hashtbl.clear read_q;
  Hashtbl.clear call_q;
  Hashtbl.clear events_list_q;
  Hashtbl.clear events_stream_q;
  Hashtbl.clear skills_get_q;
  Hashtbl.clear skills_read_q;
  Hashtbl.clear latest;
  Hashtbl.clear close_counts;
  connect_log := [];
  op_log := []

let set_q table name items = Hashtbl.replace table name (ref items)

let script_set_connect name items = set_q connect_q name items
let script_set_tools name items = set_q tools_q name items
let script_set_prompts name items = set_q prompts_q name items
let script_set_skills name items = set_q skills_q name items
let script_set_prompt_get name items = set_q prompt_get_q name items
let script_set_resources name items = set_q resources_q name items
let script_set_templates name items = set_q templates_q name items
let script_set_read name items = set_q read_q name items
let script_set_call name items = set_q call_q name items
let script_set_events_list name items = set_q events_list_q name items
let script_set_events_stream name items = set_q events_stream_q name items
let script_set_skills_get name items = set_q skills_get_q name items
let script_set_skills_read name items = set_q skills_read_q name items

let pop table name =
  match Hashtbl.find_opt table name with
  | Some queue -> (
      match !queue with
      | [] -> None
      | item :: rest ->
          queue := rest;
          Some item)
  | None -> None

let exhausted op name = Rpc ("script-exhausted:" ^ op ^ ":" ^ name)

let probe_token client =
  record_op
    ("token|" ^ client.name ^ "|"
    ^ Option.value (client.provider.token ()) ~default:"-")

let render_form_state = function
  | Mcp.Answered fields ->
      "answered:"
      ^ String.concat ","
          (List.map (fun (k, v) -> k ^ "=" ^ Json.to_string v) fields)
  | Mcp.Not_answered -> "not_answered"

let run_elicit client elicitation request =
  let handler =
    match elicitation with Some _ as h -> h | None -> client.elicitation
  in
  match handler with
  | Some handler ->
      let state = handler.Mcp.ask request in
      record_op ("elicit|" ^ client.name ^ "|" ^ render_form_state state)
  | None -> record_op ("elicit|" ^ client.name ^ "|no-handler")

let connect_remote_ex ?(version = "unknown") ?(provider = anonymous_provider)
    ?elicitation ?on_tools_changed ?on_prompts_changed ?on_resources_changed
    ?on_session_expired ?(events = true) ?(skills = true) ?(apps = false)
    ?(roots = true) ~directory ~name ~global_timeout:_ (config : Mcp.remote) =
  connect_log :=
    !connect_log
    @ [ (name, version, roots, events, skills, apps, directory, config.url) ];
  if config.disabled = Some true then
    Error { error = Transport "disabled"; refusal = None }
  else
    let build modern title instructions caps =
      let client =
        {
          name;
          modern;
          title;
          instructions;
          closed = false;
          provider;
          config;
          elicitation;
          on_tools_changed;
          on_prompts_changed;
          on_resources_changed;
          on_session_expired;
          caps;
          declare_events = events;
          declare_skills = skills;
          declare_apps = apps;
        }
      in
      Hashtbl.replace latest name client;
      client
    in
    let probe () =
      record_op
        ("token|" ^ name ^ "|" ^ Option.value (provider.token ()) ~default:"-")
    in
    match pop connect_q name with
    | Some (RConnect_ok outcome) ->
        probe ();
        Ok (build outcome.modern outcome.title outcome.instructions outcome.caps)
    | Some (RConnect_unauthorized outcome) -> (
        probe ();
        match provider.on_unauthorized outcome.challenge with
        | Ok () ->
            record_op ("unauthorized|" ^ name ^ "|ok");
            probe ();
            Ok
              (build outcome.modern outcome.title outcome.instructions
                 outcome.caps)
        | Error message ->
            record_op ("unauthorized|" ^ name ^ "|err:" ^ message);
            Error
              {
                error =
                  Needs_auth
                    {
                      server = name;
                      message = requires_authorization config.url;
                      challenge = outcome.challenge;
                    };
                refusal = None;
              })
    | Some (RConnect_fail error) -> Error error
    | None ->
        Error { error = exhausted "connect" name; refusal = None }

let close client =
  if not client.closed then begin
    client.closed <- true;
    Hashtbl.replace close_counts client.name
      (script_close_count client.name + 1);
    record_op ("close|" ^ client.name)
  end

let tools_list ?(codemode = true) ~timeout_ms client =
  probe_token client;
  record_op
    ("tools_list|" ^ client.name ^ "|"
    ^ (if codemode then "1" else "0")
    ^ "|" ^ string_of_int timeout_ms);
  match pop tools_q client.name with
  | Some result -> result
  | None -> Error (exhausted "tools_list" client.name)

let prompts_list ~timeout_ms client =
  probe_token client;
  record_op ("prompts_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
  match pop prompts_q client.name with
  | Some result -> result
  | None -> Error (exhausted "prompts_list" client.name)

let resources_list ~timeout_ms client =
  probe_token client;
  record_op ("resources_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
  match pop resources_q client.name with
  | Some result -> result
  | None -> Error (exhausted "resources_list" client.name)

let resource_templates_list ~timeout_ms client =
  probe_token client;
  record_op ("templates_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
  match pop templates_q client.name with
  | Some result -> result
  | None -> Error (exhausted "templates_list" client.name)

let rec run_prompt_get client elicitation = function
  | RPrompt_ok result -> Ok result
  | RPrompt_err error -> Error error
  | RPrompt_elicit (request, next) ->
      run_elicit client elicitation request;
      run_prompt_get client elicitation next

let prompt_get ?elicitation ~timeout_ms:_ client ~name ~args =
  probe_token client;
  record_op
    ("prompt_get|" ^ client.name ^ "|" ^ name ^ "|"
    ^ String.concat ";" (List.map (fun (k, v) -> k ^ "=" ^ v) args));
  match pop prompt_get_q client.name with
  | Some script -> run_prompt_get client elicitation script
  | None -> Error (exhausted "prompt_get" client.name)

let rec run_read client elicitation = function
  | RRead_ok content -> Ok content
  | RRead_err error -> Error error
  | RRead_elicit (request, next) ->
      run_elicit client elicitation request;
      run_read client elicitation next

let read_resource ?elicitation ~timeout_ms client ~uri =
  if not (advertised client "resources") then Ok None
  else begin
    probe_token client;
    record_op
      ("read_resource|" ^ client.name ^ "|" ^ uri ^ "|"
      ^ string_of_int timeout_ms);
    match pop read_q client.name with
    | Some script -> run_read client elicitation script
    | None -> Error (exhausted "read_resource" client.name)
  end

let rec run_call client elicitation = function
  | RCall_ok result -> Ok result
  | RCall_err error -> Error error
  | RCall_elicit (request, next) ->
      run_elicit client elicitation request;
      run_call client elicitation next

let tools_call ?elicitation ?session_id ~timeout_ms:_ client ~name ~arguments =
  probe_token client;
  record_op
    ("tools_call|" ^ client.name ^ "|" ^ name ^ "|"
    ^ Option.value session_id ~default:"-"
    ^ "|"
    ^ (match arguments with
       | Some arguments -> Json.to_string arguments
       | None -> "-"));
  match pop call_q client.name with
  | Some script -> run_call client elicitation script
  | None -> Error (exhausted "tools_call" client.name)

let skills_list ~timeout_ms client =
  if not (skills_offered client) then
    Error (Rpc ("MCP server " ^ client.name ^ " does not offer skills"))
  else begin
    probe_token client;
    record_op ("skills_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
    match pop skills_q client.name with
    | Some result -> result
    | None -> Error (exhausted "skills_list" client.name)
  end

let skills_get ~timeout_ms client ~uri =
  if not (skills_offered client) then
    Error (Rpc ("MCP server " ^ client.name ^ " does not offer skills"))
  else begin
    probe_token client;
    record_op
      ("skills_get|" ^ client.name ^ "|" ^ uri ^ "|" ^ string_of_int timeout_ms);
    match pop skills_get_q client.name with
    | Some result -> result
    | None -> Error (exhausted "skills_get" client.name)
  end

let skills_read ~timeout_ms client (skill : Mcp.skill) ?ref () =
  probe_token client;
  record_op
    ("skills_read|" ^ client.name ^ "|" ^ skill.uri ^ "|"
    ^ Option.value ref ~default:"-"
    ^ "|" ^ string_of_int timeout_ms);
  match pop skills_read_q client.name with
  | Some result -> result
  | None -> Error (`Failed ("script-exhausted:skills_read:" ^ client.name))

let events_list ~timeout_ms client =
  if not (events_offered client) then
    Error (Rpc ("MCP server " ^ client.name ^ " offers no events"))
  else begin
    probe_token client;
    record_op ("events_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
    match pop events_list_q client.name with
    | Some result -> result
    | None -> Error (exhausted "events_list" client.name)
  end

let events_stream ~timeout_ms client ~name ?arguments ?cursor ?max_age_ms
    ~on_message () =
  probe_token client;
  record_op
    ("events_stream|" ^ client.name ^ "|" ^ name ^ "|"
    ^ (match arguments with
       | Some arguments -> Json.to_string arguments
       | None -> "-")
    ^ "|"
    ^ (match cursor with
       | None -> "-"
       | Some None -> "null"
       | Some (Some cursor) -> cursor)
    ^ "|"
    ^ (match max_age_ms with
       | Some max_age -> string_of_int max_age
       | None -> "-")
    ^ "|" ^ string_of_int timeout_ms);
  match pop events_stream_q client.name with
  | Some (RStream_ok messages) ->
      List.iter on_message messages;
      Ok ()
  | Some (RStream_err error) -> Error error
  | None ->
      Error
        (Mcp.Event_failed ("script-exhausted:events_stream:" ^ client.name))

let script_fire_tools_changed name =
  match Hashtbl.find_opt latest name with
  | Some { on_tools_changed = Some callback; _ } -> callback ()
  | _ -> ()

let script_fire_prompts_changed name =
  match Hashtbl.find_opt latest name with
  | Some { on_prompts_changed = Some callback; _ } -> callback ()
  | _ -> ()

let script_fire_resources_changed name =
  match Hashtbl.find_opt latest name with
  | Some { on_resources_changed = Some callback; _ } -> callback ()
  | _ -> ()

let script_elicit_ask name request =
  match Hashtbl.find_opt latest name with
  | Some ({ elicitation = Some handler; _ } as client) ->
      let state = handler.Mcp.ask request in
      record_op ("elicit|" ^ client.name ^ "|" ^ render_form_state state);
      state
  | _ ->
      record_op ("elicit|" ^ name ^ "|no-handler");
      Mcp.Not_answered

let script_elicit_complete name ~server ~elicitation_id =
  match Hashtbl.find_opt latest name with
  | Some { elicitation = Some handler; _ } ->
      handler.Mcp.complete ~server ~elicitation_id
  | _ -> ()

let script_new_form_id name =
  match Hashtbl.find_opt latest name with
  | Some { elicitation = Some handler; _ } -> handler.Mcp.new_form_id ()
  | _ -> "-"

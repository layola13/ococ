(* Oracle face for Mcp: verbatim config/types/pure helpers from
   lib/mcp.ml; the stdio transport is replaced by scripted queues
   keyed by server name. Advertised capabilities come from the
   scripted connect outcome's caps list. Catalog lists always pop
   their queue (the real advertised short-circuit is not modeled);
   read_resource/skills/events keep their offered checks. *)

type timeout = {
  startup : int option;
  catalog : int option;
  execution : int option;
}

let no_timeout = { startup = None; catalog = None; execution = None }

(* client.ts DEFAULT_*_TIMEOUT *)
let default_startup_timeout = 30_000
let default_catalog_timeout = 30_000
let default_execution_timeout = 12 * 60 * 60 * 1_000

type protocol = Legacy | Auto | V2026_07_28

let protocol_to_string = function
  | Legacy -> "legacy"
  | Auto -> "auto"
  | V2026_07_28 -> "2026-07-28"

let protocol_of_string = function
  | "legacy" -> Some Legacy
  | "auto" -> Some Auto
  | "2026-07-28" -> Some V2026_07_28
  | _ -> None

type oauth = {
  client_id : string option;
  client_secret : string option;
  scope : string option;
  callback_port : int option;
  redirect_uri : string option;
  auth_server_metadata_url : string option;
}

type oauth_setting = Oauth_default | Oauth_disabled | Oauth_config of oauth

type local = {
  command : string list;
  cwd : string option;
  environment : (string * string) list option;
  disabled : bool option;
  codemode : bool option;
  timeout : timeout option;
  protocol : protocol option;
  pool : bool option;
}

type remote = {
  url : string;
  headers : (string * string) list option;
  oauth : oauth_setting;
  identity : string option;
  disabled : bool option;
  codemode : bool option;
  timeout : timeout option;
  protocol : protocol option;
  pool : bool option;
}

type server_config = Local of local | Remote of remote

type config = { timeout : timeout option; servers : (string * server_config) list }

let empty_config = { timeout = None; servers = [] }

let server_disabled = function
  | Local local -> local.disabled = Some true
  | Remote remote -> remote.disabled = Some true

(* codemode defaults to true for both shapes *)
let server_codemode = function
  | Local local -> local.codemode <> Some false
  | Remote remote -> remote.codemode <> Some false

(* plugin/mcp-codemode-defaults.ts: known Code Mode servers get
   codemode=false; PostHog gets the tools-mode header. A server with
   codemode configured is left exactly as configured. *)
let apply_codemode_defaults servers =
  let strip_trailing_slashes s =
    let len = ref (String.length s) in
    while !len > 0 && s.[!len - 1] = '/' do
      decr len
    done;
    String.sub s 0 !len
  in
  let parse_url url =
    (* scheme://host[:port]/path?query ; None when unparseable *)
    match String.index_opt url ':' with
    | Some i
      when i > 0 && String.length url > i + 2
           && String.sub url (i + 1) 2 = "//" ->
        let rest = String.sub url (i + 3) (String.length url - i - 3) in
        if rest = "" then None
        else
          let host_end =
            let rec go j =
              if j >= String.length rest then j
              else
                match rest.[j] with '/' | '?' | '#' -> j | _ -> go (j + 1)
            in
            go 0
          in
          let authority = String.sub rest 0 host_end in
          let host =
            match String.rindex_opt authority ':' with
            | Some c -> String.sub authority 0 c
            | None -> authority
          in
          let tail =
            String.sub rest host_end (String.length rest - host_end)
          in
          let path, query =
            match String.index_opt tail '?' with
            | Some q ->
                ( String.sub tail 0 q,
                  Some
                    (String.sub tail (q + 1) (String.length tail - q - 1)) )
            | None -> (
                match String.index_opt tail '#' with
                | Some h -> (String.sub tail 0 h, None)
                | None -> (tail, None))
          in
          let path =
            match String.index_opt path '#' with
            | Some h -> String.sub path 0 h
            | None -> path
          in
          Some (String.sub url 0 i, authority, host, path, query)
    | _ -> None
  in
  let is_executor_endpoint scheme authority path =
    scheme = "https" && authority = "executor.sh"
    &&
    match String.split_on_char '/' path with
    | [ ""; segment; "mcp" ] -> segment <> ""
    | _ -> false
  in
  let is_posthog_host host =
    List.mem host
      [
        "mcp.posthog.com";
        "mcp-eu.posthog.com";
        "mcp.us.posthog.com";
        "mcp.eu.posthog.com";
      ]
  in
  let has_mode_param = function
    | None -> false
    | Some query ->
        List.exists
          (fun pair ->
            pair = "mode"
            || (String.length pair > 5 && String.sub pair 0 5 = "mode="))
          (String.split_on_char '&' query)
  in
  List.map
    (fun (name, server) ->
      match server with
      | Local local when local.codemode = None ->
          ( name,
            if
              match local.command with
              | "executor" :: "mcp" :: _ -> true
              | _ -> false
            then Local { local with codemode = Some false }
            else server )
      | Remote remote when remote.codemode = None -> (
          match parse_url remote.url with
          | None -> (name, server)
          | Some (scheme, authority, host, path, query) ->
              let endpoint_path = strip_trailing_slashes path in
              let codemode =
                if is_executor_endpoint scheme authority endpoint_path
                then Some false
                else None
              in
              let headers =
                if
                  is_posthog_host host && not (has_mode_param query)
                  && not
                       (List.exists
                          (fun (key, _) ->
                            String.lowercase_ascii key
                            = "x-posthog-mcp-mode")
                          (Option.value remote.headers ~default:[]))
                then
                  Some
                    (Option.value remote.headers ~default:[]
                    @ [ ("x-posthog-mcp-mode", "tools") ])
                else remote.headers
              in
              (name, Remote { remote with codemode; headers }))
      | _ -> (name, server))
    servers

let resolve_timeout global server =
  let pick field default =
    match server with
    | Some value -> (
        match field value with
        | Some ms -> ms
        | None -> (
            match global with
            | Some value -> (
                match field value with Some ms -> ms | None -> default)
            | None -> default))
    | None -> (
        match global with
        | Some value -> (
            match field value with Some ms -> ms | None -> default)
        | None -> default)
  in
  {
    startup = Some (pick (fun t -> t.startup) default_startup_timeout);
    catalog = Some (pick (fun t -> t.catalog) default_catalog_timeout);
    execution = Some (pick (fun t -> t.execution) default_execution_timeout);
  }

let string_field fields key =
  match List.assoc_opt key fields with
  | Some (Json.String value) -> Some value
  | _ -> None

let bool_field fields key =
  match List.assoc_opt key fields with
  | Some (Json.Bool value) -> Some value
  | _ -> None

let string_map_field fields key =
  match List.assoc_opt key fields with
  | Some (Json.Object entries) ->
      let pairs =
        List.filter_map
          (fun (name, value) ->
            match value with Json.String text -> Some (name, text) | _ -> None)
          entries
      in
      if List.length pairs = List.length entries then Some pairs else None
  | _ -> None

let positive_int = function
  | Json.Number _ as value -> (
      match Json.as_int value with Some n when n > 0 -> Some n | _ -> None)
  | _ -> None

(* A bare number is the V1 timeout: it bounds every phase. *)
let decode_timeout = function
  | Json.Number _ as value ->
      Option.map
        (fun ms -> { startup = Some ms; catalog = Some ms; execution = Some ms })
        (positive_int value)
  | Json.Object fields ->
      let field key =
        match List.assoc_opt key fields with
        | Some value -> positive_int value
        | None -> None
      in
      Some
        {
          startup = field "startup";
          catalog = field "catalog";
          execution = field "execution";
        }
  | _ -> None

let timeout_field fields =
  match List.assoc_opt "timeout" fields with
  | Some value -> decode_timeout value
  | None -> None

let protocol_field fields =
  match string_field fields "protocol" with
  | Some text -> protocol_of_string text
  | None -> None

(* enabled (V1) migrates to disabled; an explicit disabled wins. *)
let disabled_field fields =
  match bool_field fields "disabled" with
  | Some _ as value -> value
  | None -> Option.map not (bool_field fields "enabled")

let decode_oauth fields =
  (* snake_case is current; camelCase is the V1 spelling and wins
     when both are given (normalize.ts camelCaseLegacyOAuth). *)
  let pick snake camel =
    match string_field fields camel with
    | Some _ as value -> value
    | None -> string_field fields snake
  in
  {
    client_id = pick "client_id" "clientId";
    client_secret = pick "client_secret" "clientSecret";
    scope = string_field fields "scope";
    callback_port =
      (match
         ( List.assoc_opt "callbackPort" fields,
           List.assoc_opt "callback_port" fields )
       with
      | Some value, _ | None, Some value -> (
          match Json.as_int value with
          | Some port when port >= 1 && port <= 65535 -> Some port
          | _ -> None)
      | None, None -> None);
    redirect_uri = pick "redirect_uri" "redirectUri";
    auth_server_metadata_url = string_field fields "auth_server_metadata_url";
  }

let oauth_field fields =
  match List.assoc_opt "oauth" fields with
  | Some (Json.Bool false) -> Oauth_disabled
  | Some (Json.Object oauth) -> Oauth_config (decode_oauth oauth)
  | _ -> Oauth_default

let decode_server value =
  match value with
  | Json.Object fields -> (
      match string_field fields "type" with
      | Some "local" -> (
          match List.assoc_opt "command" fields with
          | Some (Json.Array items) ->
              let command =
                List.filter_map
                  (function Json.String text -> Some text | _ -> None)
                  items
              in
              if List.length command <> List.length items then None
              else
                Some
                  (Local
                     {
                       command;
                       cwd = string_field fields "cwd";
                       environment = string_map_field fields "environment";
                       disabled = disabled_field fields;
                       codemode = bool_field fields "codemode";
                       timeout = timeout_field fields;
                       protocol = protocol_field fields;
                       pool = bool_field fields "pool";
                     })
          | _ -> None)
      | Some "remote" -> (
          match string_field fields "url" with
          | Some url ->
              Some
                (Remote
                   {
                     url;
                     headers = string_map_field fields "headers";
                     oauth = oauth_field fields;
                     identity = string_field fields "identity";
                     disabled = disabled_field fields;
                     codemode = bool_field fields "codemode";
                     timeout = timeout_field fields;
                     protocol = protocol_field fields;
                     pool = bool_field fields "pool";
                   })
          | None -> None)
      | _ -> None)
  | _ -> None

let is_direct_legacy value =
  match value with
  | Json.Object fields ->
      string_field fields "type" = Some "local"
      || string_field fields "type" = Some "remote"
  | _ -> false

(* Decode the value of the top-level "mcp" config key. Native
   {timeout, servers} and legacy direct server entries coexist;
   native entries win on a name clash (mergeMaps legacy, native).
   Enabled-only legacy entries are omitted. *)
let decode_config value =
  match value with
  | Json.Object fields ->
      let timeout =
        match List.assoc_opt "timeout" fields with
        | Some value when not (is_direct_legacy value) -> decode_timeout value
        | _ -> None
      in
      let native =
        match List.assoc_opt "servers" fields with
        | Some (Json.Object entries) when not (is_direct_legacy (Json.Object entries)) ->
            List.filter_map
              (fun (name, server) ->
                Option.map (fun server -> (name, server)) (decode_server server))
              entries
        | _ -> []
      in
      let legacy =
        List.filter_map
          (fun (name, server) ->
            if name = "servers" || name = "timeout" then None
            else
              match server with
              | Json.Object entry
                when string_field entry "type" = None
                     && bool_field entry "enabled" <> None ->
                  None
              | _ ->
                  Option.map
                    (fun server -> (name, server))
                    (decode_server server))
          fields
      in
      let servers =
        legacy
        |> List.filter (fun (name, _) -> not (List.mem_assoc name native))
        |> fun kept -> kept @ native
      in
      { timeout; servers }
  | _ -> empty_config

let of_config config =
  match List.assoc_opt "mcp" config.Config.extra with
  | Some value -> decode_config value
  | None -> empty_config

type status =
  | Connected
  | Pending
  | Disabled
  | Failed of string
  | Needs_auth of string

type server_status = { name : string; status : status; title : string option }

let status_to_string = function
  | Connected -> "connected"
  | Pending -> "pending"
  | Disabled -> "disabled"
  | Failed _ -> "failed"
  | Needs_auth _ -> "needs_auth"

(* list.ts: sorted by name, icon + padded name + two spaces +
   description; empty is "No MCP servers configured". *)
let render_list servers =
  let servers =
    List.sort (fun a b -> String.compare a.name b.name) servers
  in
  match servers with
  | [] -> "No MCP servers configured\n"
  | _ ->
      let width =
        List.fold_left (fun acc server -> max acc (String.length server.name)) 0 servers
      in
      let icon = function
        | Connected -> "✓"
        | Needs_auth _ -> "⚠"
        | Failed _ -> "✗"
        | Pending | Disabled -> "○"
      in
      let describe = function
        | Needs_auth _ -> "needs authentication"
        | Failed error -> "failed: " ^ error
        | status -> status_to_string status
      in
      servers
      |> List.map (fun server ->
             Printf.sprintf "%s %-*s  %s" (icon server.status) width server.name
               (describe server.status))
      |> String.concat "\n"
      |> fun text -> text ^ "\n"

let normalized_name name =
  String.map
    (fun c ->
      if
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '_' || c = '-'
      then c
      else '_')
    name

(* tool/mcp.ts namespace + name *)
let namespace server = normalized_name server

let tool_name server tool =
  String.map (fun c -> if c = '.' then '_' else c) (namespace server)
  ^ "_" ^ normalized_name tool

type permission_request = {
  action : string;
  resources : string list;
  save : string list;
  metadata_input : Json.t;
}

let permission_request ~server ~tool ~input =
  {
    action = tool_name server tool;
    resources = [ "*" ];
    save = [ "*" ];
    metadata_input = input;
  }

type tool = {
  server : string;
  name : string;
  title : string option;
  description : string option;
  input_schema : Json.t;
  output_schema : Json.t option;
  annotations : Json.t option;
  meta : Json.t option;
  codemode : bool;
}

type content =
  | Text of string
  | Media of { data : string; mime_type : string; uri : string option }

type call_result = {
  is_error : bool;
  content : content list;
  blocks : Json.t list;
  structured : Json.t option;
  meta : Json.t option;
}


(* ---------- prompts / resources (client.ts Connection) ---------- *)

type prompt_argument = {
  name : string;
  title : string option;
  description : string option;
  required : bool option;
}

type prompt = {
  server : string;
  name : string;
  title : string option;
  description : string option;
  arguments : prompt_argument list;
  raw : Json.t;
}

type resource = {
  server : string;
  name : string;
  uri : string;
  title : string option;
  description : string option;
  mime_type : string option;
  raw : Json.t;
}

type resource_template = {
  server : string;
  name : string;
  uri_template : string;
  title : string option;
  description : string option;
  mime_type : string option;
  raw : Json.t;
}

type prompt_message = { role : string; content : Json.t }

type prompt_result = {
  description : string option;
  messages : prompt_message list;
  raw : Json.t;
}

(* schema/mcp.ts ResourceContentPart; _meta is carried verbatim
   (MCP Apps keep a view's CSP/permissions there). *)
type resource_content_part =
  | Resource_text of {
      uri : string;
      text : string;
      mime_type : string option;
      meta : Json.t option;
    }
  | Resource_blob of {
      uri : string;
      blob : string;
      mime_type : string option;
      meta : Json.t option;
    }

type resource_content = {
  server : string;
  uri : string;
  contents : resource_content_part list;
}

(* ---------- elicitation (index.ts elicitation handler) ---------- *)

(* Location-scoped, not Session-scoped: the sentinel owner. *)
let global_elicitation_session_id = "global"
let url_elicitation_field_key = "elicitation"

type form_request = {
  id : string option;
  session_id : string;
  title : string;
  metadata : Json.t;
  fields : Auth_login.form_field list;
}

type form_state =
  | Answered of (string * Json.t) list
  | Not_answered

type elicitation_handler = {
  ask : form_request -> form_state;
  complete : server:string -> elicitation_id:string -> unit;
  new_form_id : unit -> string;
}

type connect_refusal = Refusal_answered | Refusal_missing | Refusal_repeats

type connect_error = { message : string; refusal : connect_refusal option }

let events_extension = "io.modelcontextprotocol/events"
let skills_extension = "io.modelcontextprotocol/skills"
let app_extension = "io.modelcontextprotocol/ui"
let app_mime = "text/html;profile=mcp-app"
let subscription_id_key = "io.modelcontextprotocol/subscriptionId"
let header_mismatch_code = -32020

type event_type = {
  name : string;
  description : string option;
  delivery : string list;
  input_schema : Json.t;
  payload_schema : Json.t;
}

type event_error = { code : int; message : string; data : Json.t option }

type event_message =
  | Event_active of { cursor : string option; truncated : bool }
  | Event_event of {
      event_id : string;
      name : string;
      timestamp : string;
      data : Json.t;
      cursor : string option;
    }
  | Event_heartbeat of { cursor : string option }
  | Event_error_message of event_error

type event_stream_error =
  | Event_rejected of { code : int; message : string }
  | Event_terminated of event_error
  | Event_failed of string

let event_stream_error_to_string = function
  | Event_rejected { message; _ } -> message
  | Event_terminated { message; _ } -> message
  | Event_failed message -> message

let base64_decode text =
  let value = function
    | 'A' .. 'Z' as c -> Char.code c - Char.code 'A'
    | 'a' .. 'z' as c -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' as c -> Char.code c - Char.code '0' + 52
    | '+' -> 62
    | '/' -> 63
    | _ -> -1
  in
  let length = String.length text in
  if length mod 4 <> 0 then None
  else
    let buf = Buffer.create (length / 4 * 3) in
    let rec loop i =
      if i >= length then Some (Buffer.contents buf)
      else
        let quad = String.sub text i 4 in
        let padding =
          if quad.[3] = '=' then if quad.[2] = '=' then 2 else 1 else 0
        in
        let values =
          List.map
            (fun c -> if c = '=' then 0 else value c)
            [ quad.[0]; quad.[1]; quad.[2]; quad.[3] ]
        in
        if List.exists (fun v -> v < 0) values then None
        else begin
          let n =
            List.fold_left (fun acc v -> (acc lsl 6) lor v) 0 values
          in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 255));
          if padding < 2 then Buffer.add_char buf (Char.chr ((n lsr 8) land 255));
          if padding < 1 then Buffer.add_char buf (Char.chr (n land 255));
          loop (i + 4)
        end
    in
    loop 0

type app_view = { resource_uri : string option; visibility : string list }

let app_view (tool : tool) =
  let meta =
    match tool.meta with Some (Json.Object fields) -> fields | _ -> []
  in
  let ui =
    match List.assoc_opt "ui" meta with
    | Some (Json.Object fields) -> fields
    | _ -> []
  in
  let uri =
    match string_field ui "resourceUri" with
    | Some _ as uri -> uri
    | None -> string_field meta "ui/resourceUri"
  in
  {
    resource_uri =
      (match uri with
       | Some uri
         when String.length uri >= 5 && String.sub uri 0 5 = "ui://" ->
           Some uri
       | _ -> None);
    visibility =
      (match List.assoc_opt "visibility" ui with
       | Some (Json.Array items) ->
           List.filter_map
             (function Json.String text -> Some text | _ -> None)
             items
       | _ -> [ "model"; "app" ]);
  }

(* ---------- MCP Skills (SEP-2640, client.ts Skills) ---------- *)

type skill_file_entry = { uri : string; digest : string; size : int }

type skill = {
  uri : string;
  frontmatter : Json.t;
  resources : [ `Dynamic | `Files of skill_file_entry list ];
  raw : Json.t;
}

type skill_file = { uri : string; text : string option; blob : string option }

type skill_mismatch = {
  uri : string;
  check : [ `Unlisted | `Size | `Digest | `Frontmatter ];
  message : string;
}

let decode_skill value =
  match value with
  | Json.Object fields -> (
      match
        ( string_field fields "uri",
          List.assoc_opt "frontmatter" fields,
          List.assoc_opt "resources" fields )
      with
      | Some uri, Some (Json.Object frontmatter as frontmatter_json), resources
        when string_field frontmatter "name" <> None
             && string_field frontmatter "description" <> None -> (
          match resources with
          | Some (Json.String "dynamic") ->
              Some
                {
                  uri;
                  frontmatter = frontmatter_json;
                  resources = `Dynamic;
                  raw = value;
                }
          | Some (Json.Array items) ->
              let files =
                List.filter_map
                  (function
                    | Json.Object file -> (
                        match
                          ( string_field file "uri",
                            string_field file "digest",
                            Option.bind (List.assoc_opt "size" file) Json.as_int
                          )
                        with
                        | Some uri, Some digest, Some size ->
                            Some { uri; digest; size }
                        | _ -> None)
                    | _ -> None)
                  items
              in
              if List.length files = List.length items then
                Some
                  {
                    uri;
                    frontmatter = frontmatter_json;
                    resources = `Files files;
                    raw = value;
                  }
              else None
          | _ -> None)
      | _ -> None)
  | _ -> None

(* Saved entries that still match the skill entry schema. *)
let decode_skills entries = List.filter_map decode_skill entries

let skill_name (skill : skill) =
  match skill.frontmatter with
  | Json.Object fields -> string_field fields "name"
  | _ -> None

(* The file a read asks for: SKILL.md by default, else the listed
   file whose path below the skill folder is [ref]. *)
let skill_file_uri (skill : skill) ref =
  match ref with
  | None -> skill.uri
  | Some ref ->
      let folder =
        match String.rindex_opt skill.uri '/' with
        | Some index -> String.sub skill.uri 0 (index + 1)
        | None -> skill.uri ^ "/"
      in
      folder ^ ref

(* Verify a read file against its entry: listed, size, digest,
   and for SKILL.md the frontmatter name/description. *)
let verify_skill_file (skill : skill) ~uri content =
  let bytes =
    match content with
    | { text = Some text; _ } -> text
    | { blob = Some blob; _ } -> (
        match base64_decode blob with Some bytes -> bytes | None -> blob)
    | _ -> ""
  in
  match skill.resources with
  | `Dynamic -> Ok content
  | `Files files -> (
      match List.find_opt (fun (file : skill_file_entry) -> file.uri = uri) files with
      | None ->
          Error
            {
              uri;
              check = `Unlisted;
              message =
                Printf.sprintf "MCP skill file %s is not listed in %s" uri
                  skill.uri;
            }
      | Some entry ->
          if String.length bytes <> entry.size then
            Error
              {
                uri;
                check = `Size;
                message =
                  Printf.sprintf
                    "MCP skill file %s is %d bytes, listed as %d" uri
                    (String.length bytes) entry.size;
              }
          else
            let digest =
              "sha256:" ^ Provider_bedrock.sha256_hex bytes
            in
            if digest <> entry.digest then
              Error
                {
                  uri;
                  check = `Digest;
                  message =
                    Printf.sprintf
                      "MCP skill file %s digest %s does not match listed %s"
                      uri digest entry.digest;
                }
            else if uri = skill.uri then
              (* Frontmatter of SKILL.md must match the entry. *)
              let field key =
                let prefix = key ^ ":" in
                bytes |> String.split_on_char '\n'
                |> List.find_map (fun line ->
                       let line = String.trim line in
                       if
                         String.length line > String.length prefix
                         && String.sub line 0 (String.length prefix) = prefix
                       then
                         Some
                           (String.trim
                              (String.sub line (String.length prefix)
                                 (String.length line - String.length prefix)))
                       else None)
              in
              let listed key =
                match skill.frontmatter with
                | Json.Object fields -> string_field fields key
                | _ -> None
              in
              if field "name" = listed "name"
                 && field "description" = listed "description"
              then Ok content
              else
                Error
                  {
                    uri;
                    check = `Frontmatter;
                    message =
                      Printf.sprintf
                        "MCP skill file %s frontmatter does not match its \
                         entry"
                        uri;
                  }
            else Ok content)



let resolve_cwd directory cwd =
  match cwd with
  | None -> directory
  | Some path ->
      let path =
        if path = "~" then Sys.getenv_opt "HOME" |> Option.value ~default:path
        else if String.length path > 2 && String.sub path 0 2 = "~/" then
          match Sys.getenv_opt "HOME" with
          | Some home -> Filename.concat home (String.sub path 2 (String.length path - 2))
          | None -> path
        else path
      in
      if Filename.is_relative path then Filename.concat directory path else path

let decode_content blocks =
  List.filter_map
    (fun block ->
      match block with
      | Json.Object fields -> (
          match List.assoc_opt "type" fields with
          | Some (Json.String "text") -> (
              match List.assoc_opt "text" fields with
              | Some (Json.String text) -> Some (Text text)
              | _ -> None)
          | Some (Json.String ("image" | "audio")) -> (
              match (List.assoc_opt "data" fields, List.assoc_opt "mimeType" fields) with
              | Some (Json.String data), Some (Json.String mime_type) ->
                  Some (Media { data; mime_type; uri = None })
              | _ -> None)
          | Some (Json.String "resource_link") -> (
              match List.assoc_opt "uri" fields with
              | Some (Json.String uri) -> Some (Text uri)
              | _ -> None)
          | Some (Json.String "resource") -> (
              match List.assoc_opt "resource" fields with
              | Some (Json.Object resource) -> (
                  match List.assoc_opt "text" resource with
                  | Some (Json.String text) -> Some (Text text)
                  | _ -> (
                      match
                        ( List.assoc_opt "blob" resource,
                          List.assoc_opt "mimeType" resource,
                          List.assoc_opt "uri" resource )
                      with
                      | Some (Json.String data), Some (Json.String mime_type), uri ->
                          Some
                            (Media
                               {
                                 data;
                                 mime_type;
                                 uri =
                                   (match uri with
                                   | Some (Json.String uri) -> Some uri
                                   | _ -> None);
                               })
                      | _, _, Some (Json.String uri) -> Some (Text uri)
                      | _ -> None))
              | _ -> None)
          | _ -> None)
      | _ -> None)
    blocks


(* plugin/command.ts promptMessageText: text, or an embedded text
   resource; binary resources and media have no text to send. *)
let prompt_message_text content =
  match content with
  | Json.Object fields -> (
      match string_field fields "type" with
      | Some "text" -> Option.value ~default:"" (string_field fields "text")
      | Some "resource" -> (
          match List.assoc_opt "resource" fields with
          | Some (Json.Object resource) ->
              Option.value ~default:"" (string_field resource "text")
          | _ -> "")
      | _ -> "")
  | _ -> ""

(* ---------- MCP Events / Skills on a local connection ---------- *)

(* ---------- scripted transport ---------- *)

type client = {
  name : string;
  mutable modern : bool;
  mutable title : string option;
  mutable instructions : string option;
  mutable closed : bool;
  mutable elicitation : elicitation_handler option;
  mutable on_tools_changed : (unit -> unit) option;
  mutable on_prompts_changed : (unit -> unit) option;
  mutable on_resources_changed : (unit -> unit) option;
  mutable declare_events : bool;
  mutable declare_skills : bool;
  mutable declare_apps : bool;
  mutable capabilities : string list;
}

let server_title client = client.title

let instructions client = client.instructions

let advertised client capability = List.mem capability client.capabilities

let events_offered client =
  client.declare_events && client.modern
  && List.mem "io.modelcontextprotocol/events" client.capabilities

let skills_offered client =
  client.declare_skills && advertised client "resources"

type script_raise =
  | Raise_unix of Unix.error
  | Raise_sys of string
  | Raise_failure of string

type script_call =
  | SCall_ok of call_result
  | SCall_err of string
  | SCall_raise of script_raise
  | SCall_elicit of form_request * script_call

type script_prompt_get =
  | SPrompt_ok of prompt_result
  | SPrompt_err of string
  | SPrompt_elicit of form_request * script_prompt_get

type script_read =
  | SRead_ok of resource_content option
  | SRead_err of string
  | SRead_elicit of form_request * script_read

type script_connect =
  | SConnect_ok of {
      modern : bool;
      title : string option;
      instructions : string option;
      caps : string list;
    }
  | SConnect_fail of connect_error

type script_stream =
  | SStream_ok of event_message list
  | SStream_err of event_stream_error

let connect_q : (string, script_connect list ref) Hashtbl.t = Hashtbl.create 8
let tools_q : (string, (tool list, string) result list ref) Hashtbl.t = Hashtbl.create 8
let prompts_q : (string, (prompt list, string) result list ref) Hashtbl.t = Hashtbl.create 8
let skills_q : (string, (skill list, string) result list ref) Hashtbl.t = Hashtbl.create 8
let prompt_get_q : (string, script_prompt_get list ref) Hashtbl.t = Hashtbl.create 8
let resources_q : (string, (resource list, string) result list ref) Hashtbl.t = Hashtbl.create 8
let templates_q : (string, (resource_template list, string) result list ref) Hashtbl.t = Hashtbl.create 8
let read_q : (string, script_read list ref) Hashtbl.t = Hashtbl.create 8
let call_q : (string, script_call list ref) Hashtbl.t = Hashtbl.create 8
let events_list_q : (string, (event_type list, string) result list ref) Hashtbl.t = Hashtbl.create 8
let events_stream_q : (string, script_stream list ref) Hashtbl.t = Hashtbl.create 8
let skills_get_q : (string, (skill, string) result list ref) Hashtbl.t = Hashtbl.create 8
let skills_read_q :
    (string, (skill_file, [ `Failed of string | `Mismatch of skill_mismatch ]) result list ref)
    Hashtbl.t =
  Hashtbl.create 8

let latest : (string, client) Hashtbl.t = Hashtbl.create 8
let close_counts : (string, int) Hashtbl.t = Hashtbl.create 8
let connect_log :
    (string * string * bool * bool * bool * bool * string * string * string)
    list ref =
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

let exhausted op name = "script-exhausted:" ^ op ^ ":" ^ name

let render_form_state = function
  | Answered fields ->
      "answered:"
      ^ String.concat ","
          (List.map (fun (k, v) -> k ^ "=" ^ Json.to_string v) fields)
  | Not_answered -> "not_answered"

let run_elicit client elicitation request =
  let handler =
    match elicitation with Some _ as h -> h | None -> client.elicitation
  in
  match handler with
  | Some handler ->
      let state = handler.ask request in
      record_op ("elicit|" ^ client.name ^ "|" ^ render_form_state state)
  | None -> record_op ("elicit|" ^ client.name ^ "|no-handler")

let connect_local_ex ?version ?elicitation ?on_tools_changed
    ?on_prompts_changed ?on_resources_changed ?(roots = true)
    ?(events = true) ?(skills = true) ?(apps = false) ~directory ~name
    ~global_timeout:_ (local : local) =
  connect_log :=
    !connect_log
    @ [
        ( name,
          Option.value version ~default:"unknown",
          roots,
          events,
          skills,
          apps,
          directory,
          protocol_to_string (Option.value local.protocol ~default:Auto),
          String.concat "\x00" local.command );
      ];
  if local.disabled = Some true then
    Error { message = "disabled"; refusal = None }
  else
    match pop connect_q name with
    | Some (SConnect_ok outcome) ->
        let client =
          {
            name;
            modern = outcome.modern;
            title = outcome.title;
            instructions = outcome.instructions;
            closed = false;
            elicitation;
            on_tools_changed;
            on_prompts_changed;
            on_resources_changed;
            declare_events = events;
            declare_skills = skills;
            declare_apps = apps;
            capabilities = outcome.caps;
          }
        in
        Hashtbl.replace latest name client;
        Ok client
    | Some (SConnect_fail error) -> Error error
    | None ->
        Error { message = exhausted "connect" name; refusal = None }

let close client =
  if not client.closed then begin
    client.closed <- true;
    Hashtbl.replace close_counts client.name
      (script_close_count client.name + 1);
    record_op ("close|" ^ client.name)
  end

let tools_list ?(codemode = true) ~timeout_ms client =
  record_op
    ("tools_list|" ^ client.name ^ "|"
    ^ (if codemode then "1" else "0")
    ^ "|" ^ string_of_int timeout_ms);
  match pop tools_q client.name with
  | Some result -> result
  | None -> Error (exhausted "tools_list" client.name)

let prompts_list ~timeout_ms client =
  record_op ("prompts_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
  match pop prompts_q client.name with
  | Some result -> result
  | None -> Error (exhausted "prompts_list" client.name)

let skills_list ~timeout_ms client =
  if not (skills_offered client) then
    Error ("MCP server " ^ client.name ^ " does not offer skills")
  else begin
    record_op ("skills_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
    match pop skills_q client.name with
    | Some result -> result
    | None -> Error (exhausted "skills_list" client.name)
  end

let events_list ~timeout_ms client =
  if not (events_offered client) then
    Error ("MCP server " ^ client.name ^ " offers no events")
  else begin
    record_op ("events_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
    match pop events_list_q client.name with
    | Some result -> result
    | None -> Error (exhausted "events_list" client.name)
  end

let rec run_prompt_get client elicitation = function
  | SPrompt_ok result -> Ok result
  | SPrompt_err message -> Error message
  | SPrompt_elicit (request, next) ->
      run_elicit client elicitation request;
      run_prompt_get client elicitation next

let prompt_get ?elicitation ~timeout_ms:_ client ~name ~args =
  record_op
    ("prompt_get|" ^ client.name ^ "|" ^ name ^ "|"
    ^ String.concat ";" (List.map (fun (k, v) -> k ^ "=" ^ v) args));
  match pop prompt_get_q client.name with
  | Some script -> run_prompt_get client elicitation script
  | None -> Error (exhausted "prompt_get" client.name)

let rec run_call client elicitation = function
  | SCall_ok result -> Ok result
  | SCall_err message -> Error message
  | SCall_raise (Raise_unix error) -> raise (Unix.Unix_error (error, "tools_call", ""))
  | SCall_raise (Raise_sys message) -> raise (Sys_error message)
  | SCall_raise (Raise_failure message) -> raise (Failure message)
  | SCall_elicit (request, next) ->
      run_elicit client elicitation request;
      run_call client elicitation next

let tools_call ?elicitation ?session_id ~timeout_ms:_ client ~name ~arguments =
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

let resources_list ~timeout_ms client =
  record_op ("resources_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
  match pop resources_q client.name with
  | Some result -> result
  | None -> Error (exhausted "resources_list" client.name)

let resource_templates_list ~timeout_ms client =
  record_op ("templates_list|" ^ client.name ^ "|" ^ string_of_int timeout_ms);
  match pop templates_q client.name with
  | Some result -> result
  | None -> Error (exhausted "templates_list" client.name)

let rec run_read client elicitation = function
  | SRead_ok content -> Ok content
  | SRead_err message -> Error message
  | SRead_elicit (request, next) ->
      run_elicit client elicitation request;
      run_read client elicitation next

let read_resource ?elicitation ~timeout_ms client ~uri =
  if not (advertised client "resources") then Ok None
  else begin
    record_op
      ("read_resource|" ^ client.name ^ "|" ^ uri ^ "|"
      ^ string_of_int timeout_ms);
    match pop read_q client.name with
    | Some script -> run_read client elicitation script
    | None -> Error (exhausted "read_resource" client.name)
  end

let skills_get ~timeout_ms client ~uri =
  if not (skills_offered client) then
    Error ("MCP server " ^ client.name ^ " does not offer skills")
  else begin
    record_op
      ("skills_get|" ^ client.name ^ "|" ^ uri ^ "|" ^ string_of_int timeout_ms);
    match pop skills_get_q client.name with
    | Some result -> result
    | None -> Error (exhausted "skills_get" client.name)
  end

let skills_read ~timeout_ms client (skill : skill) ?ref () =
  record_op
    ("skills_read|" ^ client.name ^ "|" ^ skill.uri ^ "|"
    ^ Option.value ref ~default:"-"
    ^ "|" ^ string_of_int timeout_ms);
  match pop skills_read_q client.name with
  | Some result -> result
  | None -> Error (`Failed (exhausted "skills_read" client.name))

let events_stream ~timeout_ms client ~name ?arguments ?cursor ?max_age_ms
    ~on_message () =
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
  | Some (SStream_ok messages) ->
      List.iter on_message messages;
      Ok ()
  | Some (SStream_err error) -> Error error
  | None -> Error (Event_failed (exhausted "events_stream" client.name))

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
      let state = handler.ask request in
      record_op ("elicit|" ^ client.name ^ "|" ^ render_form_state state);
      state
  | _ ->
      record_op ("elicit|" ^ name ^ "|no-handler");
      Not_answered

let script_elicit_complete name ~server ~elicitation_id =
  match Hashtbl.find_opt latest name with
  | Some { elicitation = Some handler; _ } ->
      handler.complete ~server ~elicitation_id
  | _ -> ()

let script_new_form_id name =
  match Hashtbl.find_opt latest name with
  | Some { elicitation = Some handler; _ } -> handler.new_form_id ()
  | _ -> "-"
let execute_tool ~authorize ?session_id ~timeout_ms client ~tool ~input =
  let request =
    permission_request ~server:client.name ~tool ~input:(Option.value ~default:(Json.Object []) input)
  in
  match authorize request with
  | Error _ as error -> error
  | Ok () -> (
      match tools_call ?session_id ~timeout_ms client ~name:tool ~arguments:input with
      | Error _ as error -> error
      | Ok result ->
          if result.is_error then
            let text =
              result.content
              |> List.filter_map (function Text text -> Some text | Media _ -> None)
              |> String.concat "\n"
              |> String.trim
            in
            let message =
              match result.structured with
              | Some structured when text = "" -> Json.to_string structured
              | _ -> if text = "" then "MCP tool returned an error" else text
            in
            Error message
          else Ok result)


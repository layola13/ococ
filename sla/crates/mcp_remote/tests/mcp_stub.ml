(* Mcp stub face for the mcp_remote differential oracle:
   verbatim extractions from lib/mcp.ml of exactly the types
   and pure functions lib/mcp_remote.ml touches (config,
   status, catalog decoders, elicitation, header params,
   schema matcher, events/skills decoding, event stream).
   The local-connection client machinery is not part of the
   mcp_remote surface and is omitted. Auth_login and
   Provider_bedrock are their own stub faces. *)

type timeout = {
  startup : int option;
  catalog : int option;
  execution : int option;
}

let no_timeout = { startup = None; catalog = None; execution = None }


let default_startup_timeout = 30_000

let default_catalog_timeout = 30_000

let default_execution_timeout = 12 * 60 * 60 * 1_000

type protocol = Legacy | Auto | V2026_07_28

type oauth = {
  client_id : string option;
  client_secret : string option;
  scope : string option;
  callback_port : int option;
  redirect_uri : string option;
  auth_server_metadata_url : string option;
}

type oauth_setting = Oauth_default | Oauth_disabled | Oauth_config of oauth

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

type status =
  | Connected
  | Pending
  | Disabled
  | Failed of string
  | Needs_auth of string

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

let machine_title text =
  let lower = String.lowercase_ascii (String.trim text) in
  List.exists
    (fun word ->
      lower = word
      || (String.length lower > String.length word
          && String.sub lower 0 (String.length word) = word
          && (let rest =
                String.sub lower (String.length word)
                  (String.length lower - String.length word)
              in
              String.length rest > 5
              && (String.sub rest 0 6 = " with "
                  || String.sub rest 0 4 = " in "))))
    [ "boolean"; "string"; "number"; "integer"; "array"; "object" ]


let to_elicitation_field key property required =
  let fields =
    match property with Json.Object fields -> fields | _ -> []
  in
  let opt_string name = string_field fields name in
  let title =
    match opt_string "title" with
    | Some title when not (machine_title title) -> Some title
    | _ -> (
        match opt_string "description" with
        | Some _ as description -> description
        | None -> Some key)
  in
  let description =
    match opt_string "description" with
    | Some description when Some description <> title -> Some description
    | _ -> None
  in
  let base =
    Auth_login.form_field ~key ?title ?description ~required
      (Option.value ~default:"string" (opt_string "type"))
  in
  let opt_int name =
    match List.assoc_opt name fields with
    | Some value -> Json.as_int value
    | None -> None
  in
  let opt_float name =
    match List.assoc_opt name fields with
    | Some (Json.Number text) -> float_of_string_opt text
    | _ -> None
  in
  match opt_string "type" with
  | Some "boolean" ->
      { base with Auth_login.default = List.assoc_opt "default" fields }
  | Some ("number" | "integer" as kind) ->
      {
        base with
        Auth_login.field_type = kind;
        minimum = opt_float "minimum";
        maximum = opt_float "maximum";
        default = List.assoc_opt "default" fields;
      }
  | Some "array" ->
      let items =
        match List.assoc_opt "items" fields with
        | Some (Json.Object items) -> items
        | _ -> []
      in
      let options =
        match List.assoc_opt "anyOf" items with
        | Some (Json.Array choices) ->
            List.filter_map
              (function
                | Json.Object choice -> (
                    match
                      ( string_field choice "const",
                        string_field choice "title" )
                    with
                    | Some value, Some label -> Some (value, label)
                    | _ -> None)
                | _ -> None)
              choices
        | _ -> (
            match List.assoc_opt "enum" items with
            | Some (Json.Array values) ->
                List.filter_map
                  (function
                    | Json.String value -> Some (value, value) | _ -> None)
                  values
            | _ -> [])
      in
      {
        base with
        Auth_login.field_type = "multiselect";
        options;
        custom = false;
        min_items = opt_int "minItems";
        max_items = opt_int "maxItems";
        default = List.assoc_opt "default" fields;
      }
  | _ ->
      let options =
        match List.assoc_opt "oneOf" fields with
        | Some (Json.Array choices) ->
            List.filter_map
              (function
                | Json.Object choice -> (
                    match
                      ( string_field choice "const",
                        string_field choice "title" )
                    with
                    | Some value, Some label -> Some (value, label)
                    | _ -> None)
                | _ -> None)
              choices
        | _ -> (
            match List.assoc_opt "enum" fields with
            | Some (Json.Array values) ->
                let names =
                  match List.assoc_opt "enumNames" fields with
                  | Some (Json.Array names) ->
                      List.map
                        (function Json.String name -> Some name | _ -> None)
                        names
                  | _ -> []
                in
                List.mapi
                  (fun index value ->
                    match value with
                    | Json.String value ->
                        Some
                          ( value,
                            Option.value
                              (Option.join (List.nth_opt names index))
                              ~default:value )
                    | _ -> None)
                  values
                |> List.filter_map Fun.id
            | _ -> [])
      in
      {
        base with
        Auth_login.field_type = "string";
        format = opt_string "format";
        min_length = opt_int "minLength";
        max_length = opt_int "maxLength";
        default = List.assoc_opt "default" fields;
        options;
        custom = false;
      }


let handle_elicitation ~server handler params =
  let fields = match params with Json.Object fields -> fields | _ -> [] in
  let message = Option.value ~default:"" (string_field fields "message") in
  let title = server ^ " is requesting input" in
  match string_field fields "mode" with
  | Some "url" ->
      let elicitation_id = string_field fields "elicitationId" in
      let state =
        handler.ask
          {
            id = Some (handler.new_form_id ());
            session_id = global_elicitation_session_id;
            title;
            metadata =
              Json.Object
                ([
                   ("kind", Json.String "mcp-elicitation");
                   ("server", Json.String server);
                 ]
                @ (match elicitation_id with
                   | Some id -> [ ("elicitationID", Json.String id) ]
                   | None -> [])
                @ [ ("message", Json.String message) ]);
            fields =
              [
                Auth_login.form_field ~key:url_elicitation_field_key
                  ?url:(string_field fields "url") "external";
              ];
          }
      in
      Json.Object
        [
          ( "action",
            Json.String
              (match state with Answered _ -> "accept" | Not_answered -> "cancel") );
        ]
  | _ ->
      let schema =
        match List.assoc_opt "requestedSchema" fields with
        | Some (Json.Object schema) -> schema
        | _ -> []
      in
      let properties =
        match List.assoc_opt "properties" schema with
        | Some (Json.Object properties) -> properties
        | _ -> []
      in
      (match properties with
      | [] ->
          Json.Object
            [ ("action", Json.String "accept"); ("content", Json.Object []) ]
      | _ ->
          let required =
            match List.assoc_opt "required" schema with
            | Some (Json.Array items) ->
                List.filter_map
                  (function Json.String name -> Some name | _ -> None)
                  items
            | _ -> []
          in
          let state =
            handler.ask
              {
                id = None;
                session_id = global_elicitation_session_id;
                title;
                metadata =
                  Json.Object
                    [
                      ("kind", Json.String "mcp-elicitation");
                      ("server", Json.String server);
                      ("message", Json.String message);
                    ];
                fields =
                  List.map
                    (fun (key, property) ->
                      to_elicitation_field key property
                        (List.mem key required))
                    properties;
              }
          in
          (match state with
          | Not_answered -> Json.Object [ ("action", Json.String "cancel") ]
          | Answered answer ->
              Json.Object
                [ ("action", Json.String "accept"); ("content", Json.Object answer) ]))


type connect_refusal = Refusal_answered | Refusal_missing | Refusal_repeats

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

type header_param = { path : string list; header : string }

type known_event = {
  event_type : event_type;
  headers : header_param list;
  arguments_match : Json.t -> bool;
  data_match : Json.t -> bool;
}


type event_stream = {
  stream_name : string;
  queue : event_message Queue.t;
  queue_mutex : Mutex.t;
  wake_r : Unix.file_descr;
  wake_w : Unix.file_descr;
  mutable silence_ms : int;
  mutable last_heard : float;
  mutable terminated : event_error option;
}

let create_event_stream name =
  let wake_r, wake_w = Unix.pipe ~cloexec:true () in
  {
    stream_name = name;
    queue = Queue.create ();
    queue_mutex = Mutex.create ();
    wake_r;
    wake_w;
    silence_ms = 90_000;
    last_heard = Unix.gettimeofday ();
    terminated = None;
  }

let poke_event_stream stream =
  try ignore (Unix.write stream.wake_w (Bytes.of_string "x") 0 1) with _ -> ()

let deliver_event stream message =
  Mutex.lock stream.queue_mutex;
  Queue.add message stream.queue;
  stream.last_heard <- Unix.gettimeofday ();
  Mutex.unlock stream.queue_mutex;
  poke_event_stream stream

let modern_protocol_version = "2026-07-28"

let probe_timeout_ms = 5_000

let file_uri path =
  let path =
    if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path else path
  in
  "file://" ^ path

let base64_encode text =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let length = String.length text in
  let buf = Buffer.create ((length + 2) / 3 * 4) in
  let rec loop i =
    if i < length then begin
      let a = Char.code text.[i] in
      let b = if i + 1 < length then Char.code text.[i + 1] else 0 in
      let c = if i + 2 < length then Char.code text.[i + 2] else 0 in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf
        (if i + 1 < length then alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buf (if i + 2 < length then alphabet.[c land 63] else '=');
      loop (i + 3)
    end
  in
  loop 0;
  Buffer.contents buf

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

let header_token text =
  text <> ""
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z')
         || (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9')
         || String.contains "!#$%&'*+-.^_`|~" c)
       text

let unreachable_keys =
  [
    "items"; "prefixItems"; "contains"; "additionalProperties";
    "unevaluatedProperties"; "unevaluatedItems"; "propertyNames";
    "patternProperties"; "dependentSchemas"; "oneOf"; "anyOf"; "allOf";
    "not"; "if"; "then"; "else"; "$defs"; "definitions";
  ]


let header_params schema =
  let params = ref [] in
  let seen = Hashtbl.create 8 in
  let rec visit node path reachable =
    match node with
    | Json.Array items ->
        List.find_map (fun child -> visit child path false) items
    | Json.Object fields -> (
        let fault =
          match List.assoc_opt "x-mcp-header" fields with
          | None -> None
          | Some header ->
              let at =
                match path with [] -> "<root>" | _ -> String.concat "." path
              in
              if (not reachable) || path = [] then
                Some
                  (at
                 ^ ": x-mcp-header is only allowed on a property reached \
                    through properties")
              else
                match header with
                | Json.String header when header_token header -> (
                    match List.assoc_opt "type" fields with
                    | Some (Json.String ("string" | "integer" | "boolean")) ->
                        if Hashtbl.mem seen (String.lowercase_ascii header)
                        then
                          Some
                            (Printf.sprintf "%s: x-mcp-header %s is declared twice"
                               at header)
                        else begin
                          Hashtbl.replace seen
                            (String.lowercase_ascii header) ();
                          params := { path; header } :: !params;
                          None
                        end
                    | _ ->
                        Some
                          (at
                         ^ ": x-mcp-header needs a string, integer or boolean \
                            type"))
                | _ -> Some (at ^ ": x-mcp-header is not a valid header name")
        in
        match fault with
        | Some _ as fault -> fault
        | None -> (
            let from_properties =
              match List.assoc_opt "properties" fields with
              | Some (Json.Object properties) ->
                  List.find_map
                    (fun (key, child) -> visit child (path @ [ key ]) reachable)
                    properties
              | _ -> None
            in
            match from_properties with
            | Some _ as fault -> fault
            | None ->
                List.find_map
                  (fun (key, child) ->
                    if not (List.mem key unreachable_keys) then None
                    else
                      let child =
                        match child with
                        | Json.Object entries
                          when List.mem key
                                 [
                                   "patternProperties"; "dependentSchemas";
                                   "$defs"; "definitions";
                                 ] ->
                            Json.Array (List.map snd entries)
                        | other -> other
                      in
                      visit child path false)
                  fields))
    | _ -> None
  in
  match visit schema [] true with
  | Some fault -> Error fault
  | None -> Ok (List.rev !params)


let param_headers params arguments =
  List.filter_map
    (fun param ->
      let value =
        List.fold_left
          (fun node key ->
            match node with
            | Some (Json.Object fields) -> List.assoc_opt key fields
            | _ -> None)
          (Some arguments) param.path
      in
      let text =
        match value with
        | Some (Json.String text) -> Some text
        | Some (Json.Bool flag) -> Some (string_of_bool flag)
        | Some (Json.Number raw) -> (
            match float_of_string_opt raw with
            | Some number
              when Float.is_finite number
                   && (not (Float.is_integer number)
                      || Float.abs number <= 9007199254740991.0) ->
                Some
                  (if Float.is_integer number then
                     Printf.sprintf "%.0f" number
                   else raw)
            | _ -> None)
        | _ -> None
      in
      match text with
      | None -> None
      | Some text ->
          let plain =
            text <> "" && text = String.trim text
            && String.for_all
                 (fun c -> c = '\t' || (c >= ' ' && c <= '~'))
                 text
            && not
                 (String.length text >= 11
                 && String.sub text 0 9 = "=?base64?"
                 && String.sub text (String.length text - 2) 2 = "?=")
          in
          Some
            ( "Mcp-Param-" ^ param.header,
              if plain then text
              else "=?base64?" ^ base64_encode text ^ "?=" ))
    params


let matcher schema =
  let uncheckable =
    let rec scan = function
      | Json.Object fields ->
          List.mem_assoc "$ref" fields
          || List.exists (fun (_, value) -> scan value) fields
      | Json.Array items -> List.exists scan items
      | _ -> false
    in
    scan schema
  in
  if uncheckable then None
  else
    let rec check schema value =
      match schema with
      | Json.Bool flag -> flag
      | Json.Object fields -> (
          let type_ok =
            match List.assoc_opt "type" fields with
            | None -> true
            | Some (Json.String "object") -> (
                match value with Json.Object _ -> true | _ -> false)
            | Some (Json.String "array") -> (
                match value with Json.Array _ -> true | _ -> false)
            | Some (Json.String "string") -> (
                match value with Json.String _ -> true | _ -> false)
            | Some (Json.String "boolean") -> (
                match value with Json.Bool _ -> true | _ -> false)
            | Some (Json.String "null") -> value = Json.Null
            | Some (Json.String "integer") -> (
                match value with
                | Json.Number raw -> (
                    match float_of_string_opt raw with
                    | Some number -> Float.is_integer number
                    | None -> false)
                | _ -> false)
            | Some (Json.String "number") -> (
                match value with Json.Number _ -> true | _ -> false)
            | Some (Json.Array types) ->
                List.exists
                  (fun ty ->
                    check (Json.Object [ ("type", ty) ]) value)
                  types
            | Some _ -> false
          in
          if not type_ok then false
          else
            let enum_ok =
              match List.assoc_opt "enum" fields with
              | Some (Json.Array options) -> List.mem value options
              | _ -> true
            in
            let const_ok =
              match List.assoc_opt "const" fields with
              | Some expected -> value = expected
              | None -> true
            in
            let combinators_ok =
              (match List.assoc_opt "allOf" fields with
               | Some (Json.Array schemas) ->
                   List.for_all (fun schema -> check schema value) schemas
               | _ -> true)
              && (match List.assoc_opt "anyOf" fields with
                  | Some (Json.Array schemas) ->
                      List.exists (fun schema -> check schema value) schemas
                  | _ -> true)
              && (match List.assoc_opt "oneOf" fields with
                  | Some (Json.Array schemas) ->
                      List.length
                        (List.filter (fun schema -> check schema value) schemas)
                      = 1
                  | _ -> true)
              && (match List.assoc_opt "not" fields with
                  | Some schema -> not (check schema value)
                  | None -> true)
            in
            let object_ok =
              match value with
              | Json.Object entries ->
                  let properties =
                    match List.assoc_opt "properties" fields with
                    | Some (Json.Object properties) -> properties
                    | _ -> []
                  in
                  let required =
                    match List.assoc_opt "required" fields with
                    | Some (Json.Array items) ->
                        List.filter_map
                          (function Json.String key -> Some key | _ -> None)
                          items
                    | _ -> []
                  in
                  List.for_all (fun key -> List.mem_assoc key entries) required
                  && List.for_all
                       (fun (key, entry) ->
                         match List.assoc_opt key properties with
                         | Some property_schema -> check property_schema entry
                         | None ->
                             (* Excess properties are an error when the
                                schema names its properties. *)
                             properties = []
                             ||
                             match List.assoc_opt "additionalProperties" fields with
                             | Some (Json.Bool true) -> true
                             | Some (Json.Object _ as extra) -> check extra entry
                             | _ -> false)
                       entries
              | _ -> true
            in
            let array_ok =
              match (value, List.assoc_opt "items" fields) with
              | Json.Array items, Some item_schema ->
                  List.for_all (check item_schema) items
              | _ -> true
            in
            enum_ok && const_ok && combinators_ok && object_ok && array_ok)
      | _ -> true
    in
    Some (check schema)


let decode_event_type value =
  match value with
  | Json.Object fields -> (
      match
        ( string_field fields "name",
          List.assoc_opt "delivery" fields,
          List.assoc_opt "inputSchema" fields,
          List.assoc_opt "payloadSchema" fields )
      with
      | Some name, Some (Json.Array delivery), Some (Json.Object _ as input),
        Some (Json.Object _ as payload)
        when delivery <> []
             && List.for_all
                  (function Json.String _ -> true | _ -> false)
                  delivery ->
          Some
            {
              name;
              description = string_field fields "description";
              delivery =
                List.filter_map
                  (function Json.String text -> Some text | _ -> None)
                  delivery;
              input_schema = input;
              payload_schema = payload;
            }
      | _ -> None)
  | _ -> None

let known_event_of event_type =
  match header_params event_type.input_schema with
  | Error _ -> None
  | Ok headers -> (
      match
        (matcher event_type.input_schema, matcher event_type.payload_schema)
      with
      | Some arguments_match, Some data_match ->
          Some { event_type; headers; arguments_match; data_match }
      | _ -> None)

let cursor_of fields =
  match List.assoc_opt "cursor" fields with
  | Some (Json.String cursor) -> Some (Some cursor)
  | Some Json.Null | None -> Some None
  | Some _ -> None

let subscription_of fields =
  match List.assoc_opt "_meta" fields with
  | Some (Json.Object meta) -> (
      match List.assoc_opt subscription_id_key meta with
      | Some (Json.String id) -> Some id
      | Some (Json.Number raw) -> (
          match Json.as_int (Json.Number raw) with
          | Some id -> Some (string_of_int id)
          | None -> None)
      | _ -> None)
  | _ -> None

let iso8601 text =
  let length = String.length text in
  length >= 20
  && text.[4] = '-' && text.[7] = '-' && text.[10] = 'T' && text.[13] = ':'
  &&
  let digits from count =
    let rec loop i =
      i >= from + count
      || (text.[i] >= '0' && text.[i] <= '9' && loop (i + 1))
    in
    from + count <= length && loop from
  in
  digits 0 4 && digits 5 2 && digits 8 2 && digits 11 2 && digits 14 2
  &&
  let month = int_of_string (String.sub text 5 2) in
  let day = int_of_string (String.sub text 8 2) in
  let hour = int_of_string (String.sub text 11 2) in
  month >= 1 && month <= 12 && day >= 1 && day <= 31 && hour <= 23


let decode_event_notification method_name params =
  match params with
  | Json.Object fields -> (
      match subscription_of fields with
      | None -> None
      | Some subscription -> (
          let error_of () =
            match List.assoc_opt "error" fields with
            | Some (Json.Object error) -> (
                match
                  ( Option.bind (List.assoc_opt "code" error) Json.as_int,
                    string_field error "message" )
                with
                | Some code, Some message ->
                    Some
                      {
                        code;
                        message;
                        data = List.assoc_opt "data" error;
                      }
                | _ -> None)
            | _ -> None
          in
          match method_name with
          | "notifications/events/active" -> (
              match
                ( cursor_of fields,
                  Option.bind (List.assoc_opt "heartbeatMs" fields) Json.as_int
                )
              with
              | Some cursor, Some heartbeat when heartbeat > 0 ->
                  Some
                    ( subscription,
                      `Message
                        ( Event_active
                            {
                              cursor;
                              truncated =
                                bool_field fields "truncated"
                                |> Option.value ~default:false;
                            },
                          Some heartbeat ) )
              | _ -> None)
          | "notifications/events/event" -> (
              match
                ( string_field fields "eventId",
                  string_field fields "name",
                  string_field fields "timestamp",
                  List.assoc_opt "data" fields,
                  cursor_of fields )
              with
              | Some event_id, Some name, Some timestamp,
                Some (Json.Object _ as data), Some cursor
                when iso8601 timestamp ->
                  Some
                    ( subscription,
                      `Message
                        ( Event_event
                            { event_id; name; timestamp; data; cursor },
                          None ) )
              | _ -> None)
          | "notifications/events/heartbeat" -> (
              match cursor_of fields with
              | Some cursor ->
                  Some
                    ( subscription,
                      `Message (Event_heartbeat { cursor }, None) )
              | None -> None)
          | "notifications/events/error" -> (
              match error_of () with
              | Some error ->
                  Some
                    (subscription, `Message (Event_error_message error, None))
              | None -> None)
          | "notifications/events/terminated" -> (
              match error_of () with
              | Some error -> Some (subscription, `Terminated error)
              | None -> None)
          | _ -> None))
  | _ -> None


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


let decode_skills entries = List.filter_map decode_skill entries

let skill_name (skill : skill) =
  match skill.frontmatter with
  | Json.Object fields -> string_field fields "name"
  | _ -> None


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

let legacy_protocol_version = "2025-11-25"


let client_capabilities ?(events = true) ?(skills = true) ?(apps = false)
    ~elicitation ~roots () =
  let extensions =
    (if events then [ (events_extension, Json.Object []) ] else [])
    @ (if skills then [ (skills_extension, Json.Object []) ] else [])
    @
    if apps then
      [
        ( app_extension,
          Json.Object [ ("mimeTypes", Json.Array [ Json.String app_mime ]) ] );
      ]
    else []
  in
  Json.Object
    ((if elicitation then
        [
          ( "elicitation",
            Json.Object [ ("form", Json.Object []); ("url", Json.Object []) ] );
        ]
      else [])
    @ (if roots then [ ("roots", Json.Object []) ] else [])
    @
    if extensions = [] then []
    else [ ("extensions", Json.Object extensions) ])


let extension_offered capabilities id =
  match capabilities with
  | Some (Json.Object fields) -> (
      match List.assoc_opt "extensions" fields with
      | Some (Json.Object extensions) -> List.mem_assoc id extensions
      | _ -> false)
  | _ -> false

let extension_settings capabilities id =
  match capabilities with
  | Some (Json.Object fields) -> (
      match List.assoc_opt "extensions" fields with
      | Some (Json.Object extensions) -> List.assoc_opt id extensions
      | _ -> None)
  | _ -> None

let trimmed = function
  | Some text ->
      let text = String.trim text in
      if text = "" then None else Some text
  | None -> None

let decode_tool ~server ~codemode value =
  match value with
  | Json.Object fields -> (
      match List.assoc_opt "name" fields with
      | Some (Json.String name) when name <> "" -> (
          match List.assoc_opt "inputSchema" fields with
          | Some (Json.Object schema) -> (
              match List.assoc_opt "type" schema with
              | Some (Json.String "object") | None ->
                  let rest =
                    List.filter
                      (fun (key, _) ->
                        key <> "type" && key <> "properties" && key <> "required")
                      schema
                  in
                  let properties =
                    match List.assoc_opt "properties" schema with
                    | Some (Json.Object _ as value) -> [ ("properties", value) ]
                    | _ -> []
                  in
                  let required =
                    match List.assoc_opt "required" schema with
                    | Some (Json.Array items)
                      when List.for_all
                             (function Json.String _ -> true | _ -> false)
                             items ->
                        [ ("required", Json.Array items) ]
                    | _ -> []
                  in
                  let optional_string key =
                    match List.assoc_opt key fields with
                    | Some (Json.String text) -> Some text
                    | _ -> None
                  in
                  let optional_object key =
                    match List.assoc_opt key fields with
                    | Some (Json.Object _ as value) -> Some value
                    | _ -> None
                  in
                  Some
                    {
                      server;
                      name;
                      title = optional_string "title";
                      description = optional_string "description";
                      input_schema =
                        Json.Object
                          ([ ("type", Json.String "object") ] @ properties @ required @ rest);
                      output_schema = optional_object "outputSchema";
                      annotations = optional_object "annotations";
                      meta = optional_object "_meta";
                      codemode;
                    }
              | _ -> None)
          | _ -> None)
      | _ -> None)
  | _ -> None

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

let decode_prompt ~server value =
  match value with
  | Json.Object fields -> (
      match string_field fields "name" with
      | Some name when name <> "" ->
          Some
            {
              server;
              name;
              title = string_field fields "title";
              description = string_field fields "description";
              arguments =
                (match List.assoc_opt "arguments" fields with
                 | Some (Json.Array items) ->
                     List.filter_map
                       (function
                         | Json.Object argument -> (
                             match string_field argument "name" with
                             | Some name ->
                                 Some
                                   {
                                     name;
                                     title = string_field argument "title";
                                     description =
                                       string_field argument "description";
                                     required = bool_field argument "required";
                                   }
                             | None -> None)
                         | _ -> None)
                       items
                 | _ -> []);
              raw = value;
            }
      | _ -> None)
  | _ -> None

let decode_resource ~server value =
  match value with
  | Json.Object fields -> (
      match (string_field fields "name", string_field fields "uri") with
      | Some name, Some uri ->
          Some
            {
              server;
              name;
              uri;
              title = string_field fields "title";
              description = string_field fields "description";
              mime_type = string_field fields "mimeType";
              raw = value;
            }
      | _ -> None)
  | _ -> None

let decode_resource_template ~server value =
  match value with
  | Json.Object fields -> (
      match (string_field fields "name", string_field fields "uriTemplate") with
      | Some name, Some uri_template ->
          Some
            {
              server;
              name;
              uri_template;
              title = string_field fields "title";
              description = string_field fields "description";
              mime_type = string_field fields "mimeType";
              raw = value;
            }
      | _ -> None)
  | _ -> None


let decode_resource_part value =
  match value with
  | Json.Object fields -> (
      let meta =
        match List.assoc_opt "_meta" fields with
        | Some (Json.Object _ as meta) -> Some meta
        | _ -> None
      in
      match string_field fields "uri" with
      | None -> None
      | Some uri -> (
          match string_field fields "text" with
          | Some text ->
              Some
                (Resource_text
                   { uri; text; mime_type = string_field fields "mimeType"; meta })
          | None -> (
              match string_field fields "blob" with
              | Some blob ->
                  Some
                    (Resource_blob
                       {
                         uri;
                         blob;
                         mime_type = string_field fields "mimeType";
                         meta;
                       })
              | None -> None)))
  | _ -> None


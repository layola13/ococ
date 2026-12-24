(* auth list / models command logic, mirroring opencode:
   packages/cli/src/commands/handlers/auth/list.ts,
   packages/cli/src/commands/handlers/models.ts,
   packages/schema/src/connection.ts and the connection projection in
   packages/core/src/integration.ts. The CLI client/server wiring joins
   with the service segment; this module is the pure output logic. *)

type status = { message : string; url : string option }
(* Connection.Status: status is always the literal "needs_auth". *)

type connection =
  | Credential_connection of {
      id : string;
      label : string;
      method_name : string; (* "key" | "oauth" | "external" *)
      status : status option;
      identity : string option;
    }
  | Env_connection of { name : string; status : status option }

type integration = {
  id : string;
  name : string;
  connections : connection list;
}

type format = Default | Json

let format_of_string = function
  | "default" -> Ok Default
  | "json" -> Ok Json
  | other -> Error ("Invalid format: " ^ other)

(* resolveConnections: shared sign-in credentials first, then own
   credentials, each group reversed from store order, then present
   environment variables in method order. Shared sign-ins join with
   the integration segment; own credentials and env are here. *)
type shared_group = {
  identity_name : string;
  shared_integration_id : string;
  status_of : Credential.value -> status option;
}

let connections ~store ~integration_id ~env_names ~getenv
    ?(shared = []) () =
  let shared_connections =
    List.concat_map
      (fun group ->
        Credential.list store group.shared_integration_id
        |> List.rev
        |> List.map (fun (entry : Credential.entry) ->
               Credential_connection
                 {
                   id = entry.id;
                   label = entry.label;
                   method_name = Credential.method_name entry.value;
                   status = group.status_of entry.value;
                   identity = Some group.identity_name;
                 }))
      shared
  in
  let credentials =
    Credential.list store integration_id
    |> List.rev
    |> List.map (fun (entry : Credential.entry) ->
           Credential_connection
             {
               id = entry.id;
               label = entry.label;
               method_name = Credential.method_name entry.value;
               status = None;
               identity = None;
             })
  in
  let env =
    env_names
    |> List.filter (fun name ->
           match getenv name with Some value -> value <> "" | None -> false)
    |> List.map (fun name -> Env_connection { name; status = None })
  in
  shared_connections @ credentials @ env

let integration_of_store ~store ~id ~name ~env_names ~getenv ?shared () =
  {
    id;
    name;
    connections =
      connections ~store ~integration_id:id ~env_names ~getenv ?shared ();
  }

let status_to_json status =
  Json.Object
    ([ ("status", Json.String "needs_auth"); ("message", Json.String status.message) ]
    @
    match status.url with
    | None -> []
    | Some url -> [ ("url", Json.String url) ])

let connection_to_json = function
  | Credential_connection { id; label; method_name; status; identity } ->
      Json.Object
        ([
           ("type", Json.String "credential");
           ("id", Json.String id);
           ("label", Json.String label);
           ("method", Json.String method_name);
         ]
        @ (match status with
           | None -> []
           | Some status -> [ ("status", status_to_json status) ])
        @
        match identity with
        | None -> []
        | Some identity ->
            [
              ( "experimental",
                Json.Object [ ("identity", Json.String identity) ] );
            ])
  | Env_connection { name; status } ->
      Json.Object
        ([ ("type", Json.String "env"); ("name", Json.String name) ]
        @
        match status with
        | None -> []
        | Some status -> [ ("status", status_to_json status) ])

(* list.ts pads with String.padEnd and measures the name column
   with String.length: both count UTF-16 code units, so a
   non-ASCII integration name or account label pads by units,
   not UTF-8 bytes. *)
let utf16_length text =
  let rec go i acc =
    if i >= String.length text then acc
    else
      let byte = Char.code text.[i] in
      if byte < 0x80 then go (i + 1) (acc + 1)
      else if byte < 0xe0 then go (i + 2) (acc + 1)
      else if byte < 0xf0 then go (i + 3) (acc + 1)
      else go (i + 4) (acc + 2)
  in
  go 0 0

let pad_end width text =
  let len = utf16_length text in
  if len >= width then text else text ^ String.make (width - len) ' '

(* ui/src/lib.rs terminal_text, applied by commands/auth.rs list
   and commands/models.rs to the whole joined output (after the
   padding/sort above, which read the raw text): the ansi-regex
   sequences go -- an OSC (ESC ] ... BEL, ESC \, or U+009C) or
   ESC/U+009B, intermediates []()#;?, optional digit params
   (\d{1,4} then [;:] \d{0,4} repeats) and a final in
   [\dA-PR-TZcf-nq-uy=><~], in regex preference order, so a bare
   ESC 7 m is one sequence (params 7, final m) and ESC [ 12345 m
   leaves the m (params take four digits, the fifth is the
   final) -- then every C0/C1 control and DEL except tab and
   newline. A C1 OSC (U+009D) is no sequence: its controls go
   and its text stays. *)
let terminal_text text =
  let n = String.length text in
  let c1_at i cp =
    i + 1 < n && Char.code text.[i] = 0xC2 && Char.code text.[i + 1] = cp
  in
  let digit c = c >= '0' && c <= '9' in
  let final c =
    digit c
    || (c >= 'A' && c <= 'P')
    || (c >= 'R' && c <= 'T')
    || c = 'Z'
    || (c >= 'c' && c <= 'n')
    || (c >= 'q' && c <= 'u')
    || c = 'y' || c = '=' || c = '>' || c = '<' || c = '~'
  in
  let digit_run pos =
    let rec go i = if i < n && digit text.[i] then go (i + 1) else i in
    go pos - pos
  in
  let descending hi lo =
    let rec go value acc =
      if value < lo then acc else go (value - 1) (value :: acc)
    in
    List.rev (go hi [])
  in
  (* The ends a ([;:] \d{0,4})* tail can reach from [pos], in
     regex preference order (more repetitions, more digits,
     first); memoized, since a crafted label could otherwise
     make the search exponential where the Rust regex is not. *)
  let rep_memo = Hashtbl.create 16 in
  let rec rep_ends pos =
    match Hashtbl.find_opt rep_memo pos with
    | Some ends -> ends
    | None ->
        let ends =
          (if pos < n && (text.[pos] = ';' || text.[pos] = ':') then
             descending (min 4 (digit_run (pos + 1))) 0
             |> List.concat_map (fun take -> rep_ends (pos + 1 + take))
           else [])
          @ [ pos ]
        in
        Hashtbl.replace rep_memo pos ends;
        ends
  in
  let param_ends pos =
    let run = digit_run pos in
    if run = 0 then [ pos ]
    else
      (descending (min 4 run) 1
      |> List.concat_map (fun take -> rep_ends (pos + take)))
      @ [ pos ]
  in
  let ansi_end i =
    let osc =
      if i + 1 < n && text.[i] = '\027' && text.[i + 1] = ']' then
        let rec scan j =
          if j >= n then None
          else if text.[j] = '\007' then Some (j + 1)
          else if c1_at j 0x9C then Some (j + 2)
          else if text.[j] = '\027' then
            if j + 1 < n && text.[j + 1] = '\\' then Some (j + 2) else None
          else scan (j + 1)
        in
        scan (i + 2)
      else None
    in
    match osc with
    | Some _ as found -> found
    | None -> (
        let base =
          if text.[i] = '\027' then Some (i + 1)
          else if c1_at i 0x9B then Some (i + 2)
          else None
        in
        match base with
        | None -> None
        | Some base ->
            let rec intermediates count =
              if
                base + count < n
                && List.mem text.[base + count]
                     [ '['; ']'; '('; ')'; '#'; ';'; '?' ]
              then intermediates (count + 1)
              else count
            in
            let rec try_count count =
              if count < 0 then None
              else
                let rec try_ends = function
                  | [] -> try_count (count - 1)
                  | stop :: rest ->
                      if stop < n && final text.[stop] then Some (stop + 1)
                      else try_ends rest
                in
                try_ends (param_ends (base + count))
            in
            try_count (intermediates 0))
  in
  let buffer = Buffer.create n in
  let rec go i =
    if i < n then
      match ansi_end i with
      | Some after -> go after
      | None ->
          let byte = Char.code text.[i] in
          if
            (byte < 0x20 && byte <> 0x09 && byte <> 0x0A) || byte = 0x7F
          then go (i + 1)
          else if
            byte = 0xC2 && i + 1 < n
            && Char.code text.[i + 1] >= 0x80
            && Char.code text.[i + 1] <= 0x9F
          then go (i + 2)
          else begin
            Buffer.add_char buffer text.[i];
            go (i + 1)
          end
  in
  go 0;
  Buffer.contents buffer

(* auth list: only integrations with connections are listed. Default
   format pads the integration name to max length + 2 and the source
   to 28, then "stored" or "environment"; empty output is exactly
   "No authenticated integrations". JSON is the pretty-printed
   [{id, name, connections}] array. Both end with a newline. *)
let auth_list_output ~format integrations =
  let integrations =
    List.filter (fun integration -> integration.connections <> []) integrations
  in
  match format with
  | Json ->
      Json.to_string_pretty
        (Json.Array
           (List.map
              (fun integration ->
                Json.Object
                  [
                    ("id", Json.String integration.id);
                    ("name", Json.String integration.name);
                    ( "connections",
                      Json.Array
                        (List.map connection_to_json integration.connections) );
                  ])
              integrations))
      ^ "\n"
  | Default -> (
      let rows =
        List.concat_map
          (fun integration ->
            List.map
              (fun connection ->
                let source, kind =
                  match connection with
                  | Credential_connection { label; _ } -> (label, "stored")
                  | Env_connection { name; _ } -> (name, "environment")
                in
                (integration.name, source, kind))
              integration.connections)
          integrations
      in
      match rows with
      | [] -> "No authenticated integrations\n"
      | _ ->
          let width =
            List.fold_left
              (fun acc (name, _, _) -> max acc (utf16_length name))
              0 rows
            + 2
          in
          terminal_text
            (String.concat "\n"
               (List.map
                  (fun (name, source, kind) ->
                    pad_end width name ^ pad_end 28 source ^ kind)
                  rows)
            ^ "\n"))

(* models: one "providerID/modelID" per line, sorted, trailing
   newline; no models means no output at all. The original sorts with
   localeCompare (root locale). *)
type model = { provider_id : string; id : string }

let models_output models =
  let lines =
    models
    |> List.map (fun model -> model.provider_id ^ "/" ^ model.id)
    |> List.sort Fuzzy.locale_compare
  in
  match lines with
  | [] -> ""
  | _ -> terminal_text (String.concat "\n" lines ^ "\n")

(* serde_json::Value Display (commands/models.rs text(),
   commands/auth.rs unknown form answers): a string as itself at
   the top level is the caller's case; here every value reads as
   its compact JSON, with numbers in serde spelling (a float
   keeps its fraction: 1.0, 100.0 for 1e2, -0.0 signed; an integer
   past i64/u64 reads as a float). *)
let serde_value_text value =
  let number_text raw =
    let float_text () =
      match float_of_string_opt raw with
      | None -> raw
      | Some number ->
          let text =
            if number = 0. && 1. /. number < 0. then "-0"
            else Json.js_number_text number
          in
          let text =
            match String.index_opt text 'e' with
            | Some at
              when at + 1 < String.length text && text.[at + 1] = '+' ->
                String.sub text 0 (at + 1)
                ^ String.sub text (at + 2) (String.length text - at - 2)
            | _ -> text
          in
          if String.contains text '.' || String.contains text 'e' then text
          else text ^ ".0"
    in
    if
      String.contains raw '.' || String.contains raw 'e'
      || String.contains raw 'E'
    then float_text ()
    else if raw = "-0" then "-0.0"
    else if Int64.of_string_opt raw <> None then raw
    else if
      raw <> ""
      && raw.[0] <> '-'
      && (String.length raw < 20
         || (String.length raw = 20 && raw <= "18446744073709551615"))
    then raw
    else float_text ()
  in
  let rec go = function
    | Json.Null -> "null"
    | Json.Bool value -> string_of_bool value
    | Json.Number raw -> number_text raw
    | Json.String _ as text -> Json.to_string text
    | Json.Array items -> "[" ^ String.concat "," (List.map go items) ^ "]"
    | Json.Object fields ->
        "{"
        ^ String.concat ","
            (List.map
               (fun (key, item) -> Json.to_string (Json.String key) ^ ":" ^ go item)
               fields)
        ^ "}"
  in
  go value

(* commands/models.rs over a server's rows: every row prints as
   "<providerID>/<id>" through text() -- a string as itself, a
   missing or null field as "undefined", any other value as its
   JSON text -- never dropped, however malformed the row (a
   non-object row has neither field). A repeated key keeps its
   last value, as serde/JSON.parse read it. Sorting, duplicates
   and terminal_text are models_output's. *)
let models_output_of_json rows =
  let field row name =
    match row with
    | Json.Object fields ->
        List.fold_left
          (fun found (key, value) -> if key = name then Some value else found)
          None fields
    | _ -> None
  in
  let text row name =
    match field row name with
    | Some (Json.String value) -> value
    | Some Json.Null | None -> "undefined"
    | Some value -> serde_value_text value
  in
  let lines =
    rows
    |> List.map (fun row -> text row "providerID" ^ "/" ^ text row "id")
    |> List.sort Fuzzy.locale_compare
  in
  match lines with
  | [] -> ""
  | _ -> terminal_text (String.concat "\n" lines ^ "\n")

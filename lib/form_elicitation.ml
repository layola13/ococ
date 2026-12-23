(* ACP form elicitation, mirroring opencode v2.6.6
   packages/cli-rs/crates/acp/src/elicitation.rs: a Form becomes an ACP
   elicitation/create requestedSchema only for credential-free
   kinds (question, websearch.provider), never collecting secrets;
   answers map back through the custom-answer fields. The TUI
   dialog and the terminal prompt are the other form surfaces. *)

let unshown_question_message =
  "The question couldn't be shown to the user in this client. Continue without an answer: make reasonable assumptions and state them, or ask the user in your reply if you can't proceed."

(* password|passphrase|secret|token|api[_ -]?key|credential|private[_ -]?key *)
let credential_like_text text =
  (* elicitation.rs CREDENTIAL is a Rust regex with (?i), whose
     unicode simple case folding also matches U+017F (long s,
     folds to s) and U+212A (Kelvin, folds to k): "ſecret" and
     "toKen" are credential-like there, so fold every code point
     instead of ASCII-lowercasing the bytes *)
  let folded =
    List.map
      (fun cp -> Unicode_norm.case_fold cp)
      (Fuzzy.codepoints text)
  in
  let contains needle =
    let needle = Fuzzy.codepoints needle in
    let rec starts_at haystack needle =
      match (haystack, needle) with
      | _, [] -> true
      | [], _ -> false
      | h :: hs, n :: ns -> h = n && starts_at hs ns
    in
    let rec go = function
      | [] -> needle = []
      | (_ :: rest) as haystack -> starts_at haystack needle || go rest
    in
    go folded
  in
  List.exists contains
    [
      "password";
      "passphrase";
      "secret";
      "token";
      "api_key";
      "api-key";
      "api key";
      "apikey";
      "credential";
      "private_key";
      "private-key";
      "private key";
      "privatekey";
    ]

type field = {
  key : string; (* text(field, "key"): "" unless a string *)
  key_raw : Json.t option; (* the raw key member, for required[] *)
  type_ : string; (* kind_of: "" unless a string *)
  title : string option;
  description : string option;
  (* title/description copied into the schema verbatim, any type *)
  title_raw : Json.t option;
  description_raw : Json.t option;
  required : bool;
  custom : bool;
  hidden : bool;
  default : Json.t option;
  options : (string * string * string option) list;
  (* has_options: multiselect, or an options member present at all
     (even null / non-array / empty) *)
  has_options : bool;
  options_raw : Json.t list;
  format_raw : Json.t option;
  min_length : float option; (* as_f64 *)
  max_length_raw : Json.t option;
  pattern_raw : Json.t option;
  minimum_raw : Json.t option;
  maximum_raw : Json.t option;
  min_items : float option; (* as_f64 *)
  has_min_items : bool; (* member present, even null *)
  has_max_items : bool;
  max_items_raw : Json.t option;
  when_ : Json.t option;
}

(* elicitation.rs reads members off the raw field JSON with
   defaults (kind_of/text/flag/options), so a field missing its
   key or type, or not an object at all, still takes part: its
   kind and key read "", flags false, options empty. *)
let field_of_json json =
  let fields = match json with Json.Object fields -> fields | _ -> [] in
  let raw name = List.assoc_opt name fields in
  let string name =
    match raw name with Some (Json.String value) -> Some value | _ -> None
  in
  let bool name = raw name = Some (Json.Bool true) in
  let float name =
    match raw name with
    | Some (Json.Number text) -> float_of_string_opt text
    | _ -> None
  in
  let options_raw =
    match raw "options" with Some (Json.Array items) -> items | _ -> []
  in
  let type_ = Option.value (string "type") ~default:"" in
  {
    key = Option.value (string "key") ~default:"";
    key_raw = raw "key";
    type_;
    title = string "title";
    description = string "description";
    title_raw = raw "title";
    description_raw = raw "description";
    required = bool "required";
    custom = bool "custom";
    hidden = bool "hidden";
    default = raw "default";
    options =
      List.filter_map
        (function
          | Json.Object option_fields -> (
              match
                ( List.assoc_opt "value" option_fields,
                  List.assoc_opt "label" option_fields )
              with
              | Some (Json.String value), Some (Json.String label) ->
                  Some
                    ( value,
                      label,
                      match List.assoc_opt "description" option_fields with
                      | Some (Json.String description) -> Some description
                      | _ -> None )
              | _ -> None)
          | _ -> None)
        options_raw;
    has_options = type_ = "multiselect" || raw "options" <> None;
    options_raw;
    format_raw = raw "format";
    min_length = float "minLength";
    max_length_raw = raw "maxLength";
    pattern_raw = raw "pattern";
    minimum_raw = raw "minimum";
    maximum_raw = raw "maximum";
    min_items = float "minItems";
    has_min_items = raw "minItems" <> None;
    has_max_items = raw "maxItems" <> None;
    max_items_raw = raw "maxItems";
    when_ = raw "when";
  }

let is_select field =
  (field.type_ = "string" || field.type_ = "multiselect")
  && field.has_options

let credential_like field =
  let labels =
    if field.type_ = "string" || field.type_ = "multiselect" then
      List.filter_map
        (function
          | Json.Object option_fields -> (
              match List.assoc_opt "label" option_fields with
              | Some (Json.String label) -> Some label
              | _ -> None)
          | _ -> None)
        field.options_raw
    else []
  in
  (* key/title/description count only as strings: a missing key
     contributes nothing, not "" *)
  let texts =
    (match field.key_raw with
     | Some (Json.String key) -> [ key ]
     | _ -> [])
    @ Option.to_list field.title
    @ Option.to_list field.description @ labels
  in
  List.exists credential_like_text texts

(* A choice can't carry a secret, so a choice worded like one is
   still asked, without its typed answer. *)
let elicited field =
  if is_select field && field.custom && credential_like field then
    { field with custom = false }
  else field

let collects_secret field =
  if field.type_ = "boolean" then false
  else if is_select field && not field.custom then false
  else credential_like field

let custom_key field = field.key ^ "_custom"

let representable field keys =
  if field.type_ <> "string" && field.type_ <> "multiselect" then true
  else if not (is_select field) then true
  else
    let values =
      List.filter_map
        (function
          | Json.Object option_fields -> (
              match List.assoc_opt "value" option_fields with
              | Some (Json.String value) -> Some value
              | _ -> None)
          | _ -> None)
        field.options_raw
    in
    let defaults =
      match field.default with
      | None -> []
      | Some (Json.String value) -> [ value ]
      | Some (Json.Array items) ->
          List.filter_map
            (function Json.String value -> Some value | _ -> None)
            items
      | Some _ -> []
    in
    if List.exists (fun value -> not (List.mem value values)) defaults then
      false
    else if not field.custom then true
    else if field.required || List.mem (custom_key field) keys then false
    else
      field.type_ = "string"
      || ((not field.has_min_items) && not field.has_max_items)

(* elicitation.rs number(): an integral f64 under 9e15 as i64,
   else the f64 itself (serde prints a trailing .0 on integral
   values); a non-finite f64 serializes as null *)
let number_json value =
  if not (Float.is_finite value) then Json.Null
  else if Float.is_integer value && Float.abs value < 9e15 then
    Json.Number (Int64.to_string (Int64.of_float value))
  else
    let text = Json.js_number_text value in
    Json.Number
      (if
         String.contains text '.' || String.contains text 'e'
         || String.contains text 'E'
       then text
       else text ^ ".0")

(* Core rejects an empty string for a required field.
   format/maxLength/pattern copy verbatim, whatever their type;
   minLength is the as_f64 value, raised to 1 when required. *)
let string_constraints field =
  (match field.format_raw with
   | Some format -> [ ("format", format) ]
   | None -> [])
  @ (let min_length =
       if field.required then
         Some (max (Option.value field.min_length ~default:0.) 1.)
       else field.min_length
     in
     match min_length with
     | Some value -> [ ("minLength", number_json value) ]
     | None -> [])
  @ (match field.max_length_raw with
     | Some value -> [ ("maxLength", value) ]
     | None -> [])
  @
  match field.pattern_raw with
  | Some pattern -> [ ("pattern", pattern) ]
  | None -> []

(* enum_options: const/title/description copied when present,
   whatever their type; a non-object option yields {} *)
let options_json field =
  Json.Array
    (List.map
       (fun option ->
         let member name =
           match option with
           | Json.Object option_fields -> List.assoc_opt name option_fields
           | _ -> None
         in
         Json.Object
           (List.filter_map
              (fun (out, name) ->
                Option.map (fun value -> (out, value)) (member name))
              [
                ("const", "value");
                ("title", "label");
                ("description", "description");
              ]))
       field.options_raw)

let base_properties field =
  (match field.title_raw with
   | Some title -> [ ("title", title) ]
   | None -> [])
  @
  match field.description_raw with
  | Some description -> [ ("description", description) ]
  | None -> []

let default_property field =
  match field.default with
  | Some default -> [ ("default", default) ]
  | None -> []

let other_property field description =
  ( custom_key field,
    Json.Object
      ([
         ("type", Json.String "string");
         ( "title",
           Json.String
             (Option.value field.title ~default:field.key ^ " (other)") );
         ("description", Json.String description);
       ]
      @ if field.type_ = "string" then string_constraints field else []) )

let properties field =
  match field.type_ with
  | "string" ->
      if not (is_select field) then
        [
          ( field.key,
            Json.Object
              ([ ("type", Json.String "string") ]
              @ base_properties field @ string_constraints field
              @ default_property field) );
        ]
      else
        let select =
          ( field.key,
            Json.Object
              ([ ("type", Json.String "string") ]
              @ base_properties field
              @ [ ("oneOf", options_json field) ]
              @ default_property field) )
        in
        if field.custom then
          [ select; other_property field "Type your own answer" ]
        else [ select ]
  | "multiselect" ->
      let min_items =
        if field.required then
          Some (max (Option.value field.min_items ~default:0.) 1.)
        else field.min_items
      in
      let select =
        ( field.key,
          Json.Object
            ([ ("type", Json.String "array") ]
            @ base_properties field
            @ [
                ( "items",
                  Json.Object [ ("anyOf", options_json field) ] );
              ]
            @ (match min_items with
              | Some value -> [ ("minItems", number_json value) ]
              | None -> [])
            @ (match field.max_items_raw with
              | Some value -> [ ("maxItems", value) ]
              | None -> [])
            @ default_property field) )
      in
      if field.custom then
        [ select; other_property field "Add your own answer" ]
      else [ select ]
  | "number" | "integer" ->
      [
        ( field.key,
          Json.Object
            ([ ("type", Json.String field.type_) ]
            @ base_properties field
            @ (match field.minimum_raw with
              | Some value -> [ ("minimum", value) ]
              | None -> [])
            @ (match field.maximum_raw with
              | Some value -> [ ("maximum", value) ]
              | None -> [])
            @ default_property field) );
      ]
  | _ ->
      (* boolean and every other kind: type is the kind itself,
         title/description/default copied *)
      [
        ( field.key,
          Json.Object
            ([ ("type", Json.String field.type_) ]
            @ base_properties field @ default_property field) );
      ]

(* IndexMap insert (serde_json preserve_order): a repeated key
   takes the last value at its first position *)
let insert_all entries =
  List.fold_left
    (fun acc (key, value) ->
      if List.mem_assoc key acc then
        List.map
          (fun (other, existing) ->
            if other = key then (other, value) else (other, existing))
          acc
      else acc @ [ (key, value) ])
    [] entries

(* requestedSchema: only credential-free kinds, no external fields,
   no conditional fields (a non-empty when array; an empty or
   non-array when does not block), hidden required needs a
   default, every visible field representable. *)
let requested_schema ~form_elicitation ~metadata ~fields =
  if not form_elicitation then None
  else
    let kind =
      match metadata with
      | Some (Json.Object fields) -> (
          match List.assoc_opt "kind" fields with
          | Some (Json.String kind) -> Some kind
          | _ -> None)
      | _ -> None
    in
    if kind <> Some "question" && kind <> Some "websearch.provider" then
      None
    else
      let elicited_fields = List.map (fun f -> elicited (field_of_json f)) fields in
      if List.exists collects_secret elicited_fields then None
      else if
        List.exists
          (fun field ->
            field.type_ = "external"
            ||
            match field.when_ with
            | Some (Json.Array (_ :: _)) -> true
            | _ -> false)
          elicited_fields
      then None
      else if
        List.exists
          (fun field ->
            field.hidden && field.required && field.default = None)
          elicited_fields
      then None
      else
        let keys =
          List.filter_map
            (fun field ->
              match field.key_raw with
              | Some (Json.String key) -> Some key
              | _ -> None)
            elicited_fields
        in
        let visible =
          List.filter (fun field -> not field.hidden) elicited_fields
        in
        if
          not
            (List.for_all (fun field -> representable field keys) visible)
        then None
        else
          Some
            (Json.Object
               [
                 ("type", Json.String "object");
                 ( "properties",
                   Json.Object
                     (insert_all (List.concat_map properties visible)) );
                 ( "required",
                   Json.Array
                     (visible
                     |> List.filter (fun field -> field.required)
                     |> List.filter_map (fun field -> field.key_raw)) );
               ])

let field_answer field content =
  if field.type_ <> "external" && field.hidden then field.default
  else
    let value = List.assoc_opt field.key content in
    if
      (field.type_ <> "string" && field.type_ <> "multiselect")
      || (not field.custom) || not (is_select field)
    then value
    else
      match List.assoc_opt (custom_key field) content with
      | Some (Json.String custom)
        when not
               (List.for_all Fuzzy.is_js_whitespace
                  (Fuzzy.codepoints custom)) ->
          if field.type_ = "string" then Some (Json.String custom)
          else
            Some
              (Json.Array
                 ((match value with
                   | Some (Json.Array items) -> items
                   | _ -> [])
                 @ [ Json.String custom ]))
      | _ -> value

(* Form.Value: a string, number, boolean, or array of strings *)
let form_value = function
  | Json.String _ | Json.Number _ | Json.Bool _ -> true
  | Json.Array items ->
      List.for_all (function Json.String _ -> true | _ -> false) items
  | Json.Null | Json.Object _ -> false

(* answer(): accept maps content through the fields; anything else
   cancels. Content must be an object (or null/absent) whose every
   value is a Form.Value, and a field without a string key is
   skipped. *)
let answer ~fields ~action ~content =
  if action <> "accept" then None
  else
    let content =
      match content with
      | None | Some Json.Null -> Some []
      | Some (Json.Object fields) ->
          if List.for_all (fun (_, value) -> form_value value) fields then
            Some fields
          else None
      | Some _ -> None
    in
    match content with
    | None -> None
    | Some content ->
        Some
          (insert_all
             (List.filter_map
                (fun json ->
                  let field = elicited (field_of_json json) in
                  match field.key_raw with
                  | Some (Json.String key) ->
                      Option.map
                        (fun value -> (key, value))
                        (field_answer field content)
                  | _ -> None)
                fields))

(* The elicitation/create params (ask()). *)
let create_params ~session_id ?tool_call_id ~message ~requested_schema () =
  Json.Object
    ([
       ("mode", Json.String "form");
       ("sessionId", Json.String session_id);
     ]
    @ (match tool_call_id with
      | Some id -> [ ("toolCallId", Json.String id) ]
      | None -> [])
    @ [
        ("message", Json.String message);
        ("requestedSchema", requested_schema);
      ])

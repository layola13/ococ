(* Face for Credential: the value/entry types and the JSON codec
   verbatim from lib/credential.ml; create_id is a scripted seam
   (the real one is "cred_" ^ Message.Identifier.ascending (),
   whose entropy is not reproducible; the counter form is
   mirrored in SLA). *)

type metadata = (string * Json.t) list

type value =
  | Key of { key : string; metadata : metadata option }
  | OAuth of {
      method_id : string;
      refresh : string;
      access : string;
      expires : int;
      metadata : metadata option;
    }
  | External of { method_id : string; metadata : metadata option }

type entry = {
  id : string;
  integration_id : string;
  label : string;
  active : bool;
  value : value;
}

let scripted_id_counter = ref 0

let create_id () =
  incr scripted_id_counter;
  "cred_scripted_" ^ string_of_int !scripted_id_counter

let metadata_field = function
  | None -> []
  | Some fields -> [ ("metadata", Json.Object fields) ]

let value_to_json = function
  | Key { key; metadata } ->
      Json.Object
        ([ ("type", Json.String "key"); ("key", Json.String key) ]
        @ metadata_field metadata)
  | OAuth { method_id; refresh; access; expires; metadata } ->
      Json.Object
        ([
           ("type", Json.String "oauth");
           ("methodID", Json.String method_id);
           ("refresh", Json.String refresh);
           ("access", Json.String access);
           ("expires", Json.Number (string_of_int expires));
         ]
        @ metadata_field metadata)
  | External { method_id; metadata } ->
      Json.Object
        ([
           ("type", Json.String "external");
           ("methodID", Json.String method_id);
         ]
        @ metadata_field metadata)

let entry_to_json entry =
  Json.Object
    [
      ("id", Json.String entry.id);
      ("integrationID", Json.String entry.integration_id);
      ("label", Json.String entry.label);
      ("active", Json.Bool entry.active);
      ("value", value_to_json entry.value);
    ]

(* Face for Machine_link (Stage B): relay_mode verbatim;
   identity derive is a seam (public key = sha256(seed) when
   derive_ok, else None; the real Ed25519 derive is
   machine_link's own ported stage). Registry records
   attach/configure/listen calls and carries scripted entries;
   refusal_json/status_json/list_json mirror lib/machine_link.ml
   over the face entry shape (connection hello + describe face,
   key presence, refusal). *)

type relay_mode = Public_relays | Custom_relays

type identity = { seed : string; public_key : string }

let derive_ok = ref true

let identity_of_seed seed =
  if String.length seed <> 32 then None
  else if not !derive_ok then None
  else Some { seed; public_key = Provider_bedrock.sha256_raw seed }

type refusal =
  | Protocol_mismatch of { worker : int; server : int }
  | Protocol_error

type hello = { os : string; arch : string; version : string option }

type connection = {
  alive : bool;
  hello : hello;
  describe : Json.t option;
}

type entry = {
  name : string;
  key : string option;
  connection : connection option;
  refused : refusal option;
}

type registry = {
  identity : identity;
  mutable entries : entry list;
  mutable attached_db : int;
  mutable relay_mode : relay_mode;
  mutable relay_configures : int;
  mutable listen_calls : int;
}

let make_registry identity =
  {
    identity;
    entries = [];
    attached_db = -1;
    relay_mode = Public_relays;
    relay_configures = 0;
    listen_calls = 0;
  }

let make_registry_face () =
  make_registry
    { seed = String.make 32 '\000'; public_key = Provider_bedrock.sha256_raw (String.make 32 '\000') }

let attach_db registry db = registry.attached_db <- db.Sqlite_store.token

let configure_relays registry mode =
  registry.relay_mode <- mode;
  registry.relay_configures <- registry.relay_configures + 1

let refusal_json = function
  | Protocol_mismatch { worker; server } ->
      Json.Object
        [
          ("type", Json.String "protocol-mismatch");
          ("worker", Json.Number (string_of_int worker));
          ("server", Json.Number (string_of_int server));
        ]
  | Protocol_error -> Json.Object [ ("type", Json.String "protocol-error") ]

let status_json registry entry =
  match entry.connection with
  | Some connection when connection.alive ->
      Json.Object
        ([
           ("type", Json.String "online");
           ("os", Json.String connection.hello.os);
           ("arch", Json.String connection.hello.arch);
         ]
        @ (match connection.hello.version with
           | Some version -> [ ("version", Json.String version) ]
           | None -> [])
        @ [
            ( "connection",
              match connection.describe with
              | Some describe -> describe
              | None -> Json.Object [ ("type", Json.String "websocket") ] );
          ])
  | _ -> (
      match entry.refused with
      | Some refusal ->
          Json.Object
            [ ("type", Json.String "incompatible"); ("reason", refusal_json refusal) ]
      | None ->
          ignore registry;
          Json.Object
            [
              ( "type",
                Json.String (if entry.key <> None then "offline" else "unpaired") );
            ])

let list_json registry =
  let entries =
    List.sort (fun a b -> String.compare a.name b.name) registry.entries
  in
  Json.Array
    (List.map
       (fun entry ->
         Json.Object
           [ ("id", Json.String entry.name); ("status", status_json registry entry) ])
       entries)

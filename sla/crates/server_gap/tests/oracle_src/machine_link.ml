(* Face for Machine_link (Stages B+C): relay_mode verbatim;
   identity derive is a seam (public key = sha256(seed) when
   derive_ok, else None; the real Ed25519 derive is
   machine_link's own ported stage). Registry records
   attach/configure/listen calls and carries scripted entries;
   refusal_json/status_json/list_json mirror lib/machine_link.ml
   over the face entry shape (connection hello + describe face,
   key presence, refusal). Stage C: invite/remove/known/
   connection_of mirror the lib semantics over the scripted
   entries (find-or-create entry, Already_paired unless
   replace, Join length gate, invitation digest stored);
   Join.encode/encoded_length/max_length and valid_machine_name
   are verbatim; remote_update/remote_list/remote_read return
   scripted per-connection replies and log their calls.
   Seams: the invite clock reads scripted_now_ms (the driver
   keeps it in sync with Server_gap.scripted_now) and the
   invite secret draws from scripted_secret (zero-padded short
   reads, position advances by the full count). *)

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

type hello = { os : string; arch : string; home : string; version : string option }

type fs_error = { kind : string; message : string; actual : string option }

type connection = {
  mutable alive : bool;
  hello : hello;
  describe : Json.t option;
  update_reply : Json.t option;
  list_result : ((string * string) list, fs_error) result;
  read_result : (Json.t * string, fs_error) result;
}

type entry = {
  name : string;
  key : string option;
  connection : connection option;
  refused : refusal option;
  mutable invitation : (string * int * bool) option;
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

(* --- Stage C: invite/remove/known/connection_of + fs RPC face --- *)

let worker_version = "0.2.0"

let invite_ttl_ms = 5 * 60 * 1000

let b64url_alphabet =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

let base64url_encode text =
  let buf = Buffer.create ((String.length text + 2) / 3 * 4) in
  let rec go i =
    if i < String.length text then begin
      let a = Char.code text.[i] in
      let b = if i + 1 < String.length text then Char.code text.[i + 1] else 0 in
      let c = if i + 2 < String.length text then Char.code text.[i + 2] else 0 in
      Buffer.add_char buf b64url_alphabet.[a lsr 2];
      Buffer.add_char buf b64url_alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      if i + 1 < String.length text then
        Buffer.add_char buf b64url_alphabet.[((b land 15) lsl 2) lor (c lsr 6)];
      if i + 2 < String.length text then
        Buffer.add_char buf b64url_alphabet.[c land 63];
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let valid_machine_name name =
  let len = String.length name in
  len >= 2 && len <= 63 && name <> "local"
  && name.[0] >= 'a' && name.[0] <= 'z'
  && String.for_all
       (fun c -> (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-')
       name

module Join = struct
  let prefix = "ocjoin_"
  let max_length = 4096

  type value = {
    home : string;
    secret : string;
    expires : int;
    reach : Json.t list;
  }

  let encode value =
    let wire =
      Json.Object
        [
          ("v", Json.Number "1");
          ("home", Json.String (base64url_encode value.home));
          ("secret", Json.String (base64url_encode value.secret));
          ("expires", Json.Number (string_of_int value.expires));
          ("reach", Json.Array value.reach);
        ]
    in
    prefix ^ base64url_encode (Json.to_string wire)

  let encoded_length ~reach ~expires =
    String.length
      (encode
         { home = String.make 32 '\000'; secret = String.make 32 '\000'; expires; reach })
end

let scripted_now_ms = ref 1700000000500

let now_ms () = !scripted_now_ms

let scripted_secret = ref ""

let scripted_secret_pos = ref 0

let random_bytes count =
  let start = min !scripted_secret_pos (String.length !scripted_secret) in
  let avail = String.length !scripted_secret - start in
  let n = min count (max avail 0) in
  let text = String.sub !scripted_secret start n in
  scripted_secret_pos := !scripted_secret_pos + count;
  text ^ String.make (count - n) '\000'

let secret_digest secret = base64url_encode (Provider_bedrock.sha256_raw secret)

type invite_error =
  | Invalid_name of string
  | Already_paired of string
  | Join_too_long of int

let invite registry ~name ~reach ~replace =
  if not (valid_machine_name name) then Error (Invalid_name name)
  else begin
    let expires = now_ms () + invite_ttl_ms in
    let length = Join.encoded_length ~reach ~expires in
    if length > Join.max_length then Error (Join_too_long length)
    else begin
      let entry =
        match List.find_opt (fun e -> e.name = name) registry.entries with
        | Some entry -> entry
        | None ->
            let entry =
              {
                name;
                key = None;
                connection = None;
                refused = None;
                invitation = None;
              }
            in
            registry.entries <- registry.entries @ [ entry ];
            entry
      in
      if entry.key <> None && not replace then Error (Already_paired name)
      else begin
        let secret = random_bytes 32 in
        entry.invitation <- Some (secret_digest secret, expires, replace);
        Ok
          ( Join.encode
              {
                Join.home = registry.identity.public_key;
                secret;
                expires;
                reach;
              },
            expires )
      end
    end
  end

let remove registry name =
  let existed = List.exists (fun e -> e.name = name) registry.entries in
  (match List.find_opt (fun e -> e.name = name) registry.entries with
   | Some entry -> (
       match entry.connection with
       | Some connection -> connection.alive <- false
       | None -> ())
   | None -> ());
  registry.entries <- List.filter (fun e -> e.name <> name) registry.entries;
  existed

let entry_of registry name = List.find_opt (fun e -> e.name = name) registry.entries

let known registry name = entry_of registry name <> None

let connection_of registry name =
  match entry_of registry name with
  | Some { connection = Some connection; _ } when connection.alive ->
      Some connection
  | _ -> None

let calls : string list ref = ref []

let log_call text = calls := !calls @ [ text ]

let remote_update connection ~version ~mode =
  log_call
    ("update " ^ version ^ " "
    ^ (match mode with None -> "-" | Some mode -> mode));
  connection.update_reply

let remote_list connection path =
  log_call ("list " ^ path);
  connection.list_result

let remote_read connection path =
  log_call ("read " ^ path);
  connection.read_result

(* Stage F: is_websocket_upgrade verbatim from lib/machine_link.ml. *)

let is_websocket_upgrade (request : Http_server.request) =
  let contains_ci haystack needle =
    let haystack = String.lowercase_ascii haystack in
    let rec go i =
      i + String.length needle <= String.length haystack
      && (String.sub haystack i (String.length needle) = needle || go (i + 1))
    in
    go 0
  in
  request.method_ = "GET"
  && (match Http_server.header request "upgrade" with
      | Some value -> contains_ci value "websocket"
      | None -> false)
  && (match Http_server.header request "connection" with
      | Some value -> contains_ci value "upgrade"
      | None -> false)
  && Http_server.header request "sec-websocket-key" <> None
